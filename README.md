# FerroCapture

Cross-platform native screen capture, video recording, annotation, and local-first media workflow utility built on **Ferro**, **Ferro UI**, and **Ferro Plugger**.

Zero proprietary cloud hosting. Zero memberships. Zero subscriptions. Zero Electron.

## Three Distinct Binaries

| Binary | Role | Edited in This Repo? |
| :--- | :--- | :---: |
| **`ferro`** | External Ferro language compiler toolchain (`Helms-AI/ferro`) | **No** (read-only toolchain) |
| **`ferro-capture-core`** | Compiled pure-Ferro MVU core (`100.1 KB`, `308 ms` build, synced with `ferro-ui@73a6693`; cross-compiled for `linux-aarch64` & `windows-x86_64`) | **Yes** (`src/main.ferro`) |
| **`ferro-capture`** / **`FerroCapture.app`** | Native SwiftUI 6 desktop app + AI-native CLI & stdio MCP launcher (`plugin/runtime/ferro-capture`) | **Yes** (`hosts/macos-swiftui/`, `plugin/`) |

## Highlights (`v0.2.0`)

- **Pure-Ferro MVU Core (`ferro-capture-core`):** All 11 screens and all 6 official `@ferro/theme@1` themes (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`) audited via `UiAuditVisitor` over `stdio_ndjson`, verified across 3 targets:
  - `macos-arm64`: `.build/ferro-capture-core` (`67.0 KB`, `281 ms`, Mach-O arm64)
  - `linux-aarch64`: `.build/ferro-capture-core-linux.o` (`76.7 KB`, `218 ms`, ELF aarch64)
  - `windows-x86_64`: `.build/ferro-capture-core-win64.obj` (`72.0 KB`, `234 ms`, amd64 COFF)
- **macOS SwiftUI 6 Host (`hosts/macos-swiftui/`):** Frameless FerroDisk-style shell (zero WebView, zero `TimelineView`, zero `.drawingGroup()`), isolated `@Observable` AI streaming draft, persistent `NSStatusItem` **Full-Feature System Tray Menu**, global Carbon hotkeys, native capture (`screencapture` / `ScreenCaptureKit`), offline Apple `Vision` OCR & QR decoding, precompiled `PiiScanner`, Image/Video Studios, Rolling Replay Buffer, Smart GIF, Scroll Stitch, and `OSAllocatedUnfairLock`-backed `LocalVaultStore`.
- **Universal Global Hotkeys (`@ferro/hotkeys@1`):** All **23 actions** across 4 categories with live conflict detection and 4 presets (`Ferro Default`, `macOS Native`, `CleanShot`, `ShareX`) — mirrored across macOS, Windows, and Linux hosts.
- **9 Default-Enabled Storage Providers (`@ferro/storage@1`):** Local Folder, Google Drive (`drive.file`), Google Photos (`photoslibrary.appendonly` + `photoslibrary.readonly.appcreateddata`, `supportsShareLink: false`), Microsoft OneDrive, Dropbox, Box, Apple iCloud Drive / Photos (macOS-only in pickers), Nextcloud / WebDAV, and S3-Compatible BYO — with RFC 7636 PKCE (`S256`), custom OAuth Client ID override, OS secret store abstractions (Keychain / Credential Locker / `libsecret`), and EIP idempotent upload router + DLQ.
- **4-Transport AI Core (`FerroCaptureAcp`):** Local Ollama `/api/chat` streaming, ACP stdio (`claude-code-acp`, `codex-acp`), streaming CLIs (`claude`, `codex`), and offline deterministic helpers (`Bug Report`, `Stacktrace Pack`, `Design X-Ray`, `SOP Guide`) with `FERRO_PROPOSAL` parsing.
- **Universal Plugin (`plugin/`) & AI-Native CLI/MCP:** 11 validated JSON manifests (5 plugin manifests in strict `0.2.0` lockstep across Antigravity, Claude Code, Codex, Cursor, and Agent Plugins; 5 MCP configs; `vendor.json`), 1:1 CLI == stdio MCP (`ferro-capture mcp`, `35` live commands including `record-start`/`record-stop`/`replay-save`/`scroll-stitch`/`studio-export`/`video-silence-trim`, `4` workflows), process-level safety gates (`auto_redact_pii` on by default, opt-in `--allow-upload` / `--allow-av`), `O_APPEND` JSONL audit log, `help --json` (RFC 8259), `help --llms` (`1,753 bytes`), and actionable JSON error envelopes.
- **Cross-Platform Host Parity (`hosts/windows-winui3/`, `hosts/linux-gtk4-wayland/`):** Complete typed host layers wired to cross-compiled `ferro-capture-core` objects, sharing all 6 `@ferro/theme@1` themes, all 23 hotkeys, full tray menus, and all 9 `@ferro/storage@1` contracts. Native OS builds/runtime tests pending Windows 11 and Linux Wayland hosts.

## Build, Test & Run

### 1. Pure-Ferro MVU Core (`ferro-capture-core`)

Copy `plugger.lock.example` to `plugger.lock` (pointing `<FERRO_UI_ROOT>` at your local `Helms-AI/ferro-ui` checkout), then compile using the read-only external `ferro` compiler:

```sh
# macOS arm64 executable
/Users/ryan/GitHub/helms-ai/ferro/ferro/target/release/ferro \
  build --plugger plugger.lock --target macos-arm64 \
  src/main.ferro -o .build/ferro-capture-core

# Linux aarch64 ELF object
/Users/ryan/GitHub/helms-ai/ferro/ferro/target/release/ferro \
  build --plugger plugger.lock --target linux-aarch64 \
  src/main.ferro -o .build/ferro-capture-core-linux.o

# Windows x86_64 COFF object
/Users/ryan/GitHub/helms-ai/ferro/ferro/target/release/ferro \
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
- [Competitive Audit & Combined Feature Matrix](docs/FEATURE_MATRIX.md)
- [Storage Providers & OAuth Specification](docs/STORAGE_PROVIDERS.md)
- [Technical Architecture](docs/ARCHITECTURE.md)
- [Logo, Branding & Theme Guide](docs/BRANDING.md)
- [AI Integration, Universal Plugin & AI-Native CLI/MCP](docs/AI_AND_MCP.md)
- [Interactive Mockups & Review Guide](docs/MOCKUPS.md)
- [Performance & Verification Ledger](docs/PERFORMANCE_LEDGER.md)

## Status

- Phase 1 (Planning & Specs): **Approved**
- Phase 2 (Logo & Branding): **Locked** (Concept D2 — Shutter + Viewfinder + Tally)
- Phase 3 (Mockups): **Complete** (11 interactive surfaces + Ferro Light parity)
- Phase 4 (`v0.2.0`):
  - `ferro-capture-core` (3-target build + `78/78` `audit_ok: true`): **Verified**
  - macOS `dist/FerroCapture.app` + Studios + Replay + Smart GIF + Scroll Stitch + AI Proposals + 9 OAuth Providers + 23 Hotkeys + Tray Menu: **Implemented**
  - Universal Plugin (`plugin/` — 11 valid JSONs, `0.2.0` lockstep, `35` live CLI/MCP commands, `51/51` Swift tests, `9/9` Linux Python tests): **Verified**
  - Windows WinUI 3 (`hosts/windows-winui3/`) & Linux GTK4/Wayland (`hosts/linux-gtk4-wayland/`) parity hosts: **Code Complete (native OS build/runtime pending target host)**
