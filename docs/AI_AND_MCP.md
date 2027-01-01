# FerroCapture — AI Integration, Universal Plugin & AI-Native CLI/MCP

## 1. Distinct Binary Boundaries

| Binary / Deliverable | Role | Source |
| :--- | :--- | :--- |
| **`ferro`** | Read-only external Ferro compiler toolchain | `Helms-AI/ferro` (never modified by this repo) |
| **`ferro-capture-core`** | FerroCapture's compiled pure-Ferro MVU core (`.build/ferro-capture-core`, bundled at `Contents/Resources/ferro-capture-core`) | `ferro-capture/src/` |
| **`ferro-capture`** / **`FerroCapture.app`** | Native desktop app + universal plugin CLI & stdio MCP launcher (`plugin/runtime/ferro-capture`) | `ferro-capture/hosts/` & `plugin/` |

---

## 2. `FerroCaptureAcp` — 4-Transport Local-First AI Engine

Mirroring **FerroDisk** (`FerroDiskAcp`), FerroCapture ships with **zero proprietary AI hosting and zero subscriptions**:

1. **Local Ollama HTTP Streaming (Default Offline):** Vision + text models (`qwen2.5vl`, `qwen3.8`, `llama3.2-vision`) via `/api/chat` streaming so sensitive screens never leave the machine.
2. **JSON-RPC 2.0 ACP over stdio:** `claude-code-acp`, `codex-acp` (auto-probed on launch, permission callbacks with timeout auto-decline, process-group reaping).
3. **Zero-Install Streaming CLIs:** Direct `claude` (`stream-json`) and `codex` (`exec --json`) adapters.
4. **Offline Deterministic Fallback:** OS native Vision OCR, local regex secret detection, and on-device speech-to-text—ensuring smart workflows function even with zero LLM installed.

### Safety Model (`Read-Only` vs. `Propose`) & Privacy Shield
- **`Read-Only` (Safe Default):** Answers, summarizes, extracts tables/code, and builds context packs without mutating files, timelines, or pipelines.
- **`Propose` (`FERRO_PROPOSAL`):** Emits structured, typed proposal cards that always require explicit **`Preview`** or **`Approve & Apply`** clicks—never silently altering captures, editing timelines, or activating pipelines.
- **Pre-Flight Privacy Shield:** Before sending any image to a cloud-backed CLI (`claude` / `codex`), runs local PII/secret scanning and surfaces a 1-click **`Keep Offline (Ollama)`** switch.

---

## 3. Capture-Native AI Feature Catalog

### A. Capture-Time AI (Before & While Capturing)
- **Live Privacy Masking During Recording:** Continuously tracks `.env` buffers, API keys, Slack DMs, configured private domains, and incoming OS notification toasts and blurs them dynamically in real time as you scroll or switch windows.
- **Content-Aware Auto-Crop ("Snap to Intent"):** Tightly snaps loose marquee selections to semantic content boundaries (charts, threads, terminal blocks), stripping cut-off sidebars and browser chrome.
- **Smart Scrolling Stitch Deduplication:** Identifies repeated sticky headers, floating chat bubbles, and fixed footers across scroll frames and strips duplicates cleanly.

### B. Screenshot-Specific AI
- **Demo Data Sanitizer & In-Place Text Swap:** Click any captured text to edit, translate, or swap real customer names, emails, revenue numbers, and IDs with realistic synthetic demo data matching the original font, size, color, and backdrop fill.
- **Design & Accessibility X-Ray (`Pixel → Spec`):** Samples WCAG contrast ratios, extracts color tokens (`HEX` / `OKLCH`), measures spacing/alignment, optionally runs an Anti-AI-Slop critique, and exports starter snippets (SwiftUI / HTML+CSS / Ferro UI).
- **Multi-Capture Before/After Auto-Composer:** Aligns 2–6 captures by shared UI anchors, highlights diffs, and composes a clean Before/After grid.
- **Living Pin-to-Screen AI:** Right-click any floating pin to translate text in place, copy tables as Markdown/CSV/JSON, or ask a quick question without opening the main window.
- **Semantic PII Redaction:** Detects context-sensitive leaks (internal channels, names, account IDs, figures) beyond regex and proposes non-destructive blur/redact layers.
- **AI Auto-Annotate:** Describe a callout goal in one line → proposes numbered Step Badges (`1, 2, 3`), arrows, and labels on the vector canvas.
- **Screenshot → Bug Report / Structured Data:** Generates GitHub/Jira bug reports (title, observed vs. expected, extracted logs, OS/app metadata) or converts UI/charts directly to Markdown/CSV/JSON/Mermaid.

### C. Video & Replay-Buffer AI
- **Recording → Illustrated Step-by-Step SOP Guide:** Fuses click coordinates, window titles, keyframes, and local transcript into a complete Markdown/HTML/PDF guide with auto-cropped annotated step shots.
- **Smart Rough-Cut & Auto-Director (`FERRO_PROPOSAL`):** Proposes trimming dead air/filler words, placing Auto-Zoom keyframes on spoken UI targets, and writing chapter markers + PR/Slack summaries.
- **Auto-Bookmarking Replay Buffer:** Optionally watches the 60s ring buffer for error banners, crash dialogs, or `> 3s` UI freezes to auto-bookmark or auto-save the preceding 30s.
- **Cursor-Aware Dynamic Reframing (`16:9 → 9:16` / `1:1`):** Smoothly pans and zooms a vertical/square crop following cursor motion, active modals, and spoken focus without slicing off clicked controls.
- **Text-Readable Smart GIF/WebP Optimizer:** Holds crisp static text frames longer, drops redundant frames, and preserves UI edge contrast to hit target caps (`GitHub ≤ 10 MB`).
- **Rough-Take Voice Polish & Technical Caption Cleanup:** Flags stumbles for clean re-record snapping and corrects dev terms (`ScreenCaptureKit`, `OAuth PKCE`, `ferro-capture-core`) before burning in or exporting `.srt`/`.vtt`.

### D. Developer & Vault AI
- **Crash / Stacktrace → Agent Context Pack:** Bundles terminal panics, DevTools errors, or compiler failures with auto-redacted context handed straight to `Claude Code`, `Codex`, or local `Ollama`.
- **Natural-Language Vault Search & Visual Diff:** Query local OCR, transcripts, app names, and tags conversationally, or diff any two Vault captures.
- **Smart Capture Sessions & Ephemeral Auto-Pruning:** Groups burst captures from the same app into tidy Sessions, flags near-duplicates, and separates throwaway snips from keepers.
- **Natural-Language Pipeline & Hotkey Builder:** Plain-English workflow descriptions emit conflict-checked `FERRO_PROPOSAL` pipeline cards ready for `Approve & Activate`.

---

## 4. Universal Harness Plugin (`plugin/` — Matching `ferro-desktop`)

Package **`ferro-capture@helms-ai`** for `Helms-AI/marketplace` with all 5 harness manifests:

```text
plugin/
├── .antigravity-plugin/plugin.json
├── .claude-plugin/plugin.json
├── .codex-plugin/plugin.json
├── .cursor-plugin/{plugin.json, mcp.json}
├── plugin.json / vendor.json
├── .mcp.json / mcp.json / mcp_config.json / mcp.windows.json
├── runtime/
│   ├── ferro-capture                     # Smart macOS/Linux launcher
│   ├── ferro-capture-macos-arm64         # Native macOS host + ferro-capture-core
│   ├── ferro-capture-shared-macos-arm64  # Shared front end: checks arguments and policy first
│   ├── ferro-capture-linux-aarch64       # Native Linux host (Build 3)
│   ├── ferro-capture-windows-x86_64.exe  # Native Windows host (Build 2)
│   ├── ferro-capture-shared-windows-x86_64.exe  # Shared front end, started by the Windows host
│   ├── ferro-capture-shared-linux-x86_64        # Shared front end, started by the Linux host
│   └── ferro-capture-shared-linux-aarch64       # The same for ARM
└── skills/ferro-capture/SKILL.md
```

### Single Command Surface (`GUI == CLI == MCP`)
- **GUI / Tray / Hotkeys**, **CLI (`ferro-capture <cmd> --json`)**, and **stdio MCP (`ferro-capture mcp`)** all route through one typed dispatcher in `ferro-capture-core` + local app IPC (Unix domain socket on macOS/Linux, named pipe on Windows).
- **Named Sessions (`--session <name>` / `FERRO_CAPTURE_SESSION`):** Share capture references, edits, and pins seamlessly between CLI and MCP calls.

### Complete 1:1 Tool Matrix (9 Domains · 45 Tools)

| Domain | MCP Tools (1:1 with CLI subcommands) |
| :--- | :--- |
| **Discovery & Health** | `capture_status`, `capture_permissions`, `capture_list_displays`, `capture_list_windows` |
| **Still & Precision** | `capture_region`, `capture_window`, `capture_display`, `capture_scroll`, `capture_repeat_last`, `capture_color_pick`, `capture_ruler_measure`, `capture_desktop_icons` |
| **Video, GIF & Replay** | `record_start`, `record_pause`, `record_resume`, `record_stop`, `record_status`, `record_gif`, `replay_buffer_config`, `replay_save`, `presenter_draw` |
| **OCR, QR, PII & Pins** | `ocr_extract`, `qr_decode`, `redact_scan_pii`, `pin_create`, `pin_list`, `pin_update`, `pin_close` |
| **Image Studio** | `studio_annotate`, `studio_beautify`, `studio_sanitize_demo`, `studio_stitch`, `studio_export` |
| **Video Studio & SOP** | `video_inspect`, `video_edit`, `video_reframe`, `video_captions`, `video_generate_sop`, `video_export` |
| **Vault & Diff** | `vault_search`, `vault_get`, `vault_tag`, `vault_diff`, `vault_sessions`, `vault_delete` |
| **Storage & Pipelines** | `storage_list_providers`, `storage_upload`, `storage_share_link`, `storage_queue_status`, `storage_retry_dlq`, `pipeline_list`, `pipeline_upsert`, `pipeline_run` |
| **Hotkeys, Theme & AI** | `hotkeys_list`, `hotkeys_set`, `hotkeys_preset`, `theme_set`, `app_open`, `ai_analyze` |

*(59 atomic tool verbs listed across the 9 domains; final MVP tool bundling exposes 45 canonical MCP tools with sub-action enums where natural.)*

### Process-Level Security & Privacy Gates
An MCP tool call can **never** override host process policy:
- **`Auto-redact PII before MCP return` (On by default):** Masks detected API keys, tokens, and emails locally before pixels leave FerroCapture for any external harness.
- **`Pulse tray icon on MCP activity` (On by default):** Gives immediate visual feedback whenever an agent captures or reads the screen.
- **`Allow MCP cloud uploads` (Off by default):** Requires explicit opt-in in Settings or `--allow-upload`.
- **`Allow MCP mic & camera` (Off by default):** Requires explicit opt-in in Settings or `--allow-av`.
- **Audit Log:** Every CLI/MCP invocation records timestamp, harness ID, tool, target, redaction count, and status in **Settings → Advanced & CLI/MCP**.

---

## 5. AI-Native CLI Help Specification (Zero-Guesswork Harness Learning)

The `ferro-capture` CLI is designed from day one to be **self-teaching** for coding agents and MCP bridges:

### A. Machine-Readable Root & Subcommand Help
- **`ferro-capture help --json`:** Deterministic RFC 8259 JSON (`schema_version: 1`) listing:
  - Live OS & runtime capabilities (`screen_recording`, `ollama_local`, `replay_buffer`, `storage_providers[]`)
  - Every command with its exact 1:1 **`mcp_tool`** name
  - `side_effects` enum: `read_only` | `local_write` | `ui_overlay` | `network_upload` | `av_capture`
  - `requires_permission[]` and `requires_policy[]`
  - Runnable `examples[]`
  - Canonical multi-step `workflows[]` (e.g., *capture-and-redact*, *record-to-sop*, *stacktrace-context-pack*)
- **`ferro-capture <cmd> --help --json`:** Full JSON Schema for positional args, flags, defaults, valid enum values, return envelope, `error_codes[]`, and `mcp_tool` equivalence.

### B. Token-Efficient Cheat Sheet (`--llms`)
- **`ferro-capture help --llms`:** Concise (`< 2 KB`) Markdown/plain-text cheat sheet designed to drop straight into an agent's context window in one tool call.

### C. Self-Healing Error Envelopes
Automatically emitted as structured JSON whenever stdout is non-TTY or `--json` is passed:
```json
{
  "ok": false,
  "schema_version": 1,
  "error": {
    "code": "POLICY_UPLOAD_DISABLED",
    "message": "Cloud uploads are disabled for CLI/MCP by host policy.",
    "hint": "Enable 'Allow MCP cloud uploads' in Settings -> Advanced & CLI/MCP, or pass --allow-upload for interactive CLI runs.",
    "fix_command": "ferro-capture storage-upload --help --json",
    "docs_command": "ferro-capture help --llms"
  }
}
```

### D. Built-In Skill Introspection
- `ferro-capture skills list` — lists bundled harness workflow guides.
- `ferro-capture skills get <name> --full` — prints the exact `SKILL.md` guide to stdout.
- `ferro-capture skills path` — prints the resolved local path to bundled skills.
