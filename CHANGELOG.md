# Changelog

All notable changes to **FerroCapture** are documented in this file.
This project follows [Semantic Versioning](https://semver.org/) and GitFlow (`develop` integration branch, `release/vX.Y.Z` → `main` production tags).

## [0.3.0] - 2026-12-31

### Added
- **Crosshair Magnifier, 25 Global Hotkeys & Live Recording HUD (PR #31, #32, #33, #35, #36, #38):**
  - Added mouse-following crosshair region selection with persistent offset magnifier loupe and live modifier preview with Command key-equivalent interception.
  - Expanded universal `@ferro/hotkeys@1` registry to **25 actions** across all 3 platforms (including dedicated `capture_region_image` and `record_region_video` bindings) and preserved pipeline hotkey registration with compact Settings toolbar layout.
  - Added live recording frame border, floating stop HUD, menu-bar/top-bar stop controls, and full Capture & Audio Settings controls.
- **Full-Size Studio Viewers, Instant Clipboard & Quick Shelf Auto-Hide (PR #34, #37, #41):**
  - Sized Image and Video Studio viewers proportionally full-size with instant clipboard copy on capture.
  - Fixed Capture Hub bar wrapping and pipeline step clipping; bounded Quick-Access shelf preview with configurable auto-hide timer.
- **Memory-First `ScreenCaptureKit` Capture Pipeline (PR #40):**
  - Implemented memory-first `ScreenCaptureKit` capture pipeline with bounded `CaptureMemoryPool` spill cleanup, removing `screencapture` subprocess calls from CLI capture paths.
- **Live Privacy, Webcam Corners, 37 CLI/MCP Verbs & `replay-save` IPC (PR #43, #44, #45):**
  - Added Live Privacy exclusions (`SCContentFilter` + Settings and Video Studio toggles), configurable webcam corner positioning, honest `HEIC (Small)` format labeling on macOS (where native WebP encoding is unavailable), and `replay-save` IPC bridge.
  - Reached exact 1:1 **`37` CLI/MCP verb parity** across macOS (`help --llms` `1,796 B`), Linux (`1,530 B`), and Windows (`1,421 B`).
  - **Linux (`hosts/linux-gtk4-wayland/`, PR #44):** 25 hotkeys, 37 CLI/MCP verbs, split editor, Quick Shelf auto-hide, Live Privacy, and `29/29` unit tests passing.
  - **Windows (`hosts/windows-winui3/`, PR #45):** 25 hotkeys, 37 CLI/MCP verbs, Live Privacy, Quick Shelf, `12/12` `.NET 8` xUnit tests passing, and vendored `plugin/runtime/ferro-capture-windows-x86_64.exe` (`473 KB`).
- **CI Upgrade & Pre-Release Fixes (PR #39, #42, #46):**
  - Upgraded CI to `ferro-workflows@v1.4.0`, pinned `Ferro v0.5.2` / `ferro-ui@v0.4.0`, and enabled auto-backmerge.
  - Updated Studio cloud upload (`StudioUploadResolver`) to upload the currently loaded image (indexing external files directly instead of falling back to `vaultEntries.first`), and isolated `testReplaySaveIpcContractRoundTrip` from live running `FerroCapture.app` instances.

### Verified
- **Test suites:** `164/164` macOS Swift tests (`137` Kit + `18` CLI + `9` ACP), `29/29` Linux host tests, `12/12` Windows `.NET 8` xUnit tests, and `39/39` completeness ratchet checks (`0` gaps).
- **Live OAuth & media:** Developer ID signed `dist/FerroCapture.app` verified Google Drive & Google Photos OAuth token auto-refresh, Drive upload with share link copied, and Photos upload with `supportsShareLink: false`.
- **Linux & Windows:** Live Linux (`mass-laptop01`) `29/29` + Xvfb `capture-display` + GTK4 mapped; Windows cross-compiled `ferro-capture-windows-x86_64.exe` (`473 KB`) + `12/12` `dotnet test` on `mass-laptop01`. Native `win11-ide` GUI launch awaits adding `~/.ssh/vm_ed25519.pub` to `administrators_authorized_keys`.

## [0.2.1] - 2026-12-30

### Added
- **Fail-Closed macOS Permissions, Relaunch & TCC Recovery (PR #25, PR #26):**
  - Enforced fail-closed macOS permission gating across capture, recording, and CLI preflight, added the dedicated `Privacy & Security` Settings tab + drag-and-drop `FerroCapture.app` card, and added `NSSpeechRecognitionUsageDescription` to `Info.plist`.
  - Added modal-sheet-safe relaunch, stale TCC `Reset Entry` action, first-mouse dragging on the app bundle chip, and single primary CTA hierarchy.
- **Permissions Sheet Polish, Hardened-Runtime Signing & `.dmg` Packager (PR #27 `7cb97b2`):**
  - Widened `MacPermissionsSheetView` to `680pt` and aligned `Reveal in Finder` / `Continue` cleanly to the right edge when permissions are ready.
  - Updated `scripts/bundle-macos.sh` with `FERRO_AUTO_DEV_SIGN=1`, inner-binary-first signing (`ferro-capture-core`, `ferro-capture`), automatic `--options runtime --timestamp` for `Developer ID Application` identities, and `codesign --verify --deep --strict`.
  - Added `scripts/package-macos-dmg.sh` creating compressed `UDZO` `.dmg` archives with optional signing and Apple `notarytool` + `stapler` integration.
- **Cross-Platform Marketplace Vendoring (PR #28 `baa7fb8`):**
  - Added `runtime/ferro-capture-linux-x86_64` (`100755`) to `plugin/vendor.json` `output` so `Helms-AI/ferro-marketplace` vendors both macOS and Linux runtime launchers.

## [0.2.0] - 2026-12-30

### Added
- **Zero-Fake Studios & Default Image Editor (macOS, PR #16 `6961539`):**
  - Removed all pre-seeded Studio/AI sample data, preview mock cards, fake tokens, and synthetic waveforms across Image Studio, Video Studio, and AI Studio; empty states now present honest actions (`Capture Region`, `Open Image`, `Open Video`, `Start Recording`) and disabled export/upload controls with inline reasons.
  - Declared `CFBundleDocumentTypes` (`CFBundleTypeRole = Editor`) for PNG, JPEG, WebP, TIFF, GIF, HEIC, BMP, MP4, and QuickTime MOV in `scripts/bundle-macos.sh`, wired `FerroCaptureAppDelegate.application(_:open:)` and `.onOpenURL`, and added `DefaultImageEditorService` + **Set as Default Image Editor** control in Settings → Capture & Audio.
  - Added persisted `openInEditorAfterCapture` and `autoCopyVideoToClipboard` settings alongside `autoCopyToClipboard`, dual clipboard copy (`image` + `NSURL` file reference for stills, `NSURL` for videos/replays), real per-track audio waveform extraction (`AudioWaveformExtractor.extractTrackPeaks`), and `playbackSpeedMultiplier` video export wiring.
- **Process-Level `mcp-policy.json` Enforcement & Tray Activity Pulse (macOS, PR #14 `cd27474`):**
  - `McpPolicyGuard.loadPolicy(from:)` and `resolveProcessPolicy(...)` load `<stateDir>/mcp-policy.json` fail-closed for both `ferro-capture` CLI and `ferro-capture mcp`; explicit CLI flags (`--allow-upload`, `--allow-av`, `--no-auto-redact-pii`) override additively while MCP `tools/call` arguments can never override host policy.
  - Added `AuditLogFileWatcher` (`DispatchSourceFileSystemObject` on `<stateDir>/audit.jsonl` with directory-watch fallback) pulsing the `NSStatusItem` button when new `"harness":"MCP"` entries are appended and `pulseTrayOnActivity` is enabled.
  - Added `releaseIdleCachesForTrayMode()` evicting cached `VaultThumbnailCache` entries and posting `ai.ferrocapture.didEnterTrayIdle` when closing the last regular window in tray-only mode (`keepInTray == true`).
- **Full Linux GTK4/Wayland + X11 Parity Host (PR #17 `e875293`):**
  - Multi-view GTK4 app across all 6 `@ferro/theme@1` themes (zero fake data): Capture Hub, Image Studio (Cairo annotations, crop, drop shadow, PNG/JPEG/WebP export), Video Studio, Vault, Pipelines (`pipelines.json`), AI Studio (Ollama + offline fallback + PII redaction), and 5-tab Settings including **Set as Default Image Editor** (`xdg-mime`), `open_in_editor_after_capture`, `auto_copy_to_clipboard`, `auto_copy_video_to_clipboard`, and Google active / others `Coming Soon`.
  - Added X11 capture (`import`, `ffmpeg -f x11grab`, `xdotool`) alongside Wayland (`grim`+`slurp`, `wf-recorder`), `ferro_capture_cli.py` + `plugin/runtime/ferro-capture-linux-x86_64` (`schema_version: 1`, `30` commands, `help --llms` `1,392 B`, stdio MCP with `mcp-policy.json`), and `scripts/package-linux.sh`.
  - Live-verified on `mass-laptop01` (Ubuntu 24.04 x86_64, GTK 4.14.5, Pillow): `27/27` tests passing, exact X11 `import` + `xclip` roundtrip (`8,960 B`), tarball packaged (`286 KB`), and 6 GTK4 Xvfb screenshots inspected.
- **Full Windows WinUI 3 Parity Host (PR #15 `c45526d`):**
  - Complete WinUI 3 MSIX project (`FerroCapture.csproj`, `Package.appxmanifest` with `uap:FileTypeAssociation`, `App.xaml[.cs]`, `MainWindow.xaml[.cs]`, modular zero-fake-data `Views/` across all 7 surfaces and 5 Settings tabs).
  - Implemented `RollingReplayBuffer` segmented replay saving, `SegmentedRecordingPlan` pause/resume recording, native `Windows.Media.Ocr` with `tesseract` fallback, Win32 `CF_DIB`/`CF_HDROP`/`CF_UNICODETEXT` clipboard helper, HKCU default editor registration, `WindowsSettingsStore`, and `WindowsCliMcpHost`.
  - Verified `9/9` portable `.NET 8` xUnit tests on `mass-laptop01` (.NET 8.0.34, `0` failures, `0` warnings). Native WinUI 3 MSIX GUI build pending authorized `win11-ide` VM access.
- **Google-Only Active OAuth & Completeness Ratchet Lock (PR #13 `54637c8`, PR #18 `0746919`):**
  - Enabled Google Drive and Google Photos out of the box via build-time `FERRO_OAUTH_*` injection (`docs/OAUTH_APP_REGISTRATION.md`) while marking unconfigured OneDrive, Dropbox, and Box providers `Coming Soon` (with zero committed placeholder client IDs).
  - Extended `scripts/ratchet-completeness.sh` from 30 to **34 permanent checks** locked at `.ratchet/full-implementation.json` `"currentCeiling": 0` (locking zero-fake studio strings, CLI `mcp-policy.json` loading, `CFBundleDocumentTypes` + open-URL handling, and post-capture editor/video-clipboard settings).
- **macOS Privacy & Security Permissions & Drag-and-Drop (PR #20 `d2ae3bf`, PR #21 `e59ed10`):**
  - Added `MacPermissionsService` (`Screen Recording`, `Accessibility`, `Microphone`, `Camera`, `Speech Recognition` live probes, exact System Settings deep links, request helpers, `Reveal in Finder`, `Refresh`, `Relaunch`, and auto-refresh on activation) plus native AppKit `NSDraggingSource` draggable `FerroCapture.app` icon chip in Settings → Capture & Audio.
  - Added inline `● Screen Recording needed` + quiet `Grant Access` link inside the `Capture Modes` header row (0 added vertical height, preserving `cy = 25.0 pt` top bar and full bottom audio/replay bar at `1260×780`).
  - Added optional `FERRO_CODESIGN_IDENTITY` env var in `scripts/bundle-macos.sh` (defaults to `-` ad-hoc for CI) so macOS TCC permissions persist across rebuilds.
  - Expanded Swift test suite to **`100/100`** passing (`MacPermissionsTests`: 4).
- **Initial `v0.2.0` Foundation (PR #2–#12):**
  - Pure-Ferro MVU core (`ferro-capture-core`: `100.1 KB` / `102,528 B` macOS arm64, `118.7 KB` / `121,592 B` Linux aarch64, `112.9 KB` / `115,651 B` Win64 — all `< 250 KB`), 6 `@ferro/theme@1` themes, 23 global hotkeys, 4-transport `FerroCaptureAcp` engine, `plugin/` (11 valid JSON manifests, `35` macOS CLI/MCP commands), full `AppSettingsStore` + `SMAppService`, storage upload parity (chunked upload, folders, share links), Capture Hub live overlays, Image/Video Studios, Vault, Pipeline Builder, and cross-platform CI verification script (`scripts/verify-crossplatform-ci.sh`).

### Known Limitations & Post-Release Notes
- **macOS signing:** Release archive `ferro-capture-0.2.0-macos-arm64.zip` is ad-hoc signed (`codesign --sign -`). Set `FERRO_CODESIGN_IDENTITY="<Developer ID Application: ...>"` when building with a Developer ID certificate to enable notarization and preserve macOS TCC grants across upgrades.
- **Google OAuth:** Google Drive and Google Photos are active out of the box via build-time `FERRO_OAUTH_GOOGLE_*` injection (`FerroOAuthApps` configured via GitHub Actions Secrets). Microsoft OneDrive, Dropbox, and Box display `Coming Soon` until configured.
- **Windows WinUI 3:** Full project structure, rolling replay, segmented pause/resume, native `Windows.Media.Ocr` path, and `WindowsCliMcpHost` pass `9/9` portable `.NET 8` xUnit tests; native MSIX GUI packaging awaits live `win11-ide` VM verification.
