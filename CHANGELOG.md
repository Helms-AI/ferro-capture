# Changelog

All notable changes to **FerroCapture** are documented in this file.
This project follows [Semantic Versioning](https://semver.org/) and GitFlow (`develop` integration branch, `release/vX.Y.Z` → `main` production tags).

## [Unreleased]

### Added

- The app shows its version as the same quiet text as every Ferro app. Click it to copy the full version for a bug report.
- **Theme style files on macOS** — A theme can come with a style file, and FerroCapture follows it: floating panels, shadows, corners, borders, hover, pressed and selected colors, links, text sizes and weights, headings, line spacing, icon weight, faded controls, movement and text comparisons. Without a style file, nothing changes. Large values stop where the smallest window could no longer hold them, and floating panels keep their text sizes.
- On macOS, **Settings > Appearance** says why a theme's style file is not in use. The theme itself keeps working.

### Changed

- On macOS, the AI prompt and the search boxes for shortcuts and captures keep a thin gray outline while you type. They no longer get the colored focus ring.

## [0.7.0] - 2027-01-02

### Added

- On macOS, a rule can run a pipeline on each picture from a certain app or window. You choose the pipeline, and the screen says where it uploads to. Rules from earlier versions never ran, so they start turned off.
- On macOS, FerroCapture can collect the pictures in a folder, and each new one that arrives. It remembers your choice.
- The develop build of this product can start with a copy of your data.
- Select captures in order, inspect their text, edit titles, notes and sessions, protect keepers and prepare a redacted Markdown brief on macOS, Linux and Windows.
- On macOS, browse in list or grid view, save drafts with their sources, save filters, compare chosen screenshots, search timestamped recording captions and review cleanup candidates. Open a saved capture from the Quick Shelf or ask AI about it directly.
- Check the macOS MCP server against the active library and review proposed tags and removals inside Vault.
- **Shared appearance on macOS** — FerroCapture follows the shared Ferro theme, including installed themes. Existing local choices stay in place. Choose **Follow shared appearance** in Settings → Appearance to switch back.
- **Installed themes change more than colors on macOS** — A theme now sets corners, spacing, motion, body and code fonts, status fills, focus rings and terminal colors. A theme with square corners makes buttons, fields and cards square. Spacing stops at twice the default so that content fits the window. Annotations and captured media keep their own look.

### Changed

- On macOS, Settings, the shortcuts and the menu bar use the names of the Capture screen, such as **Area** and **Long page**. **Save Profile** is gone, because each change is saved at once.
- On macOS, three video and AI settings say what they really do: **Smooth zooming**, **Blur movement** and **Let AI suggest changes**.
- On macOS, the Pipelines screen describes each pipeline in one sentence. The controls for its steps appear when you choose **Edit**.
- On macOS, the Capture screen groups its buttons into pictures, video and tools, and says in plain words what each one does. The options for recordings sit below the video buttons, and your latest captures sit beside them.
- On macOS, `settings-set` refuses `launchAtLogin` and `hideDesktopIcons`. macOS keeps both, so the command used to report success without changing anything.
- Cards on macOS have slightly rounder corners in the default theme, to match the shared corner scale.
- On macOS, the capture cards and the Studio options scroll when the window is short. The capture controls and export buttons stay in view.
- FerroCapture builds and releases with `ferro-kit`, like every other Ferro product. Built programs are no longer committed.
- A preview runs beside the normal app, with its own captures, settings and saved sign-ins.
- The plugin includes a program for Linux on ARM.
- Every program reports its version with `--version`.
- Vault reads through MCP require a time-limited selection. Every local client of the same server can read the approved excerpts for up to 30 minutes. Editing a source or revoking access invalidates the selection. Existing automations that relied on unrestricted Vault reads need a grant.
- macOS migrates the legacy catalog to SQLite on first open and retains the JSON file as a backup. Use the updated app and CLI together. Older versions cannot see new writes.

### Fixed

- On macOS 15, video export no longer crashes on macOS 15 when the app is built with Xcode 26.3.
- On macOS, **Settings > Capture and audio > Copy as** works. It copies a picture as a Markdown link, a table or its text. The choice was saved but never used. Keys, tokens and email addresses are masked in the text.
- On macOS, the settings show install commands for Claude Code and Codex that exist. Cursor and Antigravity get the server settings instead.
- On macOS, notifications stay out of pictures, recordings, replay and GIFs when **Leave out of captures** is on for them. They used to show in all of these, although the switch was on.
- On macOS, Slack and windows with `.env` in the title stay out of replay and GIFs too. They also stay out when they open during a recording. A new `.env` window, or Slack when it starts during a recording, can show for about a second.
- On macOS, the watch folder switch shows whether the folder is really watched. It used to have no effect.
- On macOS, a pipeline stops at a step it does not know, or when there is no text to copy. It used to report success. A pipeline that runs on an existing picture no longer takes a second one.
- On macOS, **Launch at login** and **Hide desktop icons** show what macOS really does. Both used to show On in a new installation, although neither was.
- On macOS, replay shows Off until you turn it on. The app used to say that it kept the last 60 seconds while it kept nothing. Replay also continues after a recording, shows Off when macOS stops it, and forgets what it kept when you turn it off.
- On macOS, screen recordings are no longer called 4K. They are 1920 × 1080.
- AI uses the attached captures even when more recent items exist. A missing or changed source requires reselection.
- Concurrent edits no longer overwrite the full catalog. A failed Trash move on macOS preserves the file and its entry. Linked imports and protected captures stay out of cleanup.
- The command line and agents follow the Vault folder chosen in Settings on macOS, including its permissions.
- On Linux, cleanup skips captures linked from other folders. One linked capture used to stop the whole cleanup.
- The macOS app shows each theme's own fonts. It read the theme's list of fonts as the name of one font, so the wordmark and headings used a fallback font.
- On macOS, the region capture help text is readable in light themes. Click ripples stay visible when animation is off.
- On macOS, small red words are readable in the dark Ferro theme. **● Recording** in Video Studio and **Ghost On** now use the theme's lighter accent text color.

## [0.6.0] - 2027-01-01

### Changed

- **Windows uses the shared command rules.** Every typed command and agent request on Windows now goes through the same argument and policy checks as on macOS. Unknown, repeated or unclear arguments return an error instead of being ignored. Older argument names still work.
- **Windows says what it cannot do.** An argument that Windows used to ignore now returns `UNSUPPORTED_ARGUMENT`. `pipeline-run` no longer reports a run that did not happen. A typed `record-start` returns an error, because the recording ended with the command; agents can still record through the MCP server.
- **Windows cleanup keeps captures that were not uploaded.** `vault-retention` follows the shared default of 30 days and `uploaded_only=true`. Windows does not record uploads yet, so cleanup needs `uploaded_only=false` to remove anything.
- **Linux uses the shared command rules.** Every typed command and agent request on Linux now goes through the same argument and policy checks as on macOS and Windows. Arguments that Linux would ignore return `UNSUPPORTED_ARGUMENT`. Older argument names still work. The plugin ships one small checking program for each processor type (`x86_64` and `aarch64`).
- **Linux cleanup keeps captures that were not uploaded.** `vault-retention` now defaults to `uploaded_only=true`, as on macOS. A capture counts as uploaded when it has a share link. Use `uploaded_only=false` to include every capture.

### Fixed

- `capture-region` on Windows captures the region you name. It used to capture the whole screen.
- A typed `record-start` on Linux now records until `record-stop`. It used to report success and save nothing. `record-stop` waits until the video file is complete.
- A Linux policy file with a value in quotes, such as `"allow_upload": "false"`, no longer counts as permission.

## [0.5.0] - 2027-01-01

### Changed
- **macOS uses the shared CLI:** the plugin launcher now starts `ferro-capture-shared-macos-arm64`, which checks each typed command and agent request before the macOS program runs it. If either program is missing, nothing runs. Linux and Windows are unchanged.
- **Mistakes on the macOS command line return an error.** Unknown arguments, missing values, stray text and repeated arguments were mostly ignored before. For example, `record-start --mic=on` used to record without the microphone. `--name=value` now works.

### Fixed
- **Microphone and camera in the signed macOS app:** the Developer ID build turned on the hardened runtime but did not declare microphone or camera entitlements, which macOS requires before it allows either. The app and CLI now declare them.
- **Signed macOS CLI:** `ferro-capture-dev build macos` now signs `ferro-capture-macos-arm64` with the same identity as the app. `release draft` refuses a CLI without a Developer ID signature, hardened runtime and both entitlements. The marketplace copy is built in CI and is still signed ad hoc.
- **Signing status in the CLI:** `permissions` reported a signed CLI as unsigned, because it checked the folder instead of the program.
- **Oldest macOS for the Ferro programs:** local builds marked `ferro-capture-core` as needing the macOS version of the build machine. Builds now target macOS 14 and fail if a program needs a newer one.

### Added
- **Shared command definition:** `cli/` (Ferro) defines all 45 commands once, with their arguments, effects, permissions and policies. It is the base for one CLI on every platform.
- `ferro-capture-dev check commands` compares each platform's commands with that definition. macOS must match word for word. Linux has 65 known differences and Windows has 74, and those lists may only get shorter.
- **Shared argument and policy rules** (`cli/`): the CLI and MCP read arguments the same way on every platform. Older Linux and Windows names, such as `dry_run`, still work. Unknown, repeated and unclear arguments are refused. Uploads, the microphone and the camera stay off unless the policy file clearly allows them.
- **Shared MCP relay** (`cli/`): checks every agent request before the platform program sees it. The macOS program checks policy again and records refusals in the audit log. `ferro-capture-dev check relay` runs both together.
- **Shared command line** (`cli/`): typed commands go through the same checks. Mistyped arguments, missing values and stray text return an error instead of being ignored.

### Verified
- **Test suites:** `204/204` macOS Swift tests, `31/31` Linux host tests, `13/13` Windows `.NET 8` xUnit tests, `20/20` developer CLI tests, `39/39` shared CLI tests, and `46/46` completeness checks (`0` gaps).
- **macOS, signed build:** a screenshot and a short recording work through the new launcher. With the microphone policy off, `record-start --mic=on` is refused.

## [0.4.2] - 2027-01-01

### Fixed
- **Linux package crash:** the package left out `ferro_capture_v04.py`, so the packaged CLI failed to start. Packaging now includes every host module and starts the packaged CLI before it writes the archive.
- **Linux plugin and download:** `ferro-capture-linux-x86_64` only worked inside this repository, so every command failed for plugin users. It is now one self-contained Python file. It needs `python3`. It is not tied to one processor type, but it has not been tested on ARM.
- **Linux default editor:** "Set as default editor" now registers the launcher that is running, not a path that exists only in this repository.
- **Windows CI gap:** CI now compiles and tests the portable Windows host code, builds and runs the Windows CLI, and fails when the shipped Windows runtime has the wrong version. The syntax check now covers `Views/`, `Cli/` and `Tests/`. CI still does not compile the WinUI 3 app.

### Added
- **Developer CLI:** `ferro-capture-dev` (`tools/dev`, written in Ferro) replaces all eight shell scripts. It builds, tests, checks, packages and prepares releases. It also changes the version everywhere with one command.
- `ferro-capture-dev check version` fails when any file, the changelog or the Windows runtime is out of step with `VERSION`.
- `ferro-capture-dev check mic-policy` confirms on a live server that agents cannot turn on a blocked microphone.

### Verified
- **Test suites:** `199/199` macOS Swift tests, `31/31` Linux host tests, `13/13` Windows `.NET 8` xUnit tests, `15/15` developer CLI tests, and `46/46` completeness checks (`0` gaps).
- **Linux:** on x86_64, the plugin folder works alone: the launcher starts, the MCP server lists 45 tools, and uploads stay blocked by policy.
- **macOS:** with the microphone policy off, the signed build refuses direct microphone requests.

## [0.4.1] - 2027-01-01

### Fixed
- **macOS microphone policy bypass:** `record-start` with `mic` set to `on` no longer gets past the `Allow MCP mic & camera` policy. The policy check and the command handlers now share one boolean parser. Other arguments can no longer smuggle flags such as `--mic` or `--allow-av` into the background recording worker.

### Verified
- **Test suites:** `199/199` macOS Swift tests (`154` Kit + `24` CLI + `21` ACP), `30/30` Linux host tests, `13/13` Windows `.NET 8` xUnit tests, and `46/46` completeness ratchet checks (`0` gaps).
- **Live macOS check:** with the microphone policy off, the signed build refused direct microphone requests, and a recording started with a smuggled flag had no audio track.

## [0.4.0] - 2026-12-31

### Added
- **Studio, Video, Metal & Cross-Platform Native Capture (PR #53, #49, #55):**
  - **#1 Canvas Loupe, Snap & Resize Handles:** `AnnotationKind.magnifyLoupe`, optional annotation style overrides (`strokeColorHex`, `strokeWidth`, `fontSize`, `magnifyZoom`), `CanvasSnapEngine` alignment guides, `CanvasHandleHitTest` corner resize handles, and inline inspector style controls.
  - **#2 Visual Pixel-Diff & Heatmap:** `VisualDiffEngine` (`sideBySide`, `curtainSplit`, `heatmapOverlay` + comparison card export) wired from Vault `Diff` into Image Studio.
  - **#3 Video Studio Trim, Speed, Captions & Focus:** Non-destructive per-segment trim offsets and `0.5×–4.0×` speed multipliers (`ClipTimeline`), inline editable caption cues (`SrtCaptionGenerator`), and click-to-reposition `AutoZoomKeyframe.clamped`.
  - **#4 Lossless WebP (`VP8L`) & Optimized PNG:** Pure-Swift RIFF/VP8L `WebPEncoder` (`isFallback: false`, `ImageIO` round-trip verified), `PngOptimizer` palette quantization + metadata stripping, and `PNG (Optimized)` / `WebP (Lossless)` / `HEIC (Small)` in Studio & Settings pickers.
  - **#5 Multi-Monitor Window-Lock Recording:** `RecorderConfig.lockToWindowID` + `followWindowAcrossDisplays` using `SCContentFilter(desktopIndependentWindow:)` across Capture Hub & Video Studio.
  - **#8 Hardware Metal Video Composition:** `MetalVideoCompositor` (`NSLock`-guarded for Swift 6.0 / macOS 15 CI) with CPU fallback and cache purging inside `VideoExporter`.
  - **#10 Windows Native WGC/MF & QR (PR #49):** `INativeVideoRecorderBackend` (`Direct3D11CaptureFramePool` / `IMFSinkWriter` interop, `ffmpeg` strictly fallback) + `INativeBarcodeDecoder` (WinRT first, `zbarimg` fallback).
- **Performance, Vault FTS5 & Automation (PR #52, #55):**
  - **#6 & #7 Tray Memory Purge & Zero-Copy `CGImage`:** `TrayMemoryPurger`, `CaptureMemoryPool.purgeForTrayIdle()`, `MetalVideoCompositor.shared.clearCaches()`, and zero-copy `CGImage` handoff (`storeDirectImage` / `CaptureClipboard.copyDirectImage`).
  - **#9 SQLite FTS5 & 64-bit `dHash`:** `VaultIndexFts5` (`vault_fts` BM25 + `vault_hashes`), `PerceptualHash.dHash`, and near-duplicate cluster detection wired into `LocalVaultStore`.
  - **#11–#15 Automation & Event Bus:** `AutoPipelineRouter` app/window triggers (`auto-pipelines.json`), `ClipboardFormatPreset` + `OcrTableDetector` (Markdown/CSV tables), `WatchFolderIngestor` (SHA-256 dedupe + OCR/PII), `RetentionPlanner` (dry-run default, protects pinned/tagged), and `CaptureEventBus` (`O_APPEND` PII-scrubbed `events.jsonl` + allowlisted non-shell hooks).
- **AI Multimodal Copilot & Agentic 45-Verb Parity (PR #51, #54, #49, #50, #55):**
  - **#16 Semantic Multimodal Vault Search:** `SemanticVaultIndex` (`VNGenerateImageFeaturePrintRequest` + concept synonym expansion + BM25/trigrams + optional Ollama embeddings).
  - **#17 Smart Context-Aware Visual PII Redaction:** `SmartRedactionEngine` (`PiiScanner` + currency/internal hostname/sender/SSN/Luhn credit-card/customer-column heuristics + opt-in face detection & local Ollama vision).
  - **#18 1-Click Workflow Document Generator:** `WorkflowDocumentGenerator` (`SOP`, `PR Walkthrough`, `Bug Ticket`) with click-timestamp keyframes, step badges, aligned captions, and PII scrubbing.
  - **#19 37 → 45 CLI/MCP Parity & Ratchet Lock:** Added `capture-wait-for-change`, `capture-assert-visual`, `capture-annotate`, `vault-semantic-search`, `vault-dedupe`, `vault-retention`, `replay-ask-ai`, and `sop-generate` across **macOS, Linux, and Windows** (`help --llms`: macOS `1,643 B`, Linux `1,594 B`, Windows `1,177 B`; `46/46` completeness ratchet checks locked at `0`).
  - **#20 Live Replay Co-Pilot & 26th Hotkey:** `ReplayCopilotService` + `HotkeyAction.askAiReplay` (`⌥⌘A` / `Alt+Super+A` / `Alt+Win+A`, `26` global bindings across all 4 presets + `27 active · 0 conflicts` with 1 user pipeline).

### Verified
- **Test suites:** `197/197` macOS Swift tests (`154` Kit + `22` CLI + `21` ACP), `30/30` Linux host tests, `13/13` Windows `.NET 8` xUnit tests, and `46/46` completeness ratchet checks (`0` gaps).
- **Live macOS E2E & Benchmarks:** Developer ID signed `dist/FerroCapture.app` (`9/9` screens `cy = 25.0 pt`, `Δ = (0,0,0,0)`); real lossless `.webp` (`RIFF WEBP`, `30,560 B`, `ImageIO` decoded `320×268`); active RSS `260.1 MB` → tray-only idle RSS **`237.3 MB` (`-22.8 MB`, `0.0%` CPU)**, core child `2.2 MB`.
- **Platform notes:** Windows cross-compiled `ferro-capture-windows-x86_64.exe` (`535 KB`, `45` verbs) verified via `dotnet test` on `mass-laptop01`; native `win11-ide` GUI launch awaits adding `~/.ssh/vm_ed25519.pub` to `administrators_authorized_keys`.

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
