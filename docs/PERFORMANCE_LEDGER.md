# FerroCapture — Performance & Verification Ledger (`v0.4.0`)

Measured on Apple Silicon (`arm64-apple-macos14.0`, Swift 6.4.2, pinned `Ferro v0.5.2` CI / `ferro-ui@v0.4.0`, read-only external `ferro` compiler `Helms-AI/ferro`).

## 1. Binary & Cross-Target Compilation (Live Verified)

| Artifact | Target | Size | Compile Time | Format / Notes |
| :--- | :--- | :---: | :---: | :--- |
| `.build/ferro-capture-core` | `macos-arm64` | **`100.1 KB`** (`102,528 B`) | **`487 ms`** | Mach-O 64-bit arm64 executable (fresh `e59ed10` 3-target build) |
| `.build/ferro-capture-core-linux.o` | `linux-aarch64` | **`118.7 KB`** (`121,592 B`) | **`493 ms`** | ELF 64-bit LSB relocatable, ARM aarch64 |
| `.build/ferro-capture-core-win64.obj` | `windows-x86_64` | **`112.9 KB`** (`115,651 B`) | **`464 ms`** | Intel amd64 COFF object file (link on Windows MSVC/LLD) |
| `dist/FerroCapture.app/Contents/MacOS/FerroCapture` | `macos-arm64` | **`8.6 MB`** (`9,054,080 B`) | **`28.66 s`** (release) | Native SwiftUI 6 app (real Webcam PiP, Presenter Draw/Laser, Click/Key HUD, Pixel Ruler, 4-transport ACP, lazy `CIContext`) |
| `dist/FerroCapture.app/Contents/Resources/ferro-capture-core` | `macos-arm64` | **`100.1 KB`** (`102,528 B`) | bundled | Exact match with `.build/ferro-capture-core` |
| `plugin/runtime/ferro-capture-macos-arm64` | `macos-arm64` | **`5.3 MB`** | included in release | Unified AI-native CLI & stdio JSON-RPC 2.0 MCP server (`45` commands, `4` workflows, `v0.4.0`) |
| `plugin/runtime/ferro-capture-windows-x86_64.exe` | `windows-x86_64` | **`535 KB`** (`547,938 B`) | included in release | Framework-dependent single-file `.NET 8` CLI & MCP server (`45` commands, `v0.4.0`) |

## 2. Plugin, CLI & Cross-Platform Verification

| Check | Result | Notes |
| :--- | :---: | :--- |
| **`plugin/` JSON manifests** | **`11 / 11` valid** | 5 plugin manifests in strict `0.4.0` lockstep, 5 MCP configs, `vendor.json` |
| **`plugin/runtime/ferro-capture`** | **Executable (`-rwxr-xr-x`)** | Smart launcher resolving native binary |
| **`ferro-capture help --json`** | **`schema_version: 1`, `v0.4.0`** | **`45`** commands across macOS/Linux/Windows, `4` workflows, 1:1 CLI == MCP |
| **`ferro-capture help --llms`** | **`1,643 B` (macOS) / `1,594 B` (Linux) / `1,177 B` (Windows)** | One-shot agent context cheat sheet (`< 2 KB` budget) |
| **MCP stdio JSON-RPC 2.0** | **Pass (`45` macOS / `45` Linux / `45` Windows tools)** | `initialize` (`0.4.0`), `tools/list`, fail-closed `mcp-policy.json`, 8 new agentic verbs |
| **Live Media & WebP Smoke** | **Pass** | `capture-annotate --format webp`: real lossless `RIFF WEBP` (`isFallback: false`, `30,560 B`, `ImageIO` decoded `320×268`); `capture-assert-visual` (`passed: true, diffPercent: 0`); `vault-semantic-search`, `vault-dedupe`, `vault-retention`, `sop-generate` |
| **Completeness Ratchet (`scripts/ratchet-completeness.sh`)** | **`46 / 46` pass (`0` gaps)** | Permanently locked at `.ratchet/full-implementation.json` `"currentCeiling": 0` |
| **Linux GTK4/Wayland + X11 Suite (`mass-laptop01`)** | **`30 / 30` pass (`0.151s`)** | Live Ubuntu 24.04 x86_64: 26 hotkeys, 45 CLI/MCP verbs (`1,594 B`), FTS5, `dHash`, pixel-diff, retention, event bus, Xvfb GTK4 mapped (PR #50) |
| **Windows WinUI 3 Host (`hosts/windows-winui3/`)** | **`13 / 13` xUnit pass (`182 ms`)** | Verified on `mass-laptop01` (.NET 8.0.34, `0` warnings; PR #49): native WGC/MF interop, QR decoder, 26 hotkeys, 45 CLI/MCP verbs (`1,177 B`), `ferro-capture-windows-x86_64.exe` (`535 KB`); `win11-ide` GUI launch awaits `~/.ssh/vm_ed25519.pub` in `administrators_authorized_keys` |

## 3. Runtime & Hot-Path Benchmarks (Round 3 Verified)

| Metric | Measured Value | Notes |
| :--- | :---: | :--- |
| **Live `FerroCapture.app` Idle CPU** | **`0.0%`** | Measured via `ps -o %cpu,rss,comm -p 10261` steady-state (`e59ed10`) |
| **Live `FerroCapture.app` RSS** | **`137.6 MB`** (`140,880 KB`) | Full SwiftUI 6 + Vision + ScreenCaptureKit + AVFoundation + SFSpeech runtime (PID `10261`, `e59ed10`); **`ferro-capture-core` child RSS: `1.3 MB` (`1,328 KB`)** |
| **`PiiScanner.scan` (500 calls)** + **`HotkeyRegistry.detectConflicts` (1,000 calls)** | **`19 ms` total** | Debug build; precompiled `NSRegularExpression`, zero per-call compile |
| **`ImageStudioRenderer` (render + PNG + PDF + stitch)** | **`14 ms`** | Debug build, off-main-thread CoreGraphics + lazy `CIContext` |
| **`OAuthLoopbackServer` (real BSD socket HTTP round-trip)** | **`16 ms`** | Ephemeral `127.0.0.1:<port>/callback` + state validation |
| **`SmartGifEncoder` + `ScrollStitchEngine` (sticky-header dedupe)** | **`1 ms`** | Strided FNV-1a row hashing |
| **Swift Test Suite (`FerroCaptureKitTests`, `FerroCaptureCliTests`, `FerroCaptureAcpTests`)** | **`197 / 197` pass (`v0.4.0`)** | `0` failures (`154` + `22` + `21`) even with live `dist/FerroCapture.app` running |

## 4. Live `ferro-desktop` Acceptance Gates

| Gate | Session | Actions Verified | Live Screenshots |
| :--- | :--- | :--- | :--- |
| **Gate 1–2 (Round 1)** | `fc-step1/2` | Launched `dist/FerroCapture.app`, verified `Capture`, `Studio`, `Vault`, `Pipelines`, `AI Studio`, `Settings`, PKCE URL copy, `Ferro Light` | `01-capture-hub.png`, `01-image-studio.png`, `02-storage-pkce.png` |
| **Gate 3–4 (Round 1)** | `fc-step34` | `Reframe 9:16`, `Export Smart GIF`, `Build SOP`, `Build Pipeline`, `Approve & Apply`, Hotkey presets | `01-video-studio.png`, `02-ai-proposal.png`, `03-pipelines-applied.png` |
| **Gate 5 (Round 2)** | `qa-r2` | 12/12 screens `Δ=(0.0,0.0,0.0,0.0)` / `cy=25.0 pt`; zero-stub grep clean; `Access Token` blur zero peeking; real `fc-smoke.mp4` Vault indexing | `02a-image-studio-default.png`, `04-vault.png`, `06b-ai-studio-proposal.png` |
| **Gate 5 (Round 3)** | `qa-r3` | **12/12 screens `Δ=(0.0,0.0,0.0,0.0)` / `cy=25.0 pt`** (`1686×1083`); `Webcam Bubble: Off` default; Video Studio `Start Recording`/`Remove Silence`/`Generate Captions`; AI Studio dynamic `Ollama · qwen3.8-fast:latest` + dynamic `Attached context:` (`Δcy=0.00 pt`); `stdio MCP Ready · 35 tools` + live `studio-export`/`video-silence-trim`/`record-start` audit log | `01-capture-hub.png`, `02a-image-studio-default.png`, `03-video-studio.png`, `06-ai-studio.png`, `10-settings-cli-mcp.png`, `12-capture-hub-ferro-light.png` |
| **Stage 4 macOS E2E (`cd27474` / `e59ed10`)** | PR #20 / #21 | **12/12 screens `Δ=(0.0,0.0,0.0,0.0)` / `cy=25.0 pt`**; zero fake data verified; `Open With` PNG & 2s MP4 (`No audio track`); `Test MCP healthy · 35 tools · 80 ms`; isolated `mcp-policy.json` guard verified; Google Drive & Photos `Connected`; `MacPermissionsService` + draggable `FerroCapture.app` chip + inline `Grant Access` verified clean (`PID 10261`: `137.6 MB` app RSS, `1.3 MB` core RSS, `0.0%` CPU). | `s4-02` … `s4-15`, `pr20-02-settings-permissions-dnd.png`, `pr21-01-capture-hub-fixed.png` |
| **v0.3.0 Pre-Release (`f8e41e3`)** | PR #43–#46 | Developer ID signed `dist/FerroCapture.app` (`codesign --verify --deep --strict` PASS); `Live Privacy` toggles (Settings & Video Studio), `HEIC (Small)` popover label, `MCP healthy · 37 tools · 7 ms`; live Google Drive (`448 ms`, token refresh, uploaded + share link copied) & Google Photos (`366 ms`, expired token auto-refreshed, uploaded, `supportsShareLink: false` verified); `164/164` Swift tests pass with live app running | `pra-01-settings-capture-privacy.png` … `pra-04-storage-pre-oauth.png` |
| **v0.4.0 Live E2E & RSS (`83a3cd8`)** | PR #49–#55 | **9/9 screens `cy = 25.0 pt`, `Δ = (0,0,0,0)`** (`1260×780`, dark `ferro` theme); real lossless `WebP` (`30,560 B`, `ImageIO` decoded `320×268`); `27 active · 0 conflicts` hotkeys; `stdio MCP Ready · 45 tools`; live audit log verified; active RSS `260.1 MB` → tray-only idle **`237.3 MB` (`-22.8 MB`, `0.0%` CPU)**, core child `2.2 MB` | `v04-00-capture-hub.png` … `v04-08-settings-cli-mcp.png` |
| **Stage 2 Linux Live (`mass-laptop01`)** | PR #17 | Ubuntu 24.04 x86_64 (`Xvfb :114/:115`): `27/27` tests, X11 `import` + `xclip` roundtrip (`8,960 B`), CLI `help --llms` (`1,392 B`), MCP stdio (`30` tools), tarball `286 KB`, 6 GTK4 screenshots inspected (`ferro` & `obsidian`, Image Studio, AI Studio, Settings Capture/Editor, Storage) | `01-capture-hub.png` … `06-ai-studio.png` |
| **Stage 3 Windows Tests (`mass-laptop01`)** | PR #15 | .NET 8.0.34 / SDK 10.0.116: `9/9` xUnit tests passing (`107 ms`), `0` warnings; `win11-ide` VM running with SSH/RDP open, pending authorized credentials for native MSIX GUI build | N/A (headless test verified) |
