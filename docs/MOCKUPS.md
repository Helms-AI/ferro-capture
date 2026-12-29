# FerroCapture — Interactive Mockups & Visual Audit (Phase 3)

## Interactive Prototype

Open [`mockups/index.html`](../mockups/index.html) directly in any modern browser to explore all **11 surfaces** and hot-swap all **6 official `@ferro/theme@1` palettes** live (`ferro`, `ferro-light`, `obsidian`, `paper`, `helms`, `high-contrast`).

- **Keyboard shortcuts:** `1`–`9` for Surfaces 01–09, `0` for Surface 10 (`Live Privacy & Quick Ask AI`), `-` for Surface 11 (`CLI & MCP`).
- **Query parameters:** `?screen=<slug>&theme=<theme-id>&embed=1` (`embed=1` hides the outer prototype switcher bar for clean `1440×900` framing).

## Captured Surfaces (`mockups/screenshots/`)

| # | Screenshot | Slug | Surface Description |
| :---: | :--- | :--- | :--- |
| 01 | `01-hud-and-overlays.png` | `hud-and-overlays` | Full categorized **System Tray Menu** (`Open FerroCapture` + every capture, video, tool including `Ask AI About Region ⇧⌘A`, destination, recent, and pipeline action with right-aligned hotkeys), **Quick-Access Shelf**, and **Pin-to-Screen** OCR window (`ferro-capture-core` naming) |
| 02 | `02-region-capture.png` | `region-capture` | Fullscreen dimmed region capture overlay with `1px` `#dc2626` smart-snap marquee (`920 × 540`), live `IBM Plex Mono` coordinate HUD, **8× Pixel Magnifier Loupe**, and non-occluding bottom capture action dock |
| 03 | `03-capture-hub.png` | `capture-hub` | **FerroDisk-style frameless shell**: Concept D2 icon + `FERROCAPTURE` `Syne` wordmark, 4 centered pillars, top-bar **`◆ AI`** button, 9-mode capture grid, and docked hardware readiness bar |
| 04 | `04-image-studio.png` | `image-studio` | **Studio → Image**: vertical tool rail, inline AI actions (`Demo Sanitize`, `AI Annotate`, `Auto-Redact Secrets`), beautified canvas with Step Numbers `1`–`3` + pixelated PII redaction block, and right Beautifier & Export inspector |
| 05 | `05-video-studio.png` | `video-studio` | **Studio → Video**: inline AI actions (`Reframe 9:16`, `Build SOP`), 4K 60fps preview with smooth cursor path, click ripple, `1.6×` Auto-Zoom target frame, webcam bubble, docked 4-track timeline, and Auto-Polish inspector |
| 06 | `06-vault-and-pipelines.png` | `vault-and-pipelines` | **Local Vault** searchable media grid (`1,248 items`), mini UI preview thumbnails, honest queue status (`1 upload queued · 0 failed`), and ShareX-style **Active Pipeline** strip |
| 07 | `07-storage-settings.png` | `storage-settings` | **Settings → Storage Providers (`@ferro/storage@1`)**: all 9 default-enabled providers (including Google Photos `appendonly` note), optional `Custom OAuth Client ID Override`, and truthful `macOS Keychain · Protected` token storage row |
| 08 | `08-hotkeys-settings.png` | `hotkeys-settings` | **Settings → General & Hotkeys (`@ferro/hotkeys@1`)**: tray/startup switches, preset picker, `0 shortcut conflicts` status, and 2×2 matrix covering all **23 global bindings** (including `Ask AI About Region ⇧⌘A`) |
| 09 | `09-ai-studio.png` | `ai-studio` | **◆ AI Studio (`FerroCaptureAcp`)**: 4-transport provider selector (`Ollama · qwen2.5vl`), `Read-Only` / `Propose` guard, `Privacy Shield: 100% Offline`, collapsible reasoning/tool trace, and interactive `FERRO_PROPOSAL` cards (**Demo Data Sanitizer** & **5-Step SOP Guide**) |
| 10 | `10-live-capture-ai.png` | `live-capture-ai` | **Live Privacy Masking & Quick `Ask AI` (`⇧⌘A`)**: compact floating recording bar (`00:18 · Live Privacy: 2 masked`), dynamic blur masks over `.env` secrets & incoming OS notification toast, and bottom-left floating Quick Ask AI overlay |
| 11 | `11-mcp-cli-settings.png` | `mcp-cli-settings` | **Settings → Advanced & CLI/MCP**: universal plugin install (`ferro-capture@helms-ai` for Antigravity, Claude Code, Codex, Cursor), **AI-Native CLI Help** preview (`help --json` / `help --llms`), process-level safety gates, and recent CLI/MCP audit log |
| 12 | `12-capture-hub-ferro-light.png` | `capture-hub` (`ferro-light`) | Live `@ferro/theme@1` light-mode parity check confirming clean contrast, surfaces, and borders under **Ferro Light** |

## Distinct Binary Naming & Anti-AI-Slop Audit

- **Three distinct binary names verified across all docs and mockups:** `ferro` (external read-only compiler toolchain), `ferro-capture-core` (compiled MVU core), and `ferro-capture` (native app + CLI/MCP universal plugin launcher).
- **Anti-AI-Slop checks passed across all 12 rendered `1440×900` frames:** strict badge cap (`≤ 1` status + `≤ 1` tag per row/card), single primary CTA per surface, persistent labels, concise `< 40` char placeholders, zero overlaps/clipping, preserved technical casing, honest lock/policy statuses, and live dark/light theme parity.
