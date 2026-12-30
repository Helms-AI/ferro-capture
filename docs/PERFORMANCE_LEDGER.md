# FerroCapture — Performance & Verification Ledger (`v0.2.0`)

Measured on Apple Silicon (`arm64-apple-macos14.0`, Swift 6.4.2, read-only external `ferro` compiler `Helms-AI/ferro`).

## 1. Binary & Cross-Target Compilation (Live Verified)

| Artifact | Target | Size | Compile Time | Format / Notes |
| :--- | :--- | :---: | :---: | :--- |
| `.build/ferro-capture-core` | `macos-arm64` | **`100.1 KB`** (`102,496 B`) | **`308 ms`** | Mach-O 64-bit arm64 executable (synced with `ferro-ui@73a6693`: `base.ferro`, `icons.ferro`) |
| `.build/ferro-capture-core-linux.o` | `linux-aarch64` | **`112.9 KB`** (`115,560 B`) | **`332 ms`** | ELF 64-bit LSB relocatable, ARM aarch64 |
| `.build/ferro-capture-core-win64.obj` | `windows-x86_64` | **`108.3 KB`** (`110,875 B`) | **`324 ms`** | Intel amd64 COFF object file (link on Windows MSVC/LLD) |
| `dist/FerroCapture.app/Contents/MacOS/FerroCapture` | `macos-arm64` | **`8.6 MB`** (`9,054,080 B`) | **`28.66 s`** (release) | Native SwiftUI 6 app (real Webcam PiP, Presenter Draw/Laser, Click/Key HUD, Pixel Ruler, 4-transport ACP, lazy `CIContext`) |
| `dist/FerroCapture.app/Contents/Resources/ferro-capture-core` | `macos-arm64` | **`100.1 KB`** (`102,496 B`) | bundled | Exact match with `.build/ferro-capture-core` |
| `plugin/runtime/ferro-capture-macos-arm64` | `macos-arm64` | **`3.7 MB`** (`3,905,504 B`) | included in release | Unified AI-native CLI & stdio JSON-RPC 2.0 MCP server (`35` commands, `4` workflows, `v0.2.0`) |

## 2. Plugin, CLI & Cross-Platform Verification

| Check | Result | Notes |
| :--- | :---: | :--- |
| **`plugin/` JSON manifests** | **`11 / 11` valid** | 5 plugin manifests in strict `0.2.0` lockstep, 5 MCP configs, `vendor.json` |
| **`plugin/runtime/ferro-capture`** | **Executable (`-rwxr-xr-x`)** | Smart launcher resolving native binary |
| **`ferro-capture help --json`** | **`schema_version: 1`, `v0.2.0`** | **`35`** commands (`+scroll-stitch`, `+studio-export`, `+video-silence-trim`), `4` workflows, 1:1 CLI == MCP |
| **`ferro-capture help --llms`** | **`1,753 bytes`** | One-shot agent context cheat sheet (`< 2 KB` budget) |
| **MCP stdio JSON-RPC 2.0** | **Pass (`35` tools)** | `initialize` (`0.2.0`), `tools/list` (`35`), `storage_list_providers` (`9`), fail-closed `POLICY_UPLOAD_DISABLED` & `POLICY_AV_DISABLED` (`{"mic":true}`) |
| **Live Media CLI Smoke Round-Trips** | **Pass** | `record-start --duration 2`: `3456×2234` H.264 60fps (`2.092s`, `396,874 B`, `videoTracks=1`, `audioTracks=0`); `video-silence-trim` (`747,913 B`, `intervalCount=0`); `capture-region` (`640×400` + Vision OCR) → `studio-export` (`1440×1016`, `2×` PNG, `458,408 B`) |
| **Linux GTK4/Wayland Python Suite (`test_linux_host.py`)** | **`9 / 9` pass (`0.003s`)** | Real `grim`+`slurp`, `wf-recorder`, portal DBus, `tesseract`, `zbarimg`, `libsecret` stdin, OAuth PKCE/refresh, S3 SigV4, headless GTK4 exit |
| **`hosts/windows-winui3/` Win32/HttpClient Interop** | **Valid XML / syntax** | Real P/Invoke (`EnumDisplayMonitors`, `EnumWindows`, `DwmGetWindowAttribute`, `BitBlt`, `RegisterHotKey`, `CredWriteW`/`CredReadW`); `dotnet` SDK not installed on macOS |

## 3. Runtime & Hot-Path Benchmarks (Round 3 Verified)

| Metric | Measured Value | Notes |
| :--- | :---: | :--- |
| **Live `FerroCapture.app` Idle CPU** | **`0.0%`** | Measured via `ps -o %cpu,rss,comm -p 71977` steady-state post-navigation |
| **Live `FerroCapture.app` RSS** | **`240.8 MB`** (`246,576 KB`) | Full SwiftUI 6 + Vision + ScreenCaptureKit + AVFoundation + SFSpeech + CoreGraphics runtime (`ferro-capture-core` child `< 2 MB`) |
| **`PiiScanner.scan` (500 calls)** + **`HotkeyRegistry.detectConflicts` (1,000 calls)** | **`19 ms` total** | Debug build; precompiled `NSRegularExpression`, zero per-call compile |
| **`ImageStudioRenderer` (render + PNG + PDF + stitch)** | **`14 ms`** | Debug build, off-main-thread CoreGraphics + lazy `CIContext` |
| **`OAuthLoopbackServer` (real BSD socket HTTP round-trip)** | **`16 ms`** | Ephemeral `127.0.0.1:<port>/callback` + state validation |
| **`SmartGifEncoder` + `ScrollStitchEngine` (sticky-header dedupe)** | **`1 ms`** | Strided FNV-1a row hashing |
| **Swift Test Suite (`FerroCaptureKitTests`, `VideoLiveTests`, `FerroCaptureCliTests`, `FerroCaptureAcpTests`)** | **`51 / 51` pass** | `0` failures, `0` warnings (`21` + `20` + `5` + `5`; covers auto-zoom export, waveform peaks, cursor telemetry, on-device captions, Studio CLI verbs, 4-transport ACP) |

## 4. Live `ferro-desktop` Acceptance Gates

| Gate | Session | Actions Verified | Live Screenshots |
| :--- | :--- | :--- | :--- |
| **Gate 1–2 (Round 1)** | `fc-step1/2` | Launched `dist/FerroCapture.app`, verified `Capture`, `Studio`, `Vault`, `Pipelines`, `AI Studio`, `Settings`, PKCE URL copy, `Ferro Light` | `01-capture-hub.png`, `01-image-studio.png`, `02-storage-pkce.png` |
| **Gate 3–4 (Round 1)** | `fc-step34` | `Reframe 9:16`, `Export Smart GIF`, `Build SOP`, `Build Pipeline`, `Approve & Apply`, Hotkey presets | `01-video-studio.png`, `02-ai-proposal.png`, `03-pipelines-applied.png` |
| **Gate 5 (Round 2)** | `qa-r2` | 12/12 screens `Δ=(0.0,0.0,0.0,0.0)` / `cy=25.0 pt`; zero-stub grep clean; `Access Token` blur zero peeking; real `fc-smoke.mp4` Vault indexing | `02a-image-studio-default.png`, `04-vault.png`, `06b-ai-studio-proposal.png` |
| **Gate 5 (Round 3)** | `qa-r3` | **12/12 screens `Δ=(0.0,0.0,0.0,0.0)` / `cy=25.0 pt`** (`1686×1083`); `Webcam Bubble: Off` default; Video Studio `Start Recording`/`Remove Silence`/`Generate Captions`; AI Studio dynamic `Ollama · qwen3.8-fast:latest` + dynamic `Attached context:` (`Δcy=0.00 pt`); `stdio MCP Ready · 35 tools` + live `studio-export`/`video-silence-trim`/`record-start` audit log | `01-capture-hub.png`, `02a-image-studio-default.png`, `03-video-studio.png`, `06-ai-studio.png`, `10-settings-cli-mcp.png`, `12-capture-hub-ferro-light.png` |
