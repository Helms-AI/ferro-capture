# FerroCapture — Logo, Branding & Theme Guide

## 1. Visual Family Cohesion (Ferro Ecosystem)

**FerroCapture** belongs directly to the **FerroDisk** visual family:
- **Container:** Dark brushed gunmetal forged-steel rounded macOS squircle with a subtle machined metallic bezel catching cool-silver top studio lighting.
- **Centerpiece:** Heavy, sculptural, faceted beveled brushed-steel **`F`** monogram.
- **Signature Signal:** Precision recessed **`#dc2626`** crimson optical glow—echoing both the Ferro family accent and a classic cinema camera recording tally light.
- **Differentiation:** Unlike FerroDisk's diamond storage core, FerroCapture integrates an unmistakable **optics / capture** motif into the `F` so both icons sit naturally side by side in the Dock, Finder, and system tray.

Reference sibling icon: `/Users/ryan/GitHub/ryanhelms/MangoDisk/ferro-app/macos-swiftui/Sources/FerroDisk/Resources/ferro-icon-512.png`.

## 2. Locked App Icon Selection & Concepts

> **Approved Decision (Phase 2 Locked):**
> - **Primary App Icon:** **Concept D2 — Shutter + Viewfinder + Tally** → promoted to `branding/ferro-capture-icon-1024.png`, `branding/ferro-capture-icon-512.png`, and `branding/AppIcon.icns`.
> - **Tray Icons:** `branding/tray-idle.svg` (monochrome template) and `branding/tray-recording.svg` (with live `#dc2626` tally dot).

### Refined Shutter-in-Viewfinder Concepts (Selected)

| Concept | File | Motif | Best Strength |
| :--- | :--- | :--- | :--- |
| **D1 — Shutter + Viewfinder** | `branding/concepts/icon-concept-d1-shutter-viewfinder.png` | Interlocking angled shutter-blade `F` with a razor-sharp diagonal `#dc2626` optical seam wrapped cleanly in four machined viewfinder corner brackets | Ultra-clean, symmetrical, maximum readability at small Dock sizes (`32px–64px`) |
| **D2 — Shutter + Viewfinder + Tally** | `branding/concepts/icon-concept-d2-shutter-viewfinder-tally.png` | Same shutter-blade `F` and viewfinder corner brackets plus a precision glowing `#dc2626` recording tally jewel tucked inside the upper-right bracket | Instantly communicates both **screen capture** and **live video recording**, mirroring `tray-recording.svg` |

### Earlier Exploratory Concepts (Reference)

| Concept | File | Motif | Best Strength |
| :--- | :--- | :--- | :--- |
| **A — Aperture Core** | `branding/concepts/icon-concept-a-aperture.png` | Hexagonal mechanical camera iris forged inside the `F` with a `#dc2626` optical ring | Strongest single focal point; unmistakably reads as photography + video optics |
| **B — Viewfinder Reticle** | `branding/concepts/icon-concept-b-viewfinder.png` | Faceted `F` framed by four machined viewfinder corner brackets + `#dc2626` upper-right tally jewel | Most directly matches "screen region capture" and pairs cleanly with the monochrome tray glyph |
| **C — Shutter Blade** | `branding/concepts/icon-concept-c-shutter.png` | Interlocking angled shutter plates forming the `F` with a diagonal `#dc2626` light seam | Boldest, most distinctive silhouette and tightest kinship with FerroDisk's angular geometry |

## 3. Menu-Bar / System-Tray Glyph States

Crisp 24×24 geometric template glyphs designed for `16px–22px` optical clarity across macOS menu bar, Windows notification area, and Linux StatusNotifierItem:

| State | Asset | Visual Treatment |
| :--- | :--- | :--- |
| **Idle** | [`branding/tray-idle.svg`](../branding/tray-idle.svg) | Monochrome `currentColor` template (`1.75px` stroke): minimalist `F` inside four rounded viewfinder corner ticks |
| **Recording** | [`branding/tray-recording.svg`](../branding/tray-recording.svg) | Top-right corner bracket yields to a solid `#dc2626` live tally dot (plus optional `MM:SS` monospace counter beside the glyph) |
| **Countdown** | *(Derived from Idle)* | Displays numeric `3` / `2` / `1` inside the viewfinder brackets before recording begins |
| **Uploading** | *(Derived from Idle)* | Subtle upward pulse / progress arc beside the tray glyph while an `@ferro/storage@1` upload runs |

## 4. Wordmark Lockups

- Dark surfaces: [`branding/wordmark-dark.svg`](../branding/wordmark-dark.svg) (`#f1f5f9` + `#dc2626`, `#7c879b` subtitle)
- Light surfaces: [`branding/wordmark-light.svg`](../branding/wordmark-light.svg) (`#0f172a` + `#b91c1c`, `#64748b` subtitle)

## 5. Typography

Matching FerroDisk and `@ferro/theme@1`:

| Role | Font Family | Usage |
| :--- | :--- | :--- |
| **Display / Brand** | `Syne` Bold (bundled OFL) | Wordmark, empty states, welcome/onboarding headings |
| **UI Sans** | Native OS (`SF Pro` / `Segoe UI Variable` / system sans) | Navigation, menus, buttons, inspector forms, settings |
| **Technical Mono** | `IBM Plex Mono` Regular (bundled OFL) | Region coordinates (`x, y, w × h`), color values, timers, shortcuts, file paths, contract IDs, CLI flags |

## 6. Live `@ferro/theme@1` Palettes

All 6 official theme providers mirror `/Users/ryan/GitHub/helms-ai/ferro-ui/src/ui/themes.ferro` verbatim:

| Theme ID | Mode | `radius_sm` | Canvas | Surface | Elevated | Border Subtle | Border Strong | Text Primary | Text Secondary | Text Muted | Accent | Accent FG | Success | Warning | Danger |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `ferro` | Dark | `4` | `#0b0d12` | `#131720` | `#1c212e` | `#272e3f` | `#3e4860` | `#f1f5f9` | `#a1adbf` | `#7c879b` | `#dc2626` | `#ffffff` | `#34d399` | `#fbbf24` | `#f87171` |
| `ferro-light` | Light | `4` | `#f8fafc` | `#ffffff` | `#f1f5f9` | `#e2e8f0` | `#94a3b8` | `#0f172a` | `#475569` | `#64748b` | `#b91c1c` | `#ffffff` | `#15803d` | `#b45309` | `#b91c1c` |
| `obsidian` | Dark | `4` | `#0b0f17` | `#121826` | `#1b2436` | `#243047` | `#3b4c6e` | `#e6edf3` | `#9fb0c8` | `#7c8ea8` | `#38bdf8` | `#08121f` | `#34d399` | `#fbbf24` | `#f87171` |
| `paper` | Light | `4` | `#f8fafc` | `#ffffff` | `#f1f5f9` | `#e2e8f0` | `#94a3b8` | `#0f172a` | `#475569` | `#64748b` | `#1d4ed8` | `#ffffff` | `#15803d` | `#b45309` | `#b91c1c` |
| `helms` | Dark | `4` | `#090d16` | `#111827` | `#1c2538` | `#263248` | `#3f5273` | `#f1f5f9` | `#a5b4cf` | `#7b8ba6` | `#60a5fa` | `#07101f` | `#22c55e` | `#f59e0b` | `#ef4444` |
| `high-contrast` | Dark | `2` | `#000000` | `#0a0a0a` | `#161616` | `#767676` | `#ffffff` | `#ffffff` | `#e5e5e5` | `#cccccc` | `#ffd400` | `#000000` | `#4ade80` | `#fde047` | `#ff6b6b` |

## 7. Final Export Asset Checklist (After Concept Selection)

Once Ryan approves one icon concept:
- **Master PNG:** `1024×1024` sRGB PNG (`branding/ferro-capture-icon-1024.png`) + `512×512` copy for SwiftPM resources.
- **macOS:** `AppIcon.icns` (`16`, `32`, `64`, `128`, `256`, `512`, `1024` @1x/@2x) + template menu-bar PDF/SVG (`tray-idle`, `tray-recording`).
- **Windows:** `ferro-capture.ico` (`16`, `24`, `32`, `48`, `64`, `256`) + tray `.ico` variants.
- **Linux:** `hicolor` PNG set (`16`–`512`) + scalable SVG + StatusNotifierItem SVG icons.
- **Docs/Social:** Dark & light horizontal wordmarks (`branding/wordmark-dark.svg`, `branding/wordmark-light.svg`).
