# Competitive Audit & Combined Feature Matrix

## 1. Surveyed Utilities (35 Tools Across 5 Categories)

Every feature in FerroCapture is distilled from best-in-class free, open-source, tipware, and commercial screen/video capture utilities—while deliberately **excluding** proprietary cloud hosting, team workspaces, and subscription lock-in.

### Category 1: All-in-One Screenshot Suites (7)
| Tool | Platforms | Model | Standout Features Adopted | Excluded |
| :--- | :--- | :--- | :--- | :--- |
| **CleanShot X** | macOS | Paid + optional Cloud | Quick-Access floating shelf, desktop icon auto-hide, scrolling capture, step numbers, OCR, capture history | CleanShot Cloud hosting & subscription |
| **Snagit** | macOS, Windows | Paid (annual sub) | 2D panoramic scrolling capture, vector-editable layered annotations, auto-incrementing Step Tool, Grab Text / in-place text edit, template layouts | Screencast hosting, annual license |
| **FastStone Capture** | Windows | Paid (lifetime) | Compact toolbar, pixel ruler, image joining/stitching, borders/watermarks, lightweight video recorder | Legacy UI |
| **Monosnap** | macOS, Windows | Freemium | Fast region + video capture, clean hotkeys, S3/WebDAV/FTP uploader concepts | Monosnap Cloud |
| **Dropshare** | macOS, iOS | Paid | BYO S3/R2/WebDAV/custom-URL instant link sharing model | Paid app wrapper |
| **Zight** | macOS, Windows, Web | Freemium / Sub | Fast GIF + quick video workflows, visual bug-report clarity | Proprietary hosting & team billing |
| **Droplr** | macOS, Windows, Web | Paid (sub) | One-click upload-to-link ergonomics | Proprietary cloud & seats |

### Category 2: Power-User & Open-Source Screenshot (9)
| Tool | Platforms | Model | Standout Features Adopted | Excluded |
| :--- | :--- | :--- | :--- | :--- |
| **ShareX** | Windows | Free / OSS | Composable post-capture task pipelines, broad destination plugin architecture, pixel ruler, scrolling capture, automation hooks | Dense technical UI, 80+ legacy upload hosts |
| **Shottr** | macOS | Free / Tipware | Ultra-light native speed, pixel-ruler edge snapping, 8× magnifier, object erase, offline OCR, scrolling capture, scrolling stitch | Mac-only limitation |
| **Flameshot** | Linux, Windows, macOS | Free / OSS | Inline region annotation directly over dimmed canvas, blur/pixelate, CLI scripting | Limited video/editing |
| **Snipaste** | Windows, macOS, Linux | Free / Pro | Master-class **Pin-to-Screen** floating windows, opacity/scale scroll, click-through ghost mode, precise UI element snapping | Closed-source pro gates |
| **PixPin** | Windows, macOS | Free / Pro | Offline OCR directly inside pinned windows, QR/barcode decoding, long scrolling capture, GIF capture | Pro subscription gates |
| **Greenshot** | Windows, macOS | Free / OSS | Instant quick-destination picker after capture, lightweight obfuscation | Limited modern polish |
| **Ksnip** | Linux, Windows, macOS | Free / OSS | Cross-platform annotation tools, numbered stickers, drop shadows | Heavy Qt widget chrome |
| **Spectacle** | Linux (KDE) | Free / OSS | Native desktop-environment integration, delay timer, active window capture | Linux-only |
| **Grim / Slurp / Swappy** | Linux (Wayland) | Free / OSS | Compositor-clean Wayland region selection & pipeable CLI workflow | CLI-only ergonomics |

### Category 3: Aesthetic Beautifiers (5)
| Tool | Platforms | Model | Standout Features Adopted | Excluded |
| :--- | :--- | :--- | :--- | :--- |
| **Xnapper** | macOS | Paid | Auto-balanced padding, gradient/mesh backdrops, rounded corners, realistic shadows, auto-redact sensitive text, social aspect ratios | Paid license |
| **Shots.so** | Web | Freemium | Curated framing presets, device/window chrome styles, clean export ratios | Browser-only upload flow |
| **Pika** | Web | Freemium | Fast background styling & watermark controls | Web SaaS tier |
| **Ray.so** | Web | Free | Crisp high-contrast aesthetic frames & typography polish | Code-only focus |
| **Savvyshot** | macOS, Windows | Paid | Fast native beautification presets | Paid lock-in |

### Category 4: Cinematic Video Recorders (6)
| Tool | Platforms | Model | Standout Features Adopted | Excluded |
| :--- | :--- | :--- | :--- | :--- |
| **Screen Studio** | macOS | Paid (sub) | Cursor telemetry → **auto-zoom on clicks**, cursor smoothing, motion blur, dynamic wallpaper padding, webcam cutout, on-device captions | Mac-only, subscription |
| **Cap** (`cap.so`) | macOS, Windows, Linux | Free / Paid | Cross-platform native recording, auto-zoom polish direction, modern open-source core | Hosted Cap Cloud tier |
| **FocuSee** | macOS, Windows | Paid | AI-style auto-zoom, spotlights, silence removal, tutorial preset layouts | Paid license / cloud |
| **Tella** | macOS, Windows, Web | Paid (sub) | Creative webcam layouts (split-screen, floating bubble, framing swaps), multi-take clips | Subscription cloud |
| **Loom** | macOS, Windows, Web | Freemium | Effortless camera bubble + instant workflow ergonomics | Proprietary hosting, length caps, seats |
| **Screenity** | Chrome / Web | Free / OSS | On-screen drawing during recording, click highlights, tab/mic audio, quick trim | Browser-extension boundary |

### Category 5: Pro / Lightweight Recorders & Presenter Tools (8)
| Tool | Platforms | Model | Standout Features Adopted | Excluded |
| :--- | :--- | :--- | :--- | :--- |
| **OBS Studio** | macOS, Windows, Linux | Free / OSS | **Rolling Replay Buffer**, separate mic + system audio tracks, hardware encoder control, zero watermarks/time limits | Live-streaming scene complexity |
| **Camtasia** | macOS, Windows | Paid (sub) | Multi-track trim/split/speed timeline, cursor effects, callouts | SCORM/LMS quizzes, heavy NLE bloat |
| **ScreenFlow** | macOS | Paid | Crisp Retina recording, audio track leveling, freeze frames, clean keyframe animations | Mac-only paid upgrades |
| **Kap** | macOS | Free / OSS | Minimalist region-to-GIF/MP4 workflow, clean plugin hooks | Electron overhead |
| **Peek** | Linux, macOS | Free / OSS | Ultra-simple region GIF/WebM recorder overlay | No audio/editing |
| **Kooha** | Linux (Wayland) | Free / OSS | Native GTK/Wayland PipeWire screen + audio capture UI | Minimal editing |
| **Presentify** | macOS | Paid | Live on-screen presenter annotation, laser pointer, cursor spotlight | Standalone paid utility |
| **KeyCastr** | macOS | Free / OSS | Live on-screen Keystroke HUD overlay during recordings | Standalone utility |

*(Note: `Grim / Slurp / Swappy` are grouped as one Wayland stack row above; counted individually, 37 utilities were audited.)*

---

## 2. Combined FerroCapture Feature Catalog

### A. Still Capture Engine
- Area / region selection with 8× pixel magnifier loupe and live `x, y, w × h` coordinate HUD.
- Smart Window & UI Element auto-detection (with optional window shadow & alpha preservation).
- Fullscreen, Active Display, and All Displays capture.
- Freehand, polygon, and fixed-aspect-ratio selection (`16:9`, `4:3`, `1:1`, `9:16`).
- Repeat Last Region shortcut.
- Vertical, horizontal, and 2D panoramic scrolling capture (auto-scroll + manual stitch).
- Self-timer countdown (`3s`, `5s`, `10s`, custom).
- Clean staging: optional auto-hide desktop icons and temporary solid/clean wallpaper.
- Precision developer tools: edge-snapping pixel distance ruler, screen crosshair, eyedropper color picker (`HEX`, `RGB`, `HSL`, `OKLCH`) with instant copy.

### B. Video, GIF & Replay Engine
- Hardware-accelerated capture (VideoToolbox / Media Foundation / VAAPI) up to 4K 60fps.
- Independent **System Audio** (per-app or global) and **Microphone** tracks with live mute, noise suppression, and auto-ducking.
- Webcam layer: floating circle, rounded rectangle, split-screen, optional background blur/cutout.
- Live presenter drawing / laser pointer, click ripples, and optional Keystroke HUD.
- **Rolling Replay Buffer** (OBS-style): continuous low-memory ring buffer (last `30s` / `60s` / `5m`) saved retroactively on hotkey.
- Animated exports: GIF, Animated WebP, APNG with smart palette quantization, FPS control, and target file-size presets (GitHub 10 MB, Discord, Slack).
- Multi-take recording (pause/resume and seamless clip stitching).

### C. Post-Capture Productivity, Hotkeys & System Tray
- **Universal Global Hotkey Engine:** Every action—still capture modes, video/GIF/replay/presenter controls, OCR/QR/pin/ruler tools, app/vault windows, and custom pipelines—supports customizable global shortcuts with live conflict detection, inline `"Press keys…"` capture, and switchable keymap presets (`Ferro Default`, `macOS Native`, `CleanShot`, `ShareX`).
- **Full-Feature System Tray / Menu-Bar Menu:** Always-available tray icon that opens **FerroCapture** (`⌘⌥F`) and provides categorized one-click access to every capture mode, video/replay/presenter control, utility tool, destination switcher, recent captures, pipelines, Hotkeys & Settings, and Quit—with right-aligned shortcut hints on every item.
- **Quick-Access Floating Shelf:** Brief, non-occluding card after capture—drag directly into apps, copy, pin, annotate, beautify, OCR, or upload to any enabled storage provider.
- **Pin to Screen:** Always-on-top floating windows from captures or clipboard; scroll to resize/change opacity, click-through ghost mode, pin groups, live OCR text selection directly off pins.
- **Offline Local OCR & QR/Barcode Decoder:** 100% on-device (`Vision` on macOS, `Windows.Media.Ocr` on Windows, Tesseract/ONNX on Linux) with direct region-to-text mode.
- **Smart PII / Secret Redaction:** One-click local detector to blur, pixelate, or blackout emails, API keys, bearer tokens, IP addresses, and credit card numbers.
- **Composable Post-Capture Pipelines:** Visual ShareX-style rule chains (e.g., *Capture Region → Auto-Redact Secrets → Apply Frame → Save Local → Upload to OneDrive → Copy Share Link*).
- **CLI, AI-Native Help & Stdio MCP Server:** Full 1:1 scriptable control over every UI feature via `ferro-capture` CLI and stdio MCP (`ferro-capture mcp`) with universal plugin packaging (`plugin/`), plus `help --json`, `help --llms`, and actionable JSON error envelopes (see [AI_AND_MCP.md](AI_AND_MCP.md)).

### D. Non-Destructive Still Editor & Beautifier
- **Vector Annotation Layers** (re-editable after placement): straight/curved arrows, lines, rectangles/ellipses, highlighter, freehand pen, text callouts, **auto-incrementing Step Numbers (`1, 2, 3…`)**, loupe/magnifier callout, crop/resize/canvas-extend.
- **Privacy & Cleanup:** Gaussian blur, pixelate, solid redact, spotlight focus, magic object erase.
- **Beautifier Studio:** Auto-balanced padding, mesh/gradient/solid/custom wallpapers, rounded corners, layered drop shadows, aspect ratio presets (`Auto`, `16:9`, `4:3`, `1:1`, `9:16`), optional window chrome, optional watermark.
- **Image Stitcher & Export:** Combine multiple captures vertically or horizontally; export to `PNG`, `JPEG`, `WebP`, `AVIF`, `PDF`, or clipboard.

### E. Video Studio & Auto-Polish
- **Cinematic Auto-Polish:** Cursor and click telemetry stored alongside raw video so **auto-zoom on clicks**, **cursor path smoothing**, **motion blur**, **cursor sizing**, and **framed wallpaper padding** toggle non-destructively after recording.
- **Lightweight Timeline:** Trim start/end, split and cut middle segments, speed ramps, freeze frames, manual zoom keyframes, silence removal, and per-track audio leveling.
- **Optional On-Device Captions:** Local speech-to-text subtitles exported as `.srt`/`.vtt` or burned in—zero external API required.
