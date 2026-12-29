# Storage Providers & OAuth Specification (`@ferro/storage@1`)

## Design Principles

- **Zero proprietary hosting:** FerroCapture never runs upload servers, relay proxies, user accounts, or memberships.
- **Local-first by default:** Every capture writes cleanly to the local vault (`~/Pictures/FerroCapture` by default) unless the user routes it elsewhere or enables cloud-only/auto-prune rules.
- **All providers enabled out of the box:** Every built-in storage provider ships enabled in **Settings → Storage Providers** and in the Quick-Access destination picker. All a user has to do is click **Sign In** (or paste BYO credentials for S3/WebDAV).
- **Least-privilege OAuth 2.0 + PKCE:** Desktop auth uses Authorization Code flow with PKCE (`S256`) in the user's system browser returning to a temporary loopback listener (`http://127.0.0.1:<ephemeral-port>/callback`).
- **OS Keychain storage:** Access tokens, refresh tokens, and S3/WebDAV credentials live strictly in native encrypted key stores:
  - macOS: Keychain (`SecItemAdd` / `kSecClassGenericPassword`)
  - Windows: Credential Manager (`CredWriteW`)
  - Linux: Secret Service (`libsecret`)
- **Custom OAuth Client ID Override:** Advanced Settings exposes an optional per-provider custom OAuth `client_id` (and redirect/tenant override where applicable) for enterprises, self-hosters, or forks supplying their own registered app credentials.

## `@ferro/storage@1` SPI Contract

Conceptual pure-Ferro contract (zero vtables, compile-time monomorphized via `ferro-plugger`):

```text
trait StorageProvider {
    fn provider_id(self) -> str;
    fn display_name(self) -> str;
    fn auth_kind(self) -> AuthKind;          // None | OAuthPkce | NativeOs | AppPassword | AccessKey
    fn supports_share_link(self) -> bool;
    fn supports_folders(self) -> bool;
    fn default_destination(self) -> str;
    fn capabilities(self) -> StorageCaps;
    fn upload(self, req: UploadRequest) -> Result<UploadReceipt, StorageError>;
    fn delete(self, remote_id: str) -> Result<(), StorageError>;
    fn create_share_link(self, remote_id: str) -> Result<str, StorageError>;
}
```

### Routing & Resilience (EIP Patterns)
- **Envelope Wrapper:** Every upload job carries a `CorrelationId`, local vault ID, SHA-256 digest, MIME type, filename template output, and destination provider ID.
- **Idempotent Receiver:** Duplicate retries skip re-uploading identical SHA-256 digests to the same target.
- **Dead Letter Queue (DLQ):** Offline or rate-limited uploads queue safely in the local vault with exponential backoff and a single **Retry** control in Activity/Vault—never silently dropped.
- **Wire Tap:** Local receipt history logs timestamp, provider, remote path/URL, byte size, and status without logging bearer tokens or secrets.

## Built-In Providers (All 9 Enabled by Default)

| Provider | Auth Method | Default Destination | Instant Share Link | Scope & Platform Notes |
| :--- | :--- | :--- | :--- | :--- |
| **Local Folder** | None (always active) | `~/Pictures/FerroCapture` | Local file path | Default offline vault; SQLite metadata index; optional retention auto-prune |
| **Google Drive** | OAuth 2.0 PKCE | `/FerroCapture` | Yes (optional link share) | Least-privilege scope: `https://www.googleapis.com/auth/drive.file` (only touches files created by FerroCapture) |
| **Google Photos** | OAuth 2.0 PKCE | `FerroCapture` album | Opens in Google Photos* | See 2025 Google Photos API constraint below |
| **Microsoft OneDrive** | OAuth 2.0 PKCE (Microsoft Graph) | `/Apps/FerroCapture` | Yes | Supports both personal Microsoft accounts and M365 Work/School tenants (`Files.ReadWrite.AppFolder` or user-selected folder) |
| **Dropbox** | OAuth 2.0 PKCE | `/Apps/FerroCapture` | Yes | Scoped App Folder (`files.content.write`, `sharing.write`); direct upload + optional shared link copy |
| **Box** | OAuth 2.0 PKCE | `/FerroCapture` | Yes | Personal & enterprise Box folders; upload + optional shared link |
| **Apple iCloud Drive / Photos** | Native OS (zero extra login on macOS) | `iCloud Drive/FerroCapture` or Photos album | Native share sheet | Auto-available on macOS; cleanly hidden on Windows and Linux |
| **Nextcloud / WebDAV** | OAuth 2.0 / App Password | User-selected folder | Yes (OCS Share API on Nextcloud) | Self-hosted open-source cloud option supporting generic WebDAV servers |
| **S3-Compatible BYO** | Access Key / Presigned (AWS S3, Cloudflare R2, Backblaze B2, MinIO) | User bucket + prefix | Yes (custom CDN base URL) | Dropshare-style instant short URLs with zero vendor lock-in |

## Important Google Photos API Constraint (2025 Policy Update)

In 2025, Google removed the broad legacy scopes (`photoslibrary`, `photoslibrary.readonly`, `photoslibrary.sharing`) and disabled API-based sharing endpoints (`share`, `unshare`, `join`, `leave` return `403 PERMISSION_DENIED`):

- FerroCapture requests **only**:
  - `https://www.googleapis.com/auth/photoslibrary.appendonly` (upload media bytes & create app-owned albums/items)
  - `https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata` (list/verify items created by FerroCapture)
- **UX consequence:** FerroCapture cleanly uploads screenshots/videos into a `FerroCapture` album and verifies uploads, without scanning pre-existing library photos. Clicking **Open / Share** launches the uploaded item directly in Google Photos.
- **Instant public share links on Google:** Users who want automatic clipboard share links can pick **Google Drive** (`drive.file`), which pairs seamlessly alongside Google Photos—or use OneDrive, Dropbox, Box, Nextcloud, or S3/R2.
- If a future browse/import feature is ever needed from existing Google Photos media, it must use the **Google Photos Picker API** (`photospicker.mediaitems.readonly`).
