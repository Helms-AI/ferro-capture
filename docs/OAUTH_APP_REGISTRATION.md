# OAuth App Registration & Zero-Config Injection Guide

This document explains the setup for Helms-AI (or a self-hosting fork) to enable zero-config **Sign In** for **Google Drive & Google Photos** (active for `v0.2.0`) and optional **Coming Soon** providers (**Microsoft OneDrive**, **Dropbox**, and **Box**, which automatically unlock in the UI once configured via build-time `FERRO_OAUTH_*`, `.env.oauth.local`, or Settings → Storage Providers BYO override).

End users who download a release build built with these secrets click **Sign In** with zero OAuth configuration.

## How Injection Works

1. **Build-time injection (`ferro-kit build`)**
   - Reads `FERRO_OAUTH_*` environment variables . In CI, only the signing job receives them, from GitHub secrets.
   - A local build reads them from your shell. See [Local testing](#local-testing-with-envoauthlocal).
   - Injects non-empty provider credentials into `FerroCapture.app/Contents/Info.plist` under the `FerroOAuthApps` dictionary.
   - Values are **never echoed** to stdout or build logs.
2. **Runtime resolution (`OAuthAppConfig` in `StorageProviders.swift`)**
   1. **User BYO Override** — Settings → Storage Providers (Client ID stored separately; optional Client Secret stored exclusively in macOS Keychain).
   2. **Bundled `Info.plist`** — `Bundle.main.infoDictionary["FerroOAuthApps"]`.
   3. **Environment Variables** — `FERRO_OAUTH_*` (useful for CLI/dev runs).
   4. **Fail-Closed Error** — If no Client ID is configured, Sign In immediately returns an actionable error and never opens a browser with a broken or fake ID.
3. **Token & Secret Storage**
   - All OAuth access/refresh tokens and custom client secrets live strictly in macOS Keychain (`ai.helms.ferro-capture.oauth`).
   - Non-secret metadata (account display name/email, destination path, expiration timestamp) lives in `provider-connections.json`.

## Redirect URI Format

FerroCapture uses a local loopback HTTP listener with OAuth 2.0 Authorization Code + PKCE (`S256`):

```text
http://127.0.0.1:<port>/callback
```

- By default, `OAuthLoopbackServer.start(preferredPort: nil)` binds an OS-assigned ephemeral port (`0`), per RFC 8252 Section 7.3.
- If a provider or enterprise policy requires a fixed loopback port, `OAuthLoopbackServer.start(preferredPort: <port>)` binds that port when available and falls back cleanly to an ephemeral port if busy.

## GitHub Actions Secrets

Add these repository/organization secrets for release builds (omit `*_CLIENT_SECRET` for public native clients that do not require one):

| Secret Name | Provider | Status / Required |
| :--- | :--- | :--- |
| `FERRO_OAUTH_GOOGLE_CLIENT_ID` | Google Drive & Google Photos | **Active (`v0.2.0`)** — Required |
| `FERRO_OAUTH_GOOGLE_CLIENT_SECRET` | Google Drive & Google Photos | **Active (`v0.2.0`)** — Optional (Desktop apps typically provide one; sent only when non-empty) |
| `FERRO_OAUTH_ONEDRIVE_CLIENT_ID` | Microsoft OneDrive | Optional (Coming Soon until configured) |
| `FERRO_OAUTH_ONEDRIVE_CLIENT_SECRET` | Microsoft OneDrive | Optional (omit for public native clients) |
| `FERRO_OAUTH_DROPBOX_CLIENT_ID` | Dropbox | Optional (Coming Soon until configured) |
| `FERRO_OAUTH_DROPBOX_CLIENT_SECRET` | Dropbox | Optional (omit when using PKCE public flow) |
| `FERRO_OAUTH_BOX_CLIENT_ID` | Box | Optional (Coming Soon until configured) |
| `FERRO_OAUTH_BOX_CLIENT_SECRET` | Box | Optional (Box standard OAuth 2.0 apps require it) |

## Provider Setup Instructions

### 1. Google Cloud (Google Drive + Google Photos)

1. Open the [Google Cloud Console](https://console.cloud.google.com/) and select or create the **FerroCapture** project.
2. Enable both APIs under **APIs & Services → Library**:
   - **Google Drive API**
   - **Photos Library API**
3. Configure **OAuth consent screen**:
   - User Type: **External** (or Internal for workspace testing).
   - App name: `FerroCapture`.
   - Scopes (least-privilege only):
     - `https://www.googleapis.com/auth/drive.file`
     - `https://www.googleapis.com/auth/photoslibrary.appendonly`
     - `https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata`
   - Do **not** request legacy broad Photos scopes (`photoslibrary`, `photoslibrary.readonly`, `photoslibrary.sharing`). Google removed API-based Photos sharing in 2025.
4. Go to **APIs & Services → Credentials → Create Credentials → OAuth client ID**:
   - Application type: **Desktop app**.
   - Name: `FerroCapture Desktop`.
   - Google Desktop OAuth clients automatically permit `http://127.0.0.1:<port>/callback` loopback redirects.
5. Copy the generated Client ID (and Client Secret if issued) into:
   - `FERRO_OAUTH_GOOGLE_CLIENT_ID`
   - `FERRO_OAUTH_GOOGLE_CLIENT_SECRET`

### 2. Microsoft Entra ID (OneDrive Personal & Work/School — Optional / Coming Soon)

1. Open the [Microsoft Entra admin center](https://entra.microsoft.com/) → **Identity → Applications → App registrations → New registration**.
2. Configure:
   - Name: `FerroCapture`.
   - Supported account types: **Accounts in any organizational directory (Any Microsoft Entra ID tenant - Multitenant) and personal Microsoft accounts**.
   - Redirect URI: Select **Mobile and desktop applications** and add `http://127.0.0.1/callback` (Entra matches dynamic loopback ports automatically per RFC 8252).
3. Under **Authentication → Advanced settings**:
   - Enable **Allow public client flows: Yes**.
4. Under **API permissions → Add a permission → Microsoft Graph → Delegated permissions**:
   - `Files.ReadWrite.AppFolder`
   - `offline_access`
   - `User.Read` (optional; enables profile display name/email lookup via `/v1.0/me` — falls back cleanly to `"Connected"` if omitted).
5. Copy **Application (client) ID** into:
   - `FERRO_OAUTH_ONEDRIVE_CLIENT_ID`
   - Leave `FERRO_OAUTH_ONEDRIVE_CLIENT_SECRET` empty for public native PKCE clients.

### 3. Dropbox (Optional / Coming Soon)

1. Open the [Dropbox App Console](https://www.dropbox.com/developers/apps) → **Create app**.
2. Choose:
   - API: **Scoped access**.
   - Access type: **App folder** (folder name: `FerroCapture`).
   - App name: `FerroCapture`.
3. Under **Permissions**, enable:
   - `files.content.write`
   - `sharing.write`
   - `account_info.read` (optional; enables profile display name/email lookup via `/2/users/get_current_account` — falls back cleanly to `"Connected"` if omitted).
4. Under **Settings → OAuth 2**:
   - Redirect URIs: register `http://127.0.0.1:<port>/callback` (if Dropbox requires a fixed port in your app configuration, register a dedicated port such as `http://127.0.0.1:49215/callback` and pass `preferredPort: 49215` when starting the sign-in listener).
   - Enable **Allow public clients (Implicit Grant & Authorization Code Flow with PKCE)**.
5. Copy **App key** into:
   - `FERRO_OAUTH_DROPBOX_CLIENT_ID`
   - Leave `FERRO_OAUTH_DROPBOX_CLIENT_SECRET` empty when using PKCE public flow (or set it if your app requires confidential token exchange).

### 4. Box (Optional / Coming Soon)

1. Open the [Box Developer Console](https://app.box.com/developers/console) → **Create New App → Custom App**.
2. Authentication method: **User Authentication (OAuth 2.0)**.
3. Under **Configuration**:
   - Redirect URI: `http://127.0.0.1:<port>/callback` (or a fixed registered loopback port if required by your Box app policy).
   - Application Scopes: **Read and write all files and folders stored in Box** (`root_readwrite`).
4. Copy **Client ID** and **Client Secret** into:
   - `FERRO_OAUTH_BOX_CLIENT_ID`
   - `FERRO_OAUTH_BOX_CLIENT_SECRET`

## Local Testing with `.env.oauth.local`

1. Copy the template file (`.env.oauth.local` is already listed in `.gitignore`):
   ```sh
   cp config/oauth-apps.env.example .env.oauth.local
   ```
2. Fill in the Client ID (and optional Client Secret) for any provider you are testing.
3. Build and bundle the macOS app:
   ```sh
   set -a; . ./.env.oauth.local; set +a
   ferro-kit build
   ```
4. Confirm keys were injected without printing values:
   ```sh
   /usr/libexec/PlistBuddy -c "Print :FerroOAuthApps" dist/ferro-capture/FerroCapture.app/Contents/Info.plist | grep -E "^\s+[a-z]+ = Dict"
   ```
5. Alternatively, for running directly via `swift run` or unit tests without bundling, export the `FERRO_OAUTH_*` variables in your shell session.

## Verification Checklist

- No fake placeholder client IDs exist in `StorageProviders.swift` (`ferro-capture-dev check gaps`).
- Unconfigured providers return an actionable error instead of launching a browser.
- `client_secret` is sent in OAuth token exchange/refresh POST form bodies **only** when non-empty.
- Account identity is fetched after token exchange (`drive/v3/about`, `oauth2/v2/userinfo`, `graph.microsoft.com/v1.0/me`, `users/get_current_account`, `api.box.com/2.0/users/me`) and falls back cleanly to `"Connected"` when offline.
- Custom Client Secret overrides entered in Settings → Storage Providers are saved strictly in macOS Keychain and never written to `provider-connections.json` or logs.
