# FerroCapture — Performance & Verification Ledger (`v0.2.0`)

Measured on Apple Silicon (`arm64-apple-macos14.0`, Swift 6.4.2, read-only external `ferro` compiler `Helms-AI/ferro`).

## 1. Binary & Cross-Target Compilation (Live Verified)

| Artifact | Target | Size | Compile Time | Format / Notes |
| :--- | :--- | :---: | :---: | :--- |
| `.build/ferro-capture-core` | `macos-arm64` | **`67.0 KB`** (`68,640 B`) | **`281 ms`** (`287.3 ms` wall) | Mach-O 64-bit arm64 executable; `78/78` `stdio_ndjson` envelopes `audit_ok: true` across 11 screens & 6 themes |
| `.build/ferro-capture-core-linux.o` | `linux-aarch64` | **`76.7 KB`** (`78,544 B`) | **`218 ms`** (`222.0 ms` wall) | ELF 64-bit LSB relocatable, ARM aarch64 |
| `.build/ferro-capture-core-win64.obj` | `windows-x86_64` | **`72.0 KB`** (`73,779 B`) | **`234 ms`** (`237.2 ms` wall) | Intel amd64 COFF object file (link on Windows MSVC/LLD) |
| `dist/FerroCapture.app/Contents/MacOS/FerroCapture` | `macos-arm64` | **`4.6 MB`** (`4,819,248 B`) | `18.98 s` (baseline release) | Native SwiftUI 6 app (zero WebView, zero Electron, zero `TimelineView`) |
| `dist/FerroCapture.app/Contents/Resources/ferro-capture-core` | `macos-arm64` | **`67.0 KB`** (`68,640 B`) | bundled | Exact match with `.build/ferro-capture-core` |
| `plugin/runtime/ferro-capture-macos-arm64` | `macos-arm64` | **`1.6 MB`** (`1,683,536 B`) | included in release | Unified AI-native CLI & stdio JSON-RPC 2.0 MCP server (`30` commands, `3` workflows) |

## 2. Plugin, CLI & Cross-Platform Verification

| Check | Result | Notes |
| :--- | :---: | :--- |
| **`plugin/` JSON manifests** | **`11 / 11` valid** | 5 plugin manifests in strict `0.2.0` lockstep, 5 MCP configs, `vendor.json` |
| **`plugin/runtime/ferro-capture`** | **Executable (`-rwxr-xr-x`)** | Smart launcher resolving native binary |
| **`ferro-capture help --json`** | **`schema_version: 1`** | `30` commands, `3` workflows, RFC 8259 JSON (note: current prebuilt `ferro-capture-macos-arm64` reports `version: "0.1.0"` — flagged to update to `0.2.0`) |
| **`ferro-capture help --llms`** | **`1,467 bytes`** | One-shot agent context cheat sheet (`< 2 KB` budget) |
| **`hosts/linux-gtk4-wayland/*.py`** | **`py_compile` pass** | Strict typed dataclasses/protocols; 6 themes, 23 hotkeys, 9 storage contracts |
| **`hosts/windows-winui3/MainWindow.xaml` & `.csproj`** | **Valid XML** | `dotnet` SDK not installed on macOS build host; native Windows build pending |

## 3. Baseline Runtime & Hot-Path Benchmarks (`v0.2.0` pre-swarm baseline)

| Metric | Measured Value | Notes |
| :--- | :---: | :--- |
| **Live `FerroCapture.app` Idle CPU** | **`0.6%`** | Measured via `ps -axo pid,rss,%cpu,comm` post-navigation |
| **Live `FerroCapture.app` RSS** | **`140 MB`** | Full SwiftUI 6 + Vision + ScreenCaptureKit + CoreGraphics runtime (`ferro-capture-core` child `< 2 MB`) |
| **`PiiScanner.scan` (500 calls)** + **`HotkeyRegistry.detectConflicts` (1,000 calls)** | **`28 ms` total** | Debug build; precompiled `NSRegularExpression`, zero per-call compile |
| **`ImageStudioRenderer` (render + PNG + PDF + stitch)** | **`21 ms`** | Debug build, off-main-thread CoreGraphics |
| **`OAuthLoopbackServer` (real BSD socket HTTP round-trip)** | **`27 ms`** | Ephemeral `127.0.0.1:<port>/callback` + state validation |
| **`SmartGifEncoder` + `ScrollStitchEngine` (sticky-header dedupe)** | **`2 ms`** | Strided FNV-1a row hashing |
| **`ferro-capture help --json` (cold launcher)** | **`171.2 ms`** (`75.5 ms` direct) | Cached static RFC 8259 JSON (`30` commands, `3` workflows) |
| **Swift Test Suite (`FerroCaptureKitTests`, `FerroCaptureCliTests`, `FerroCaptureAcpTests`)** | **`21 / 21` pass** | Baseline before live-wiring swarm changes (`0` failures, `0.10 s`) |

## 4. Live `ferro-desktop` Acceptance Gates (Baseline)

| Gate | Session | Actions Verified | Live Screenshots |
| :--- | :--- | :--- | :--- |
| **Gate 1** | `fc-step1` | Launched `dist/FerroCapture.app`, snapped AX tree (`22` refs), clicked `Studio`, `Vault`, `Pipelines`, `AI Studio`, `Settings`, `Appearance (6 Themes)`, `Ferro Light`, `Ferro`, `Capture` | `01-capture-hub.png`, `02-ai-studio.png`, `03-settings-light.png` |
| **Gate 2** | `fc-step2` | Clicked `Studio`, `Step`, `Redact`, `Demo Sanitize`, `Export & Copy` (`1040×648 PNG / 144 KB` saved & copied), `Pin Preview` (floating `NSPanel`), `Settings → Storage Providers → Sign In` (PKCE S256 URL copied) | `01-image-studio.png`, `02-storage-pkce.png` |
| **Gate 3 & 4** | `fc-step34` | Clicked `Studio → Video → Reframe 9:16` (`1215×2160 @ (2004, 0)`), `Export Smart GIF` (saved to Vault), `Build SOP`, `Build Pipeline`, `Approve & Apply` (new `AI Custom Pipeline · ⇧⌘2` added to `Pipelines`), `Settings → CleanShot → Ferro Default` | `01-video-studio.png`, `02-ai-proposal.png`, `03-pipelines-applied.png` |
