# Technical Architecture

FerroCapture follows the same zero-GC, zero-vtable, zero-Electron architecture proven in **FerroDisk** (`MangoDisk/ferro-app`), **Ferro UI**, and **Ferro Plugger**.

## 1. Core Binary & Host Topology

```text
┌────────────────────────────────────────────────────────────────────────┐
│                       Native OS Host Shell                             │
│  macOS: SwiftUI 6 (Phase 1)  |  Windows: WinUI 3  |  Linux: GTK4       │
│  - Screen capture / audio / hardware encoding / webcam / OCR / hotkey  │
│  - Native Keychain / Credential Manager / libsecret                    │
│  - Renders unthemed controls hydrated from @ferro/theme@1 tokens       │
└───────────────────────────────┬────────────────────────────────────────┘
                                │ stdio_ndjson (typed JSON lines)
┌───────────────────────────────▼────────────────────────────────────────┐
│           Pure-Ferro MVU Core Binary: `ferro-capture-core`             │
│         Compiled via: ferro build --plugger plugger.lock ...           │
│                     -o .build/ferro-capture-core                       │
│  Bundled inside: FerroCapture.app/Contents/Resources/ferro-capture-core│
│  (Read-only external compiler: `ferro` from Helms-AI/ferro)            │
│                                                                        │
│  - MVU state machine (mvu.ferro) & view projection (nodes.ferro)       │
│  - @ferro/theme@1 (6 live themes) + UiAuditVisitor static checks       │
│  - Post-capture EIP 9-stage Pipes-and-Filters pipeline                 │
│  - Non-destructive vector annotation document model                    │
│  - Video timeline & cursor/click auto-zoom keyframe engine             │
│  - Local vault metadata model & filename template engine               │
│  - @ferro/storage@1 provider registry, DLQ, and idempotent routing     │
│  - @ferro/hotkeys@1 registry, conflict detector, and keymap presets    │
│  - Full categorized system tray menu model (`tray_menu.ferro`)         │
│  - Headless CLI & stdio MCP server adapter                             │
└────────────────────────────────────────────────────────────────────────┘
```

### Binary Naming Rule (Three Distinct Names)
| Binary | Role | Edited in This Repo? |
| :--- | :--- | :---: |
| **`ferro`** | External Ferro language compiler toolchain (`Helms-AI/ferro`) | **No** (read-only toolchain) |
| **`ferro-capture-core`** | Compiled pure-Ferro MVU core (`.build/ferro-capture-core`, bundled at `Contents/Resources/ferro-capture-core`) | **Yes** (from `src/`) |
| **`ferro-capture`** / **`FerroCapture.app`** | Native desktop app + universal plugin CLI & stdio MCP launcher (`plugin/runtime/ferro-capture`) | **Yes** |

- Build invocation pattern (mirroring FerroDisk):
  ```sh
  ferro build --plugger plugger.lock --target macos-arm64 src/main.ferro -o .build/ferro-capture-core
  ```

## 2. Shared Ferro Packages

- **`Helms-AI/ferro-ui`:**
  - `@ferro/theme@1` — 6 swappable official theme providers (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`) with WCAG 2.1 AA/AAA verification.
  - Atomic Design `UiNode` tree (Atoms → Molecules → Organisms → Templates → Pages).
  - `UiAuditVisitor` static anti-AI-slop enforcement (badge budgets, single primary CTA, persistent form labels, concise placeholders `<= 40` chars, preserved identifier casing).
- **`Helms-AI/ferro-plugger`:**
  - Fail-closed `plugger.lock` (`schema_version: 1`) compile-time DI microkernel.
  - Zero-vtable monomorphized provider binding (`@ferro/shell@1`, `@ferro/storage@1`, `@ferro/capture@1`, `@ferro/ocr@1`, `@ferro/hotkeys@1`).
  - `stdio_ndjson` canonical typed wire protocol shared identically across macOS SwiftUI, Windows WinUI 3, and Linux GTK4 hosts.
  - EIP 9-stage guarded pipeline + Wire Tap audit ring + DLQ + idempotent receiver for post-capture tasks and uploads.

## 3. Native OS Host Adapter Matrix

| Capability | macOS (`macos-swiftui`, Build 1) | Windows (`windows-winui3`, Build 2) | Linux (`linux-gtk4-wayland`, Build 3) |
| :--- | :--- | :--- | :--- |
| **UI Host** | SwiftUI 6 (zero WebView, zero `Canvas` abuse) | WinUI 3 / Windows App SDK | GTK4 (Wayland-native, X11 fallback) |
| **Screen & Window Capture** | `ScreenCaptureKit` | `Windows.Graphics.Capture` + DXGI/D3D11 | `xdg-desktop-portal` (`Screenshot`/`ScreenCast`) + PipeWire |
| **Audio Capture** | `ScreenCaptureKit` per-app/system + `AVAudioEngine` mic | WASAPI loopback + mic | PipeWire audio streams |
| **Hardware Video Encode** | `VideoToolbox` (H.264 / HEVC) | Media Foundation (NVENC / QSV / AMF) | GStreamer / VAAPI (H.264 / HEVC / AV1) |
| **Offline OCR & QR** | Apple `Vision` (`VNRecognizeTextRequest`, `VNDetectBarcodesRequest`) | `Windows.Media.Ocr` + ZXing/native | Tesseract / ONNX Runtime |
| **Input & Cursor Telemetry** | `CGEvent` tap (permission-gated) | Raw Input / Low-level hook | libinput / portal cursor metadata |
| **System Tray / HUD** | `NSStatusItem` full categorized menu + `NSPanel` floating shelf/pins | NotifyIcon full tray flyout menu + layered topmost windows | StatusNotifierItem full menu + Wayland layer shell |
| **Global Hotkeys (`@ferro/hotkeys@1`)** | Carbon `RegisterEventHotKey` + permission-gated `CGEventTap` | Win32 `RegisterHotKey` + low-level fallback | XDG `GlobalShortcuts` portal + X11 `XGrabKey` fallback |
| **Secret Storage** | macOS Keychain | Windows Credential Manager | Secret Service (`libsecret`) |
| **Native Cloud Integration** | iCloud Drive / Apple Photos (built-in) | OneDrive OS path option | XDG folder / Nextcloud WebDAV |

## 4. Planned Repository Layout

```text
ferro-capture/
├── README.md
├── .gitignore
├── plugger.lock.example        # Compile-time wiring to ferro-ui & ferro-plugger
├── docs/
│   ├── PLAN.md
│   ├── FEATURE_MATRIX.md
│   ├── STORAGE_PROVIDERS.md
│   ├── ARCHITECTURE.md
│   ├── BRANDING.md
│   └── MOCKUPS.md              # Added in Phase 3
├── branding/
│   ├── concepts/               # Phase 2 app icon concepts (A, B, C)
│   ├── tray-idle.svg
│   ├── tray-recording.svg
│   ├── wordmark-dark.svg
│   └── wordmark-light.svg
├── src/                        # Pure-Ferro MVU core -> compiles to .build/ferro-capture-core
│   └── main.ferro
├── plugin/                     # Universal harness plugin (Claude, Codex, Cursor, Antigravity)
├── hosts/
│   ├── macos-swiftui/          # Build 1: SwiftPM SwiftUI 6 app + tests
│   ├── windows-winui3/         # Day-1 scaffold (Build 2)
│   └── linux-gtk4-wayland/     # Day-1 scaffold (Build 3)
└── tests/                      # Pure-Ferro contract, pipeline, and TCK tests
```

## 5. Security & Privacy Boundaries

- All captures, OCR, QR decoding, PII/secret redaction, and transcription run **100% locally** by default.
- Remote network requests occur **only** when a user explicitly signs into a storage provider and triggers (or configures a pipeline for) an upload.
- OAuth tokens never appear in logs, receipts, CLI stdout, or MCP responses.
- Screen recording, microphone, camera, and input-monitoring OS permissions are requested lazily on first use with concise inline explanations.
