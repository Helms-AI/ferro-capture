import FerroCaptureKit
import Foundation

public struct HelpCommandSpec: Codable, Sendable {
    public let command: String
    public let mcpTool: String
    public let summary: String
    public let sideEffects: String
    public let requiresPermission: [String]
    public let requiresPolicy: [String]
    public let argsSchema: [String: String]
    public let examples: [String]

    enum CodingKeys: String, CodingKey {
        case command, summary, examples
        case mcpTool = "mcp_tool"
        case sideEffects = "side_effects"
        case requiresPermission = "requires_permission"
        case requiresPolicy = "requires_policy"
        case argsSchema = "args_schema"
    }
}

public struct HelpWorkflowSpec: Codable, Sendable {
    public let id: String
    public let summary: String
    public let steps: [String]
}

public struct RootHelpPayload: Codable, Sendable {
    public let schemaVersion: Int
    public let tool: String
    public let version: String
    public let coreBinary: String
    public let externalCompiler: String
    public let platform: String
    public let capabilities: [String: Bool]
    public let commands: [HelpCommandSpec]
    public let workflows: [HelpWorkflowSpec]

    enum CodingKeys: String, CodingKey {
        case tool, version, platform, capabilities, commands, workflows
        case schemaVersion = "schema_version"
        case coreBinary = "core_binary"
        case externalCompiler = "external_compiler"
    }
}

/// Zero-allocation cached AI-native CLI help (`help --json`, `<cmd> --help --json`, `help --llms`).
public enum AiNativeHelp {
    public static let commandSpecs: [HelpCommandSpec] = [
        HelpCommandSpec(command: "status", mcpTool: "capture_status", summary: "Return runtime status or check the active Vault without listing content.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["scope": "optional vault"], examples: ["ferro-capture status --json", "ferro-capture status --scope vault --json"]),
        HelpCommandSpec(command: "permissions", mcpTool: "capture_permissions", summary: "Check macOS Screen Recording and audio permissions.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture permissions --json"]),
        HelpCommandSpec(command: "list-displays", mcpTool: "capture_list_displays", summary: "List active displays with logical dimensions and Retina scale.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture list-displays --json"]),
        HelpCommandSpec(command: "list-windows", mcpTool: "capture_list_windows", summary: "List visible on-screen windows with IDs and bounds.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["limit": "optional integer"], examples: ["ferro-capture list-windows --limit 15 --json"]),
        HelpCommandSpec(command: "capture-region", mcpTool: "capture_region", summary: "Capture a screen region to the local vault (optional x,y,w,h).", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["region": "optional x,y,w,h", "out": "optional path"], examples: ["ferro-capture capture-region --region 100,100,640,480 --json"]),
        HelpCommandSpec(command: "capture-window", mcpTool: "capture_window", summary: "Capture a window by window ID or interactively.", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["window_id": "optional integer", "out": "optional path"], examples: ["ferro-capture capture-window --window-id 42 --json"]),
        HelpCommandSpec(command: "capture-display", mcpTool: "capture_display", summary: "Capture the primary display to the local vault.", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["out": "optional path"], examples: ["ferro-capture capture-display --json"]),
        HelpCommandSpec(
            command: "capture-wait-for-change",
            mcpTool: "capture_wait_for_change",
            summary: "Poll display/region via VisualDiffEngine until changed >= threshold or stabilized (or compare --left/--right).",
            sideEffects: "local_write",
            requiresPermission: ["screen_recording"],
            requiresPolicy: [],
            argsSchema: [
                "left": "optional baseline image path (skips live capture)",
                "right": "optional candidate image path (skips live capture)",
                "region": "optional x,y,w,h",
                "display": "optional display ID integer",
                "threshold": "optional diff percent threshold (default 0.5)",
                "stable_ms": "optional stabilization wait ms",
                "timeout_ms": "optional max wait ms (default 10000)",
                "interval_ms": "optional poll interval ms (default 250)",
                "heatmap_out": "optional heatmap PNG path",
            ],
            examples: ["ferro-capture capture-wait-for-change --threshold 1.0 --timeout-ms 5000 --json"]
        ),
        HelpCommandSpec(
            command: "capture-assert-visual",
            mcpTool: "capture_assert_visual",
            summary: "Assert image/display matches --baseline within pixel diff threshold and return OCR diff + heatmap.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "baseline": "required baseline image path",
                "path": "optional candidate image path (captures display if omitted)",
                "region": "optional x,y,w,h when capturing live",
                "max_diff_percent": "optional allowed diff percent (default 0.0)",
                "pixel_threshold": "optional channel delta threshold 0..255 (default 12)",
                "heatmap_out": "optional heatmap PNG output path",
            ],
            examples: ["ferro-capture capture-assert-visual --baseline base.png --path cand.png --json"]
        ),
        HelpCommandSpec(
            command: "capture-annotate",
            mcpTool: "capture_annotate",
            summary: "Apply JSON VectorAnnotation array (incl. magnify_loupe, blur_redact, arrow, text) and export.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "path": "required input image path",
                "annotations": "optional JSON array of VectorAnnotation objects",
                "out": "optional output file path",
                "format": "optional png|png-optimized|webp|heic|jpeg|pdf (default png)",
                "scale": "optional 0.5..3.0 (default 1)",
            ],
            examples: ["ferro-capture capture-annotate --path in.png --format webp --out out.webp --json"]
        ),
        HelpCommandSpec(
            command: "record-start",
            mcpTool: "record_start",
            summary: "Start ScreenCaptureKit VideoToolbox recording (video-only by default; mic/camera require allow_av).",
            sideEffects: "av_capture",
            requiresPermission: ["screen_recording"],
            requiresPolicy: ["allow_av (only when mic=true or camera=true)"],
            argsSchema: [
                "duration": "optional seconds for single-shot timed MP4 recording",
                "out": "optional output .mp4 path",
                "display": "optional display ID integer",
                "window_id": "optional window ID integer",
                "region": "optional x,y,w,h",
                "fps": "optional integer (default 60)",
                "codec": "optional h264|hevc (default h264)",
                "cursor": "optional bool (default true)",
                "system_audio": "optional bool (default false)",
                "mic": "optional bool (requires --allow-av)",
                "camera": "optional bool (requires --allow-av)",
            ],
            examples: [
                "ferro-capture record-start --duration 5 --out /tmp/demo.mp4 --fps 60 --codec h264 --json",
                "ferro-capture record-start --region 0,0,1280,720 --cursor true --json",
            ]
        ),
        HelpCommandSpec(
            command: "record-stop",
            mcpTool: "record_stop",
            summary: "Stop active recording session, finalize MP4 via AVAssetWriter, and index in Local Vault.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [:],
            examples: ["ferro-capture record-stop --json"]
        ),
        HelpCommandSpec(
            command: "record-status",
            mcpTool: "record_status",
            summary: "Inspect active recording session and rolling replay buffer state.",
            sideEffects: "read_only",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [:],
            examples: ["ferro-capture record-status --json"]
        ),
        HelpCommandSpec(
            command: "replay-save",
            mcpTool: "replay_save",
            summary: "Save the rolling replay ring buffer retroactively to a hardware-encoded MP4 in Local Vault.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "last_seconds": "optional trailing seconds to export",
                "out": "optional output .mp4 path",
                "codec": "optional h264|hevc (default h264)",
            ],
            examples: ["ferro-capture replay-save --last-seconds 30 --json"]
        ),
        HelpCommandSpec(
            command: "scroll-stitch",
            mcpTool: "scroll_stitch",
            summary: "Stitch sequential scrolling frames with FNV-1a sticky-header deduplication into a PNG.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "paths": "required comma-separated image paths",
                "out": "optional output .png path",
                "direction": "optional vertical|horizontal (default vertical)",
            ],
            examples: ["ferro-capture scroll-stitch --paths a.png,b.png --out stitched.png --direction vertical --json"]
        ),
        HelpCommandSpec(
            command: "studio-export",
            mcpTool: "studio_export",
            summary: "Render and export an image via ImageStudioRenderer with optional Vision PII auto-redaction.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "path": "required input image path",
                "out": "optional output file path",
                "format": "optional png|png-optimized|webp|heic|jpeg|pdf (default png)",
                "scale": "optional 1|2 (default 1)",
                "auto_redact": "optional bool (default false)",
            ],
            examples: ["ferro-capture studio-export --path in.png --out out.png --format png --scale 2 --auto-redact true --json"]
        ),
        HelpCommandSpec(
            command: "video-silence-trim",
            mcpTool: "video_silence_trim",
            summary: "Detect silent pauses via AVAssetReader PCM RMS and export a non-destructively trimmed MP4.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "path": "required input video path",
                "out": "optional output .mp4 path",
                "threshold_db": "optional dBFS threshold (default -42)",
                "min_silence_sec": "optional minimum silence duration (default 0.6)",
            ],
            examples: ["ferro-capture video-silence-trim --path in.mp4 --out out.mp4 --json"]
        ),
        HelpCommandSpec(
            command: "video-reframe",
            mcpTool: "video_reframe",
            summary: "Compute cursor-aware crop rect or export reframed MP4 (9:16|1:1|4:5|16:9).",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "path": "optional input video path to export reframed MP4",
                "out": "optional output .mp4 path",
                "width": "source width (geometry mode)",
                "height": "source height (geometry mode)",
                "aspect": "9:16|1:1|4:5|16:9 (default 9:16)",
                "focus_x": "optional focus X 0..1 (default 0.5)",
                "focus_y": "optional focus Y 0..1 (default 0.5)",
            ],
            examples: [
                "ferro-capture video-reframe --width 1920 --height 1080 --aspect 9:16 --json",
                "ferro-capture video-reframe --path in.mp4 --out out.mp4 --aspect 9:16 --json",
            ]
        ),
        HelpCommandSpec(command: "vault-sessions", mcpTool: "vault_sessions", summary: "List named sessions and capture bursts within the permitted selection.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture vault-sessions --json"]),
        HelpCommandSpec(command: "vault-diff", mcpTool: "vault_diff", summary: "Compute OCR and metadata diff between two vault entries.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["left": "left entry id", "right": "right entry id"], examples: ["ferro-capture vault-diff --left <id1> --right <id2> --json"]),
        HelpCommandSpec(
            command: "vault-semantic-search",
            mcpTool: "vault_semantic_search",
            summary: "Find related terms in reviewed excerpts. The interactive CLI also supports image similarity and full-text search.",
            sideEffects: "read_only",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "query": "required search query",
                "limit": "optional max hits (default 20)",
                "image": "optional CLI-only query image path for visual similarity",
                "app": "optional source app", "session": "optional session name",
                "type": "optional image|video|gif|ocr", "provider": "optional provider id",
                "cursor": "optional result offset",
            ],
            examples: ["ferro-capture vault-semantic-search --query \"timeout error\" --json"]
        ),
        HelpCommandSpec(
            command: "vault-dedupe",
            mcpTool: "vault_dedupe",
            summary: "Detect near-duplicate captures. MCP can preview duplicate groups in the reviewed selection.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "max_distance": "optional Hamming distance threshold (default 6)",
                "apply": "optional bool (default false; dry-run)",
            ],
            examples: ["ferro-capture vault-dedupe --max-distance 6 --json"]
        ),
        HelpCommandSpec(
            command: "vault-retention",
            mcpTool: "vault_retention",
            summary: "Plan Vault cleanup. MCP can preview candidates in the reviewed selection.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "apply": "optional bool (default false; dry-run)",
                "max_age_days": "optional max age in days (default 30)",
                "max_total_bytes": "optional vault size cap in bytes",
                "uploaded_only": "optional bool (default true)",
                "protect_pinned_and_tagged": "optional bool (default true)",
                "use_trash": "optional bool (default true)",
            ],
            examples: ["ferro-capture vault-retention --max-age-days 30 --json"]
        ),
        HelpCommandSpec(
            command: "replay-ask-ai",
            mcpTool: "replay_ask_ai",
            summary: "Analyze trailing replay video clip via ReplayCopilotService with PII redaction.",
            sideEffects: "read_only",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "path": "optional video path (uses latest vault video if omitted)",
                "last_seconds": "optional trailing seconds (default 30)",
                "prompt": "optional question about the clip",
                "offline": "optional bool (default true)",
            ],
            examples: ["ferro-capture replay-ask-ai --last-seconds 30 --offline true --json"]
        ),
        HelpCommandSpec(
            command: "sop-generate",
            mcpTool: "sop_generate",
            summary: "Generate PII-scrubbed SOP guide, PR walkthrough, or bug ticket Markdown.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: [
                "format": "optional sop|pr|bug-ticket (default sop)",
                "path": "optional video path for keyframe extraction",
                "app": "optional app name (default FerroCapture)",
                "notes": "optional step notes or transcript text",
                "out": "optional Markdown output path",
                "assets_dir": "optional keyframe output directory",
            ],
            examples: ["ferro-capture sop-generate --format sop --out guide.md --json"]
        ),
        HelpCommandSpec(command: "ai-build-pipeline", mcpTool: "ai_build_pipeline", summary: "Build a conflict-free ShareX-style pipeline from plain English.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["prompt": "plain-English workflow description"], examples: ["ferro-capture ai-build-pipeline --prompt \"capture window redact secrets upload OneDrive\" --json"]),
        HelpCommandSpec(command: "ocr-extract", mcpTool: "ocr_extract", summary: "Run offline Apple Vision OCR on an image file.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["path": "required image path"], examples: ["ferro-capture ocr-extract --path shot.png --json"]),
        HelpCommandSpec(command: "qr-decode", mcpTool: "qr_decode", summary: "Decode QR codes and barcodes offline using Apple Vision.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["path": "required image path"], examples: ["ferro-capture qr-decode --path code.png --json"]),
        HelpCommandSpec(command: "redact-scan-pii", mcpTool: "redact_scan_pii", summary: "Detect and mask API keys, tokens, emails, and IPv4 addresses locally.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["text": "required string"], examples: ["ferro-capture redact-scan-pii --text \"token=<your-api-token>\" --json"]),
        HelpCommandSpec(command: "vault-search", mcpTool: "vault_search", summary: "Search text, titles, apps and tags. MCP returns approved snippets with match reasons.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["query": "optional string", "type": "optional image|video|gif|ocr", "provider": "optional provider id", "app": "optional source app", "session": "optional session name", "limit": "optional result count 1–100", "cursor": "optional result offset"], examples: ["ferro-capture vault-search --query timeout --limit 10 --json"]),
        HelpCommandSpec(command: "vault-get", mcpTool: "vault_get", summary: "Fetch an approved excerpt by ID or a reviewed Markdown brief by source references.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "entry ID, unless sources supplied", "revision": "optional expected revision", "sources": "ordered array of id and revision pairs for a redacted brief"], examples: ["ferro-capture vault-get --id <id> --json"]),
        HelpCommandSpec(command: "vault-tag", mcpTool: "vault_tag", summary: "Suggest tags for review in Vault. The interactive CLI applies tags directly.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required entry id", "revision": "required MCP revision", "tags": "list of 1–10 short tags", "propose": "MCP requires true to queue a suggestion"], examples: ["ferro-capture vault-tag --id <id> --tags docs,oauth --json"]),
        HelpCommandSpec(command: "vault-delete", mcpTool: "vault_delete", summary: "Suggest moving a capture to Trash for review in Vault. The interactive CLI moves it directly.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required entry id", "revision": "required MCP revision", "propose": "MCP requires true to queue a suggestion"], examples: ["ferro-capture vault-delete --id <id> --json"]),
        HelpCommandSpec(command: "storage-list-providers", mcpTool: "storage_list_providers", summary: "List all 9 default-enabled @ferro/storage@1 providers and scopes.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture storage-list-providers --json"]),
        HelpCommandSpec(command: "storage-upload", mcpTool: "storage_upload", summary: "Upload a Vault original from the interactive CLI with explicit opt-in. MCP requires review in the app.", sideEffects: "network_upload", requiresPermission: [], requiresPolicy: ["allow_upload"], argsSchema: ["provider": "required provider id", "id": "required entry id"], examples: ["ferro-capture --allow-upload storage-upload --provider onedrive --id <id> --json"]),
        HelpCommandSpec(command: "storage-queue-status", mcpTool: "storage_queue_status", summary: "Inspect pending offline DLQ upload count and recent receipts.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture storage-queue-status --json"]),
        HelpCommandSpec(command: "storage-retry-dlq", mcpTool: "storage_retry_dlq", summary: "Retry queued uploads from the interactive CLI. MCP requires review in the app.", sideEffects: "network_upload", requiresPermission: [], requiresPolicy: ["allow_upload"], argsSchema: [:], examples: ["ferro-capture --allow-upload storage-retry-dlq --json"]),
        HelpCommandSpec(command: "pipeline-list", mcpTool: "pipeline_list", summary: "List persisted automation pipelines from pipelines.json (with defaults).", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture pipeline-list --json"]),
        HelpCommandSpec(command: "pipeline-run", mcpTool: "pipeline_run", summary: "Execute a persisted pipeline end-to-end (cloud upload step gated by --allow-upload).", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required pipeline id", "path": "optional existing image path", "provider": "optional override provider id"], examples: ["ferro-capture pipeline-run --id quick-ocr-clipboard --json"]),
        HelpCommandSpec(command: "hotkeys-list", mcpTool: "hotkeys_list", summary: "List all 26 global hotkey bindings from persisted hotkeys.json and conflict status.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture hotkeys-list --json"]),
        HelpCommandSpec(command: "hotkeys-set", mcpTool: "hotkeys_set", summary: "Update and persist a global shortcut binding in hotkeys.json.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["action": "required action id", "shortcut": "required combo"], examples: ["ferro-capture hotkeys-set --action capture_region --shortcut ⇧⌘4 --json"]),
        HelpCommandSpec(command: "hotkeys-preset", mcpTool: "hotkeys_preset", summary: "Switch and persist keymap preset (ferro|macos|cleanshot|sharex) in hotkeys.json.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["preset": "required preset id"], examples: ["ferro-capture hotkeys-preset --preset cleanshot --json"]),
        HelpCommandSpec(
            command: "settings-get",
            mcpTool: "settings_get",
            summary: "Read persisted app settings from settings.json (all fields or a single --key).",
            sideEffects: "read_only",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: ["key": "optional setting key (camelCase or snake_case)"],
            examples: ["ferro-capture settings-get --json", "ferro-capture settings-get --key defaultImageFormat --json"]
        ),
        HelpCommandSpec(
            command: "settings-set",
            mcpTool: "settings_set",
            summary: "Validate and atomically persist a typed setting in settings.json.",
            sideEffects: "local_write",
            requiresPermission: [],
            requiresPolicy: [],
            argsSchema: ["key": "required setting key", "value": "required typed value"],
            examples: ["ferro-capture settings-set --key defaultImageFormat --value PNG --json"]
        ),
        HelpCommandSpec(command: "ai-analyze", mcpTool: "ai_analyze", summary: "Analyze submitted text or use reviewed source references for cited text analysis.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["mode": "bug-report|stacktrace-pack|design-xray", "sources": "ordered array of id and revision pairs instead of text or image", "text": "text unless sources supplied", "app": "optional app name", "model": "optional Ollama model (default qwen2.5vl)", "path": "optional image path for vision", "offline": "optional bool"], examples: ["ferro-capture ai-analyze --mode stacktrace-pack --text \"fatal error\" --model qwen2.5vl --json"]),
    ]

    public static let workflows: [HelpWorkflowSpec] = [
        HelpWorkflowSpec(id: "capture-and-redact", summary: "Capture a region, extract offline text, and redact secrets before sharing.", steps: ["capture-region", "ocr-extract", "redact-scan-pii"]),
        HelpWorkflowSpec(id: "record-and-save", summary: "Record a video-only MP4 clip or manage a live recording session.", steps: ["record-start --duration 5 --out clip.mp4", "record-status", "record-stop"]),
        HelpWorkflowSpec(id: "stacktrace-context-pack", summary: "Build a redacted agent context pack from terminal or Xcode errors.", steps: ["ocr-extract", "ai-analyze --mode stacktrace-pack"]),
        HelpWorkflowSpec(id: "safe-upload-pipeline", summary: "Verify default-enabled OAuth providers and upload with explicit opt-in policy.", steps: ["storage-list-providers", "--allow-upload storage-upload"]),
    ]

    private static let cachedRootJSON: String = {
        let payload = RootHelpPayload(
            schemaVersion: 1,
            tool: "ferro-capture",
            version: BuildIdentity.version,
            coreBinary: "ferro-capture-core",
            externalCompiler: "ferro (read-only Helms-AI/ferro)",
            platform: "macos-arm64",
            capabilities: [
                "offline_ocr": true,
                "qr_decode": true,
                "pii_scanner": true,
                "screen_recording": true,
                "rolling_replay": true,
                "oauth_providers_default_enabled": true,
                "universal_hotkeys": true,
                "stdio_mcp": true,
                "ollama_with_offline_fallback": true,
            ],
            commands: commandSpecs,
            workflows: workflows
        )
        let data = (try? JSONEncoder().encode(payload)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }()

    public static func rootHelpJSON() -> String { cachedRootJSON }

    public static func commandHelpJSON(command: String) -> String {
        guard let spec = commandSpecs.first(where: { $0.command == command || $0.mcpTool == command }) else {
            return #"{"ok":false,"schema_version":1,"error":{"code":"UNKNOWN_COMMAND","message":"Unknown command","hint":"Run ferro-capture help --json to list all commands.","docs_command":"ferro-capture help --llms"}}"#
        }
        let data = (try? JSONEncoder().encode(spec)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static let cachedLlmsCard: String = """
    # ferro-capture CLI & MCP (v\(BuildIdentity.version))
    Local-first screen capture, recording, Vision OCR, PII redaction, 9 OAuth providers, 26 hotkeys, 45 1:1 CLI/MCP verbs.
    Core binary: `ferro-capture-core` (distinct from external `ferro` compiler).

    ## Discovery
    - `ferro-capture help --json` — command/workflow catalog (schema_version: 1)
    - `ferro-capture <cmd> --help --json` — args, side_effects & mcp_tool
    - `ferro-capture mcp` — stdio JSON-RPC 2.0 server (1:1 with CLI)

    ## 45 Commands
    - Discovery: `status`, `permissions`, `list-displays`, `list-windows`
    - Capture: `capture-region`, `capture-window`, `capture-display`, `capture-wait-for-change`, `capture-assert-visual`, `capture-annotate`
    - Video: `record-start`, `record-stop`, `record-status`, `replay-save`, `replay-ask-ai`, `video-reframe`, `video-silence-trim`, `sop-generate`
    - Studio: `scroll-stitch`, `studio-export` (`png|png-optimized|webp|heic|jpeg|pdf`)
    - Vision/PII: `ocr-extract`, `qr-decode`, `redact-scan-pii`
    - Vault: `vault-search`, `vault-semantic-search`, `vault-get`, `vault-tag`, `vault-delete`, `vault-sessions`, `vault-diff`, `vault-dedupe`, `vault-retention`
    - Storage: `storage-list-providers`, `storage-upload` (`--allow-upload`), `storage-queue-status`, `storage-retry-dlq`
    - Automation: `pipeline-list`, `pipeline-run`, `ai-build-pipeline`, `hotkeys-list`, `hotkeys-set`, `hotkeys-preset`
    - Settings & AI: `settings-get`, `settings-set`, `ai-analyze`

    ## Policy Gates
    - MCP uses a 30-minute Vault selection. For a redacted brief, pass vault_search id and revision pairs in vault_get sources. Review edits and cleanup in Vault.
    - PII redaction ON (`--no-auto-redact-pii` disables). Uploads & mic/camera OFF (`--allow-upload`, `--allow-av`).
    - Errors: `{ ok: false, error: { code, message, hint, fix_command, docs_command } }`.
    """

    public static func llmsCheatSheet() -> String { cachedLlmsCard }

    public static func skillsList() -> [String] { ["ferro-capture"] }
}
