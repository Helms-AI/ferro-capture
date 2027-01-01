# FerroCapture — Product Plan & Roadmap

## Vision

**FerroCapture** combines the best screenshot, scrolling capture, pinning, offline OCR, annotation, beautification, video recording, replay buffer, and post-capture automation features from leading free and paid utilities into a single ultra-light native cross-platform app—with **zero proprietary hosting**, **zero memberships**, and **zero vendor lock-in**.

Users store captures locally by default or sign straight into their own OAuth cloud storage accounts (all enabled out of the box).

## Locked Decisions

| Decision | Locked Choice |
| :--- | :--- |
| **Product Name** | `FerroCapture` |
| **Repository** | `/Users/ryan/GitHub/helms-ai/ferro-capture` |
| **App Deliverables** | `FerroCapture.app` (macOS), `ferro-capture.exe` (Windows), `ferro-capture` (Linux + universal plugin CLI/MCP launcher) |
| **Compiled Core Binary Name** | **`ferro-capture-core`** (e.g., `.build/ferro-capture-core`, bundled at `Contents/Resources/ferro-capture-core`). **Distinct from the read-only external `ferro` compiler (`Helms-AI/ferro`), which we never modify** |
| **AI Core (`FerroCaptureAcp`)** | Zero-subscription 4-transport ACP engine matching FerroDisk (Local Ollama vision/text, ACP stdio, streaming CLIs, offline deterministic fallback) + `Read-Only` / `Propose` (`FERRO_PROPOSAL`) guard + capture-native AI superpowers (see `docs/AI_AND_MCP.md`) |
| **Universal Plugin & AI-Native CLI/MCP** | `ferro-capture@helms-ai` (`plugin/` matching `ferro-desktop`): 11 JSON manifests (5 plugin manifests in `0.3.0` lockstep), 1:1 GUI == CLI == stdio MCP (**`37` commands across macOS, Linux, and Windows**; `4` workflows), fail-closed `mcp-policy.json` privacy gates (additive CLI flags, immutable under MCP args), plus `help --json` / `help --llms` (`1,796 B` macOS, `1,530 B` Linux, `1,421 B` Windows) / actionable JSON error envelopes |
| **Hosting / Accounts** | None. Zero FerroCapture cloud, zero accounts, zero subscriptions, zero telemetry |
| **Storage Providers** | 9 built-in providers (`@ferro/storage@1`): Local Folder, Google Drive (`drive.file`), Google Photos (`appendonly` + `readonly.appcreateddata`, `supportsShareLink: false`), Apple iCloud Drive / Photos (macOS-only in pickers), Nextcloud / WebDAV, and S3-Compatible BYO (AWS S3, Cloudflare R2, Backblaze B2, MinIO) active; Microsoft OneDrive, Dropbox, and Box labeled **Coming Soon** until OAuth app credentials are configured via `FERRO_OAUTH_*` or BYO override (PR #13; zero committed placeholder client IDs) |
| **Native Host Build Order** | **macOS SwiftUI 6 first** (mirroring `MangoDisk/ferro-app`), with `ferro-plugger` contracts and full typed host parity layers for Windows WinUI 3 and Linux GTK4/Wayland |
| **Universal Global Hotkeys** | Every single feature—**25 actions** across still capture (incl. `capture_region_image` & `record_region_video`), video/GIF/replay/presenter controls, OCR/QR/pin/ruler tools, main window/vault, and user-created pipelines—is globally hotkeyable with live conflict detection and switchable presets (`Ferro Default`, `macOS Native`, `CleanShot`, `ShareX`) |
| **Full-Feature System Tray Menu** | Persistent OS tray/menu-bar icon (`NSStatusItem` / Windows NotifyIcon / Linux StatusNotifierItem) that opens the main app AND exposes every feature, active save target, recent captures, pipelines, and settings directly via a high-craft categorized menu with right-aligned shortcuts |
| **Logo & Brand Family** | Same visual family as FerroDisk (dark brushed forged-steel rounded squircle, machined metallic bezel, sculptural beveled `F`, `#dc2626` crimson accent glow) with locked **Concept D2 — Shutter + Viewfinder + Tally** |

## Phased Process

1. **Phase 1 — Planning (Approved):** Competitive audit, combined feature matrix, storage/OAuth specification, architecture, roadmap.
2. **Phase 2 — Logo & Branding (Locked):** Concept D2 app icon (`branding/AppIcon.icns`, `1024/512` PNGs), monochrome tray SVGs, dark/light wordmarks, `docs/BRANDING.md`.
3. **Phase 3 — Mockups (Complete):** 11 interactive surfaces + Ferro Light parity in `mockups/`.
4. **Phase 4 — Implementation (`v0.3.0` Released):** Milestones M1 → M3 below.

## Delivery Milestones

### Milestone 1 — Core Capture, Local Vault & OAuth Storage (macOS First)
- `ferro-capture-core` pure-Ferro MVU core (`100.1 KB` / `102,528 B` macOS arm64, `118.7 KB` / `121,592 B` Linux aarch64, `112.9 KB` / `115,651 B` Windows x86_64 — all `< 250 KB`) + `plugger.lock` + `ferro-ui` 6 live themes + `78/78` `UiAuditVisitor` envelopes `audit_ok: true`.
- Global hotkey daemon (23 actions, 4 presets) + `NSStatusItem` menu-bar HUD with live MCP activity pulse (`audit.jsonl` watcher) and tray-only idle thumbnail cache eviction (PR #14).
- macOS Privacy & Security permissions panel (`MacPermissionsService` + native AppKit `NSDraggingSource` draggable `FerroCapture.app` icon chip, 5 System Settings deep links, `Reveal in Finder`, `Refresh`, `Relaunch`, auto-refresh on activation; PR #20) and inline `● Screen Recording needed` + `Grant Access` in Capture Hub header (`cy = 25.0 pt`, PR #21).
- Region capture (with 8× pixel magnifier loupe & live coordinate/dimension HUD), Smart Window / UI element auto-detect, Fullscreen / Active Display / All Displays, Repeat Last Region, self-timer, auto-hide desktop icons.
- Default image editor registration (`CFBundleDocumentTypes` `Editor` role, `application(_:open:)` / `.onOpenURL`), post-capture auto-open in Studio (`openInEditorAfterCapture`), and dual clipboard copy (`autoCopyToClipboard` + `autoCopyVideoToClipboard`, PR #16).
- Precision utilities: pixel distance ruler, screen crosshair, eyedropper color picker (`HEX`, `RGB`, `HSL`, `OKLCH`).
- Quick-Access floating shelf (drag out, copy, pin, annotate, beautify, OCR, upload).
- Pin-to-Screen floating windows (resize/opacity scroll, click-through ghost mode, grouping, live OCR on pins).
- Offline local OCR (Apple `Vision`) & QR/barcode decoder + direct OCR-to-clipboard capture.
- Non-destructive vector annotator (arrows, shapes, pen, highlighter, text, auto-incrementing Step Numbers, loupe callout, blur/pixelate/redact, spotlight, crop/resize).
- Beautifier Studio (padding, gradients/mesh/custom wallpapers, rounded corners, layered shadows, aspect presets) + smart local PII/secret auto-redaction.
- Local Vault with indexed search (app, OCR text, tags, date, dimensions, type) + filename templates.
- `@ferro/storage@1` provider registry with all 9 providers enabled by default, OAuth 2.0 PKCE (`S256`) loopback login, Keychain token storage, and custom OAuth client ID override.

### Milestone 2 — Video, GIF & Replay Studio (macOS)
- Hardware-accelerated screen/window/region video recording (`ScreenCaptureKit` + `VideoToolbox`, up to 4K 60fps).
- Separate System Audio (per-app or global) and Microphone tracks, live mute, noise suppression, auto-ducking.
- Webcam overlay bubble (circle, rounded rect, split-screen, optional background blur/cutout).
- Live presenter annotation/laser pointer, click ripples, optional Keystroke HUD.
- Rolling Replay Buffer (`30s / 60s / 120s` ring buffer saved retroactively via hotkey).
- Animated exports: GIF, Animated WebP, APNG with palette quantization, FPS control, and target file-size presets (GitHub 10 MB, Discord 25 MB, Slack 8 MB).
- Non-destructive trim/split/cut timeline and per-track audio leveling.

### Milestone 3 — Pro Polish, Automation & Cross-Platform Parity
- Vertical, horizontal, and 2D panoramic scrolling capture (`ScrollStitchEngine` FNV-1a sticky-header dedupe).
- Cursor/click telemetry recorder + Screen-Studio-style auto-zoom on clicks, cursor path smoothing, dynamic 9:16 reframing.
- On-device captions (`.srt`) and illustrated SOP Markdown export.
- Composable ShareX-style visual post-capture pipelines.
- Headless CLI + stdio MCP server (**`37` verbs across macOS, Linux, and Windows**, `mcp-policy.json` enforced fail-closed).
- **Linux GTK4/Wayland + X11 (`hosts/linux-gtk4-wayland/`, PR #17, #44):** Full multi-view GTK4 app across 6 themes (zero fake data), 25 hotkeys, split editor, Quick Shelf auto-hide, Live Privacy, default image editor (`xdg-mime`), `ferro_capture_cli.py` + `plugin/runtime/ferro-capture-linux-x86_64` (`37` verbs, `1,530 B`). Live-verified on `mass-laptop01` (`29/29` tests, Xvfb `capture-display` + GTK4 mapped).
- **Windows WinUI 3 (`hosts/windows-winui3/`, PR #15, #45):** Complete MSIX project, 25 hotkeys, Live Privacy, Quick Shelf, rolling replay & segmented pause/resume recording, native OCR + fallback, Win32 clipboard, default editor registration, `WindowsCliMcpHost` (`37` verbs, `1,421 B`), and cross-compiled `plugin/runtime/ferro-capture-windows-x86_64.exe` (`473 KB`). Verified `12/12` xUnit tests on `mass-laptop01` (.NET 8.0.34); `win11-ide` GUI launch awaits adding `~/.ssh/vm_ed25519.pub` to `administrators_authorized_keys`.
- **Completeness Ratchet (`scripts/ratchet-completeness.sh`):** **`39/39` checks** permanently locked at `"currentCeiling": 0` (including zero fake studio strings, CLI `mcp-policy.json` loading, Live Privacy wiring, no CLI `screencapture` subprocess, and CLI settings verbs).
- **Live macOS Verification & Signing (`v0.3.0`):** Developer ID signed `dist/FerroCapture.app` (hardened runtime, `FerroOAuthApps` Google injected), live Google Drive & Photos OAuth token auto-refresh, Drive upload with share link, Photos upload (`supportsShareLink: false`), `HEIC (Small)` label, `StudioUploadResolver` active-image uploads, `replay-save` IPC bridge, `164/164` Swift tests (`137` + `18` + `9`), pinned `Ferro v0.5.2` CI / `ferro-ui@v0.4.0`.

## Performance Budgets

| Metric | Target | Current (`v0.3.0` Ledger) |
| :--- | :--- | :--- |
| Idle memory (resident, menu bar / tray) | `< 45 MB` (core child `< 2 MB`) | **`137.6 MB`** (`140,880 KB`) SwiftUI+Vision+SCK+AVFoundation+SFSpeech app / **`1.3 MB`** (`1,328 KB`) core child (PID `10261`, `e59ed10`) |
| Idle CPU | `< 0.1%` | **`0.0%`** steady-state idle |
| Pure-Ferro core binary (`ferro-capture-core`) | `< 250 KB` | **`100.1 KB`** (`102,528 B`) macOS / **`118.7 KB`** (`121,592 B`) Linux / **`112.9 KB`** (`115,651 B`) Win64 |
| Global hotkey → crosshair overlay | `< 50 ms` | Measured on live macOS host |
| Hardware 4K 60fps recording overhead | Zero software-encode CPU spikes | VideoToolbox hardware H.264/HEVC |
| Theme hot-swap latency | `< 16 ms` (single frame, all 6 themes) | Single-frame `@ferro/theme@1` swap |

## Anti-AI-Slop UX Invariants

- **Badge budget:** At most `1` semantic status indicator + `1` category tag per list/table/card row; secondary metadata rendered as quiet text or inside a detail inspector.
- **Single primary CTA:** Solid primary accent fill reserved for at most one action per surface; repeating row actions use quiet/secondary styles.
- **Chrome ceiling:** At most `2` stacked horizontal toolbars above primary content; single dismiss/back and single refresh control per surface.
- **Custom themed controls:** Zero unstyled native OS pickers/menus/toggles clashing with active `@ferro/theme@1` themes (mirroring FerroDisk's `ThemedMenuPicker` approach).
- **Non-occluding overlays:** Quick-Access shelf, HUDs, and toolbars claim safe layout space or park cleanly—never covering active capture content, footers, or pagination.
- **Technical casing & clean chrome:** Never uppercase contract IDs, file paths, Git refs, or CLI flags; zero leaked internal IDs, raw tokens, or template placeholders.
