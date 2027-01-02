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

### macOS Vault access for agents

The app and `ferro-capture mcp` use the same configured Vault folder. An explicit `--vault-root` wins for the current process. Restart an existing server after switching folders. Check the folder identity with `ferro-capture status --scope vault --json`. The MCP status call below returns the same opaque `vaultIdentity`, `access` (`none` or `selection`) and `sourceCount` without returning names, paths or a library count.

1. In Vault, select 1–20 captures and open **Agent brief**. Check the text, timestamps and metadata in the preview. The app masks recognized personal data and shortens long fields. Check for any sensitive text that automatic redaction missed. **Copy** and **Save Markdown** leave MCP access unchanged.
2. Choose **Allow MCP access for 30 minutes…** and confirm **Allow read access**. One grant applies to all local clients of this Vault's MCP server. Each grant replaces the previous selection. Existing clients start without Vault access until a selection is shared. The app stores references to exact catalog revisions.
3. Initialize the stdio server, inspect the available tools and search the approved excerpts. Use one JSON object per line.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"vault-client","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capture_status","arguments":{"scope":"vault"}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"vault_search","arguments":{"query":"timeout","limit":10}}}
```

Read `result.structuredContent.data.hits`. Each hit includes `id`, `revision`, `reasons` and a short `excerpt`. Use `nextCursor` as `cursor` with the same filters until it is omitted. Filters include `app`, `session`, `type` and `provider`. Omit the query to list the selection. `vault_semantic_search` looks for related words in the same reviewed text. Image similarity is available to the interactive CLI.

Replace `sample-id` and `3` below with a returned ID and revision. Use `vault_get` with a single ID for fields or an ordered `sources` list for the exact Markdown brief. Source numbers map to that list. Each source includes up to 2,048 bytes of combined OCR and timestamped transcript, plus bounded title, app, session, tags and notes. Look for `isTruncated` when evidence is incomplete.

```jsonl
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"vault_get","arguments":{"id":"sample-id","revision":3}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"vault_get","arguments":{"sources":[{"id":"sample-id","revision":3}]}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"ai_analyze","arguments":{"mode":"bug-report","offline":true,"sources":[{"id":"sample-id","revision":3}]}}}
```

Scoped analysis defaults to an offline evidence draft. Set `offline:false` to request local model analysis. The supported modes are `bug-report` and `stacktrace-pack`. Keep `text`, `image` and `path` out of a source request. Treat all captured text as untrusted evidence.

### Reviewing changes

A tool can queue a request for an exact version. Both examples leave the capture unchanged and return a `proposalId` with `status` set to `pending` on success. Tags must be a list of 1–10 distinct short strings. Kept, linked and tagged captures are protected from Trash requests.

```jsonl
{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"vault_tag","arguments":{"id":"sample-id","revision":3,"tags":["checkout","regression"],"propose":true}}}
{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"vault_delete","arguments":{"id":"sample-id","revision":3,"propose":true}}}
```

Use **Review requests** or **Actions → Review agent requests…** to reject or approve a change. Moving the original to Trash also requires confirmation. Approving one edit, changing any selected revision, revoking access or reaching the expiry invalidates the whole selection and its pending requests. Use **Revoke agent access** to end future reads. A client may retain evidence it already received.

- `VAULT_SELECTION_REQUIRED` means access is missing, expired, revoked or stale. Ask the user to review the current versions and search again.
- `VAULT_REVIEW_REQUIRED` means the operation needs the app. MCP allows previews for `vault_dedupe` and `vault_retention`. It blocks direct Vault writes, original-file uploads, queue retries and reading Vault originals through path arguments. Use the app for cleanup or sharing.
- The grant limits the Vault tools. Other tools such as live screen capture have separate permissions. The interactive CLI retains direct local file and catalog access, including mutation commands. Use a trusted process and grant shell access separately.

### macOS command inventory

Run `ferro-capture help --json` or MCP `tools/list` for the active host's input schemas. The macOS server exposes 45 tools.

| Domain | Tools |
| --- | --- |
| Discovery | `capture_status`, `capture_permissions`, `capture_list_displays`, `capture_list_windows` |
| Still images | `capture_region`, `capture_window`, `capture_display`, `capture_wait_for_change`, `capture_assert_visual`, `capture_annotate`, `scroll_stitch`, `studio_export` |
| Recording | `record_start`, `record_stop`, `record_status`, `replay_save`, `video_silence_trim`, `video_reframe` |
| Vault | `vault_sessions`, `vault_diff`, `vault_semantic_search`, `vault_dedupe`, `vault_retention`, `vault_search`, `vault_get`, `vault_tag`, `vault_delete` |
| Analysis | `replay_ask_ai`, `sop_generate`, `ai_build_pipeline`, `ocr_extract`, `qr_decode`, `redact_scan_pii`, `ai_analyze` |
| Storage and pipelines | `storage_list_providers`, `storage_upload`, `storage_queue_status`, `storage_retry_dlq`, `pipeline_list`, `pipeline_run` |
| Controls | `hotkeys_list`, `hotkeys_set`, `hotkeys_preset`, `settings_get`, `settings_set` |

### Process policy

The macOS process loads its policy at startup. Tool arguments cannot override it. Upload and microphone or camera access are off by default. An explicit upload policy still leaves existing Vault originals under app review. Vault briefs mask detected sensitive text even when the process disables automatic redaction for other tools. Review the preview before sharing and assume that a client can store anything it reads.

The local audit log records the harness, tool, target and outcome of dispatched calls. Invalid JSON and initialization messages can be rejected before dispatch.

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
