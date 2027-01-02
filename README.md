# FerroCapture

Cross-platform native screen capture, video recording, annotation, and local-first media workflow utility built on **Ferro**, **Ferro UI**, and **Ferro Plugger**.

Zero proprietary cloud hosting. Zero memberships. Zero subscriptions. Zero Electron.

## Capture to Vault

Open a saved capture in **Vault**, select the items you want to use together, then inspect their text or prepare an **Agent brief**. Reviewing or exporting a brief grants no access. A separate confirmation shares the reviewed excerpts with local MCP clients for 30 minutes. Existing MCP workflows need a selection before reading Vault content.

See [Vault workflows and host support](docs/VAULT_WORKSPACE.md) and [MCP access and examples](docs/AI_AND_MCP.md#macos-vault-access-for-agents). Upgrade the app and plugin together. The new macOS catalog retains a copy of the old JSON data, but older builds cannot read later edits.

## Three Distinct Binaries

| Binary | Role | Edited in This Repo? |
| :--- | :--- | :---: |
| **`ferro`** | External Ferro language compiler toolchain (`Helms-AI/ferro`) | **No** (read-only toolchain) |
| **`ferro-capture-core`** | Compiled pure-Ferro MVU core (`100.1 KB` / `102,528 B`, `487 ms` build; cross-compiled for `linux-aarch64` & `windows-x86_64`) | **Yes** (`src/main.ferro`) |
| **`ferro-capture`** / **`FerroCapture.app`** | Native SwiftUI 6 desktop app + AI-native CLI & stdio MCP launcher (`plugin/runtime/ferro-capture`) | **Yes** (`hosts/macos-swiftui/`, `plugin/`) |

## Highlights (`v0.4.0`)

- **Pure-Ferro MVU Core (`ferro-capture-core`):** All 11 screens and all 6 official `@ferro/theme@1` themes (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`) audited via `UiAuditVisitor` over `stdio_ndjson`, verified across 3 targets (all `< 250 KB`):
  - `macos-arm64`: `.build/ferro-capture-core` (`100.1 KB` / `102,528 B`, `487 ms`, Mach-O arm64)
  - `linux-aarch64`: `.build/ferro-capture-core-linux.o` (`118.7 KB` / `121,592 B`, `493 ms`, ELF aarch64)
  - `windows-x86_64`: `.build/ferro-capture-core-win64.obj` (`112.9 KB` / `115,651 B`, `464 ms`, amd64 COFF)
- **macOS SwiftUI 6 Host (`hosts/macos-swiftui/`):** Frameless `50pt` shell with **zero fake/sample data**, `Loupe` (`magnifyLoupe`), snap guides & corner resize handles, `VisualDiffEngine` (Curtain Split / Side-by-Side / Heatmap), `Smart AI Redact`, pure-Swift lossless `WebPEncoder` (`isFallback: false`) + `PngOptimizer` (`PNG (Optimized)`, `WebP (Lossless)`, `HEIC (Small)`), Video Studio per-segment trim/speed (`0.5×–4.0×`), inline editable captions, click-to-reposition Auto-Zoom, `SOP` / `PR Doc` / `Bug Ticket` generator, `Window Lock` (`SCContentFilter(desktopIndependentWindow:)`), `MetalVideoCompositor` hardware acceleration, `TrayMemoryPurger` + zero-copy `CGImage` pool, `VaultIndexFts5` + `dHash` duplicates + `SemanticVaultIndex` + safe `RetentionPlanner`, `AutoPipelineRouter` + `WatchFolderIngestor` + `OcrTableDetector` clipboard presets + `events.jsonl` event bus, `ReplayCopilotService` (`Ask AI: Last 30s`), `MacPermissionsService`, `Live Privacy`, and Developer ID signing.
- **Universal Global Hotkeys (`@ferro/hotkeys@1`):** All **26 actions** across 4 categories (adding `ask_ai_replay` `⌥⌘A` / `Alt+Super+A` / `Alt+Win+A`) with live conflict detection and 4 presets (`Ferro Default`, `macOS Native`, `CleanShot`, `ShareX`) — mirrored across macOS, Windows, and Linux hosts.
- **9 Storage Providers (`@ferro/storage@1`):** Local Folder, Google Drive (`drive.file`), Google Photos (`photoslibrary.appendonly` + `photoslibrary.readonly.appcreateddata`, `supportsShareLink: false`), Apple iCloud Drive / Photos (macOS-only in pickers), Nextcloud / WebDAV, and S3-Compatible BYO are active; Microsoft OneDrive, Dropbox, and Box are labeled **Coming Soon** until OAuth credentials are supplied via build-time `FERRO_OAUTH_*` injection or BYO override (PR #13; zero committed placeholder client IDs), with RFC 7636 PKCE (`S256`), OS secret store abstractions (Keychain / Credential Locker / `libsecret`), and idempotent upload router + DLQ.
- **4-Transport AI Core (`FerroCaptureAcp`):** Local Ollama `/api/chat` streaming, ACP stdio (`claude-code-acp`, `codex-acp`), streaming CLIs (`claude`, `codex`), and offline deterministic helpers (`Bug Report`, `Stacktrace Pack`, `Design X-Ray`, `SOP Guide`) with `FERRO_PROPOSAL` parsing.
- **Universal Plugin (`plugin/`) & AI-Native CLI/MCP:** 11 validated JSON manifests (5 plugin manifests in strict `0.6.0` lockstep across Antigravity, Claude Code, Codex, Cursor, and Agent Plugins; 5 MCP configs; `vendor.json`), 1:1 CLI == stdio MCP (**`45` commands across macOS, Linux, and Windows**, `4` workflows), fail-closed `<stateDir>/mcp-policy.json` loading, `O_APPEND` JSONL audit log, `help --json` (RFC 8259), `help --llms` (`1,802 B` macOS, `1,594 B` Linux, `1,177 B` Windows), and actionable JSON error envelopes.
- **Cross-Platform Host Parity:**
  - **Linux GTK4/Wayland + X11 (`hosts/linux-gtk4-wayland/`, PR #17, #44, #50):** Complete 7-view GTK4 app across all 6 themes, 26 hotkeys, 45 CLI/MCP verbs (`1,594 B`), `sqlite3` FTS5, `dHash` dedupe, pixel-diff, retention planner, watch folders, and `events.jsonl` event bus. Live-verified on `mass-laptop01` (`30/30` tests, Xvfb GTK4 mapped).
  - **Windows WinUI 3 (`hosts/windows-winui3/`, PR #15, #45, #49):** Native WGC + Media Foundation interop (`NativeWgcMediaFoundation.cs`), native QR decoder (`NativeQrDecoder.cs`), 26 hotkeys, 45 CLI/MCP verbs (`1,177 B`), `dHash` dedupe, pixel-diff, retention planner, clipboard tables, `events.jsonl` bus, and cross-compiled `plugin/runtime/ferro-capture-windows-x86_64.exe` (`535 KB`). Verified `13/13` xUnit tests on `mass-laptop01` (.NET 8.0.34); `win11-ide` GUI launch awaits adding `~/.ssh/vm_ed25519.pub` to `administrators_authorized_keys`.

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

## Build and test

[ferro-kit](https://github.com/Helms-AI/ferro-kit) builds, versions, previews and packages every program. `ferro.product.json` lists them. You need Ferro `0.5.2`, Zig for Linux and Windows, and .NET for Windows.

```sh
ferro-kit build                        # the Mac app and plugin, in dist/
ferro-kit build --name "Capture Scan"  # a preview that runs beside the normal app, with its own captures
ferro-kit build --platform all         # Linux and Windows programs too
ferro-kit test                         # everything CI runs
```

Built programs are not committed. CI builds, signs and releases them.

macOS asks for Screen Recording access again after each unsigned rebuild. To keep the access, sign with a stable certificate: `ferro-kit sign --identity "<certificate name>"`.

`ferro-capture-dev` runs the checks that only this repository has:

```sh
mkdir -p .build && ferro build tools/dev -o .build/ferro-capture-dev
.build/ferro-capture-dev install   # puts it in ~/.local/bin
ferro-capture-dev --help
```

Run `ferro-capture-dev install` again after `tools/dev` changes. It replaces the installed copy only if the program changed.

## Status

- Phase 1 (Planning & Specs): **Approved**
- Phase 2 (Logo & Branding): **Locked** (Concept D2 — Shutter + Viewfinder + Tally)
- Phase 3 (Mockups): **Complete** (11 interactive surfaces + Ferro Light parity)
- Phase 4 (`v0.4.0` Release):
  - Pure-Ferro MVU core (`ferro-capture-core` `< 250 KB`, pinned `Ferro v0.5.2` CI / `ferro-ui@v0.4.0`): **Verified**
  - macOS Developer ID signing, real lossless WebP (`RIFF WEBP`, `ImageIO` verified), live Google Drive & Photos OAuth/refresh/upload, `197/197` Swift tests, `46/46` ratchet (`0`), `260.1 MB` active / `237.3 MB` tray-only idle RSS (`0.0%` CPU): **Verified**
  - Linux (`30/30`, Xvfb GTK4 mapped) & Windows (`13/13` xUnit, `535 KB` win-x64 exe, WGC/MF + QR) `45`-verb parity: **Verified** (`win11-ide` GUI launch awaits `~/.ssh/vm_ed25519.pub` in `administrators_authorized_keys`)
  - Universal Plugin (`plugin/` — 11 valid JSONs, `0.6.0` lockstep, `45` CLI/MCP commands across all 3 platforms): **Verified**
