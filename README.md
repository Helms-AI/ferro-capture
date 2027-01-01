# FerroCapture

Cross-platform native screen capture, video recording, annotation, and local-first media workflow utility built on **Ferro**, **Ferro UI**, and **Ferro Plugger**.

Zero proprietary cloud hosting. Zero memberships. Zero subscriptions. Zero Electron.

## Three Distinct Binaries

| Binary | Role | Edited in This Repo? |
| :--- | :--- | :---: |
| **`ferro`** | External Ferro language compiler toolchain (`Helms-AI/ferro`) | **No** (read-only toolchain) |
| **`ferro-capture-core`** | Compiled pure-Ferro MVU core (`100.1 KB` / `102,528 B`, `487 ms` build; cross-compiled for `linux-aarch64` & `windows-x86_64`) | **Yes** (`src/main.ferro`) |
| **`ferro-capture`** / **`FerroCapture.app`** | Native SwiftUI 6 desktop app + AI-native CLI & stdio MCP launcher (`plugin/runtime/ferro-capture`) | **Yes** (`hosts/macos-swiftui/`, `plugin/`) |

## Highlights (`v0.3.0`)

- **Pure-Ferro MVU Core (`ferro-capture-core`):** All 11 screens and all 6 official `@ferro/theme@1` themes (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`) audited via `UiAuditVisitor` over `stdio_ndjson`, verified across 3 targets (all `< 250 KB`):
  - `macos-arm64`: `.build/ferro-capture-core` (`100.1 KB` / `102,528 B`, `487 ms`, Mach-O arm64)
  - `linux-aarch64`: `.build/ferro-capture-core-linux.o` (`118.7 KB` / `121,592 B`, `493 ms`, ELF aarch64)
  - `windows-x86_64`: `.build/ferro-capture-core-win64.obj` (`112.9 KB` / `115,651 B`, `464 ms`, amd64 COFF)
- **macOS SwiftUI 6 Host (`hosts/macos-swiftui/`):** Frameless shell with **zero fake/sample data** (honest empty states + disabled CTAs with inline reasons), mouse-following crosshair magnifier, live recording frame border + floating stop HUD, `MacPermissionsService` + native AppKit `NSDraggingSource` draggable `FerroCapture.app` icon chip, inline `● Screen Recording needed` + `Grant Access` header link, memory-first `ScreenCaptureKit` capture pipeline + `CaptureMemoryPool` spill cleanup, Live Privacy masking (`SCContentFilter` + Settings/Video Studio toggles), configurable webcam corner positioning, Quick Shelf auto-hide timer, honest `HEIC (Small)` format label on macOS, `StudioUploadResolver` active-image cloud uploads, `replay-save` IPC bridge, `CFBundleDocumentTypes` (`Editor` role) default image editor + `.onOpenURL` / `application(_:open:)`, post-capture auto-open (`openInEditorAfterCapture`), dual clipboard (`autoCopyToClipboard` + `autoCopyVideoToClipboard`), live `NSStatusItem` tray menu with `audit.jsonl` MCP activity pulse, 25 global Carbon hotkeys, offline Apple `Vision` OCR & QR decoding, precompiled `PiiScanner`, Image/Video Studios, Rolling Replay Buffer, Smart GIF, Scroll Stitch, and `LocalVaultStore`.
- **Universal Global Hotkeys (`@ferro/hotkeys@1`):** All **25 actions** across 4 categories (including dedicated `capture_region_image` and `record_region_video`) with live conflict detection and 4 presets (`Ferro Default`, `macOS Native`, `CleanShot`, `ShareX`) — mirrored across macOS, Windows, and Linux hosts.
- **9 Storage Providers (`@ferro/storage@1`):** Local Folder, Google Drive (`drive.file`), Google Photos (`photoslibrary.appendonly` + `photoslibrary.readonly.appcreateddata`, `supportsShareLink: false`), Apple iCloud Drive / Photos (macOS-only in pickers), Nextcloud / WebDAV, and S3-Compatible BYO are active; Microsoft OneDrive, Dropbox, and Box are labeled **Coming Soon** until OAuth credentials are supplied via build-time `FERRO_OAUTH_*` injection or BYO override (PR #13; zero committed placeholder client IDs), with RFC 7636 PKCE (`S256`), OS secret store abstractions (Keychain / Credential Locker / `libsecret`), and idempotent upload router + DLQ.
- **4-Transport AI Core (`FerroCaptureAcp`):** Local Ollama `/api/chat` streaming, ACP stdio (`claude-code-acp`, `codex-acp`), streaming CLIs (`claude`, `codex`), and offline deterministic helpers (`Bug Report`, `Stacktrace Pack`, `Design X-Ray`, `SOP Guide`) with `FERRO_PROPOSAL` parsing.
- **Universal Plugin (`plugin/`) & AI-Native CLI/MCP:** 11 validated JSON manifests (5 plugin manifests in strict `0.3.0` lockstep across Antigravity, Claude Code, Codex, Cursor, and Agent Plugins; 5 MCP configs; `vendor.json`), 1:1 CLI == stdio MCP (**`37` commands across macOS, Linux, and Windows**, `4` workflows), fail-closed `<stateDir>/mcp-policy.json` loading (additive `--allow-upload` / `--allow-av` / `--no-auto-redact-pii` CLI overrides; MCP tool args can never override host policy), `O_APPEND` JSONL audit log, `help --json` (RFC 8259), `help --llms` (`1,796 B` macOS, `1,530 B` Linux, `1,421 B` Windows), and actionable JSON error envelopes.
- **Cross-Platform Host Parity:**
  - **Linux GTK4/Wayland + X11 (`hosts/linux-gtk4-wayland/`, PR #17, #44):** Complete 7-view GTK4 app across all 6 themes (zero fake data), 25 hotkeys, split editor, Quick Shelf auto-hide, Live Privacy, default image editor (`xdg-mime`), `ferro_capture_cli.py` + `plugin/runtime/ferro-capture-linux-x86_64` (`37` verbs, `1,530 B`), and `scripts/package-linux.sh`. Live-verified on `mass-laptop01` (`29/29` tests, Xvfb `capture-display` + GTK4 mapped).
  - **Windows WinUI 3 (`hosts/windows-winui3/`, PR #15, #45):** Complete WinUI 3 MSIX project (7 views, 5 Settings tabs, zero fake data), 25 hotkeys, Live Privacy, Quick Shelf, rolling segmented replay buffer, segmented pause/resume recording, native OCR + fallback, Win32 clipboard, HKCU default editor registration, `WindowsCliMcpHost` (`37` verbs, `1,421 B`), and cross-compiled `plugin/runtime/ferro-capture-windows-x86_64.exe` (`473 KB`). Verified `12/12` xUnit tests on `mass-laptop01` (.NET 8.0.34); `win11-ide` GUI launch awaits adding `~/.ssh/vm_ed25519.pub` to `administrators_authorized_keys`.

## Build, Test & Run

### 1. Pure-Ferro MVU Core (`ferro-capture-core`)

Copy `plugger.lock.example` to `plugger.lock` (pointing `<FERRO_UI_ROOT>` at your local `Helms-AI/ferro-ui` checkout), then compile using the read-only external `ferro` compiler:

```sh
# macOS arm64 executable
/Users/ryan/GitHub/helms-ai/ferro/target/release/ferro \
  build --plugger plugger.lock --target macos-arm64 \
  src/main.ferro -o .build/ferro-capture-core

# Linux aarch64 ELF object
/Users/ryan/GitHub/helms-ai/ferro/target/release/ferro \
  build --plugger plugger.lock --target linux-aarch64 \
  src/main.ferro -o .build/ferro-capture-core-linux.o

# Windows x86_64 COFF object
/Users/ryan/GitHub/helms-ai/ferro/target/release/ferro \
  build --plugger plugger.lock --target windows-x86_64 \
  src/main.ferro -o .build/ferro-capture-core-win64.obj
```

### 2. macOS SwiftUI 6 App, AI-Native CLI & MCP Tests

```sh
swift test --package-path hosts/macos-swiftui
swift build -c release --package-path hosts/macos-swiftui
```

### 3. Linux Host Syntax Check

```sh
python3 -m py_compile hosts/linux-gtk4-wayland/*.py
```

### 4. Run the App & AI-Native CLI / MCP Server

```sh
# Launch native macOS desktop app + full System Tray Menu
FERRO_CAPTURE_CORE_BIN=.build/ferro-capture-core \
  hosts/macos-swiftui/.build/release/FerroCapture

# AI-native discovery for coding agents
./plugin/runtime/ferro-capture help --llms
./plugin/runtime/ferro-capture help --json

# Start stdio JSON-RPC 2.0 MCP server
./plugin/runtime/ferro-capture mcp
```

## Documentation

- [Product Plan & Roadmap](docs/PLAN.md)
- [Changelog](CHANGELOG.md)
- [Competitive Audit & Combined Feature Matrix](docs/FEATURE_MATRIX.md)
- [Storage Providers & OAuth Specification](docs/STORAGE_PROVIDERS.md)
- [OAuth App Registration Guide](docs/OAUTH_APP_REGISTRATION.md)
- [Technical Architecture](docs/ARCHITECTURE.md)
- [Logo, Branding & Theme Guide](docs/BRANDING.md)
- [AI Integration, Universal Plugin & AI-Native CLI/MCP](docs/AI_AND_MCP.md)
- [Interactive Mockups & Review Guide](docs/MOCKUPS.md)
- [Performance & Verification Ledger](docs/PERFORMANCE_LEDGER.md)

## Release Signing (macOS)

For local development or distribution builds, set `FERRO_CODESIGN_IDENTITY` to a stable local certificate or `Developer ID Application: <Org> (<TeamID>)` when running `scripts/bundle-macos.sh` so macOS TCC permissions (Screen Recording, Accessibility, Microphone, Camera) remain valid across rebuilds. CI defaults to ad-hoc signing (`-`).

## Status

- Phase 1 (Planning & Specs): **Approved**
- Phase 2 (Logo & Branding): **Locked** (Concept D2 — Shutter + Viewfinder + Tally)
- Phase 3 (Mockups): **Complete** (11 interactive surfaces + Ferro Light parity)
- Phase 4 (`v0.3.0` Release):
  - Pure-Ferro MVU core (`ferro-capture-core` `< 250 KB`, pinned `Ferro v0.5.2` CI / `ferro-ui@v0.4.0`): **Verified**
  - macOS Developer ID signing, live Google Drive & Photos OAuth/refresh/upload (`supportsShareLink: false` on Photos), `164/164` Swift tests, `39/39` ratchet (`0`): **Verified**
  - Linux (`29/29`, Xvfb `capture-display` + GTK4 mapped) & Windows (`12/12` xUnit, `473 KB` win-x64 exe) `37`-verb parity: **Verified** (`win11-ide` GUI launch awaits `~/.ssh/vm_ed25519.pub` in `administrators_authorized_keys`)
  - Universal Plugin (`plugin/` — 11 valid JSONs, `0.3.0` lockstep, `37` CLI/MCP commands across all 3 platforms): **Verified**
