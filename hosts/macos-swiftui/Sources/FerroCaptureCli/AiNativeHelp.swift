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
        HelpCommandSpec(command: "status", mcpTool: "capture_status", summary: "Return runtime version, vault counts, replay state, and policy flags.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture status --json"]),
        HelpCommandSpec(command: "permissions", mcpTool: "capture_permissions", summary: "Check macOS Screen Recording and audio permissions.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture permissions --json"]),
        HelpCommandSpec(command: "list-displays", mcpTool: "capture_list_displays", summary: "List active displays with logical dimensions and Retina scale.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture list-displays --json"]),
        HelpCommandSpec(command: "list-windows", mcpTool: "capture_list_windows", summary: "List visible on-screen windows with IDs and bounds.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["limit": "optional integer"], examples: ["ferro-capture list-windows --limit 15 --json"]),
        HelpCommandSpec(command: "capture-region", mcpTool: "capture_region", summary: "Capture a screen region to the local vault (optional x,y,w,h).", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["region": "optional x,y,w,h", "out": "optional path"], examples: ["ferro-capture capture-region --region 100,100,640,480 --json"]),
        HelpCommandSpec(command: "capture-window", mcpTool: "capture_window", summary: "Capture a window by window ID or interactively.", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["window_id": "optional integer"], examples: ["ferro-capture capture-window --window-id 42 --json"]),
        HelpCommandSpec(command: "capture-display", mcpTool: "capture_display", summary: "Capture the primary display to the local vault.", sideEffects: "local_write", requiresPermission: ["screen_recording"], requiresPolicy: [], argsSchema: ["out": "optional path"], examples: ["ferro-capture capture-display --json"]),
        HelpCommandSpec(command: "record-start", mcpTool: "record_start", summary: "Start screen recording (mic/camera require host AV policy).", sideEffects: "av_capture", requiresPermission: ["screen_recording"], requiresPolicy: ["allow_av"], argsSchema: ["mic": "optional bool", "camera": "optional bool"], examples: ["ferro-capture record-start --json"]),
        HelpCommandSpec(command: "record-status", mcpTool: "record_status", summary: "Inspect recording and rolling replay buffer state.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture record-status --json"]),
        HelpCommandSpec(command: "video-reframe", mcpTool: "video_reframe", summary: "Compute cursor-aware 9:16 or 1:1 reframe crop rect.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["width": "source width", "height": "source height", "aspect": "9:16|1:1"], examples: ["ferro-capture video-reframe --width 3840 --height 2160 --aspect 9:16 --json"]),
        HelpCommandSpec(command: "vault-sessions", mcpTool: "vault_sessions", summary: "Group local vault captures into app-based Smart Sessions.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture vault-sessions --json"]),
        HelpCommandSpec(command: "vault-diff", mcpTool: "vault_diff", summary: "Compute OCR and metadata diff between two vault entries.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["left": "left entry id", "right": "right entry id"], examples: ["ferro-capture vault-diff --left <id1> --right <id2> --json"]),
        HelpCommandSpec(command: "ai-build-pipeline", mcpTool: "ai_build_pipeline", summary: "Build a conflict-free ShareX-style pipeline from plain English.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["prompt": "plain-English workflow description"], examples: ["ferro-capture ai-build-pipeline --prompt \"capture window redact secrets upload OneDrive\" --json"]),
        HelpCommandSpec(command: "ocr-extract", mcpTool: "ocr_extract", summary: "Run offline Apple Vision OCR on an image file.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["path": "required image path"], examples: ["ferro-capture ocr-extract --path shot.png --json"]),
        HelpCommandSpec(command: "qr-decode", mcpTool: "qr_decode", summary: "Decode QR codes and barcodes offline using Apple Vision.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["path": "required image path"], examples: ["ferro-capture qr-decode --path code.png --json"]),
        HelpCommandSpec(command: "redact-scan-pii", mcpTool: "redact_scan_pii", summary: "Detect and mask API keys, tokens, emails, and IPv4 addresses locally.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["text": "required string"], examples: ["ferro-capture redact-scan-pii --text \"token=sk-live-1234567890abcdef\" --json"]),
        HelpCommandSpec(command: "vault-search", mcpTool: "vault_search", summary: "Search local vault entries by filename, app, OCR text, or tag.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["query": "optional string", "type": "optional image|video|gif|ocr", "provider": "optional provider id"], examples: ["ferro-capture vault-search --query onedrive --json"]),
        HelpCommandSpec(command: "vault-get", mcpTool: "vault_get", summary: "Fetch a single local vault entry by ID.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required entry id"], examples: ["ferro-capture vault-get --id <id> --json"]),
        HelpCommandSpec(command: "vault-tag", mcpTool: "vault_tag", summary: "Attach comma-separated tags to a local vault entry.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required entry id", "tags": "required csv tags"], examples: ["ferro-capture vault-tag --id <id> --tags docs,oauth --json"]),
        HelpCommandSpec(command: "vault-delete", mcpTool: "vault_delete", summary: "Move a vault entry to Trash and remove from index.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required entry id"], examples: ["ferro-capture vault-delete --id <id> --json"]),
        HelpCommandSpec(command: "storage-list-providers", mcpTool: "storage_list_providers", summary: "List all 9 default-enabled @ferro/storage@1 providers and scopes.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture storage-list-providers --json"]),
        HelpCommandSpec(command: "storage-upload", mcpTool: "storage_upload", summary: "Upload a vault entry via idempotent EIP router (opt-in policy).", sideEffects: "network_upload", requiresPermission: [], requiresPolicy: ["allow_upload"], argsSchema: ["provider": "required provider id", "id": "required entry id"], examples: ["ferro-capture --allow-upload storage-upload --provider onedrive --id <id> --json"]),
        HelpCommandSpec(command: "storage-queue-status", mcpTool: "storage_queue_status", summary: "Inspect pending offline DLQ upload count and recent receipts.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture storage-queue-status --json"]),
        HelpCommandSpec(command: "storage-retry-dlq", mcpTool: "storage_retry_dlq", summary: "Retry queued offline uploads.", sideEffects: "network_upload", requiresPermission: [], requiresPolicy: ["allow_upload"], argsSchema: [:], examples: ["ferro-capture --allow-upload storage-retry-dlq --json"]),
        HelpCommandSpec(command: "pipeline-list", mcpTool: "pipeline_list", summary: "List post-capture ShareX-style automation pipelines.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture pipeline-list --json"]),
        HelpCommandSpec(command: "pipeline-run", mcpTool: "pipeline_run", summary: "Execute a named pipeline (dry-run by default without --allow-upload).", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["id": "required pipeline id"], examples: ["ferro-capture pipeline-run --id quick-ocr-clipboard --json"]),
        HelpCommandSpec(command: "hotkeys-list", mcpTool: "hotkeys_list", summary: "List all 23 global hotkey bindings and conflict status.", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: [:], examples: ["ferro-capture hotkeys-list --json"]),
        HelpCommandSpec(command: "hotkeys-set", mcpTool: "hotkeys_set", summary: "Update a global shortcut binding and report any conflict.", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["action": "required action id", "shortcut": "required combo"], examples: ["ferro-capture hotkeys-set --action capture_region --shortcut ⇧⌘4 --json"]),
        HelpCommandSpec(command: "hotkeys-preset", mcpTool: "hotkeys_preset", summary: "Switch keymap preset (ferro|macos|cleanshot|sharex).", sideEffects: "local_write", requiresPermission: [], requiresPolicy: [], argsSchema: ["preset": "required preset id"], examples: ["ferro-capture hotkeys-preset --preset cleanshot --json"]),
        HelpCommandSpec(command: "ai-analyze", mcpTool: "ai_analyze", summary: "Run offline deterministic AI helpers (bug-report|stacktrace-pack|design-xray).", sideEffects: "read_only", requiresPermission: [], requiresPolicy: [], argsSchema: ["mode": "bug-report|stacktrace-pack|design-xray", "text": "required text", "app": "optional app name"], examples: ["ferro-capture ai-analyze --mode stacktrace-pack --text \"fatal error\" --json"]),
    ]

    public static let workflows: [HelpWorkflowSpec] = [
        HelpWorkflowSpec(id: "capture-and-redact", summary: "Capture a region, extract offline text, and redact secrets before sharing.", steps: ["capture-region", "ocr-extract", "redact-scan-pii"]),
        HelpWorkflowSpec(id: "stacktrace-context-pack", summary: "Build a redacted agent context pack from terminal or Xcode errors.", steps: ["ocr-extract", "ai-analyze --mode stacktrace-pack"]),
        HelpWorkflowSpec(id: "safe-upload-pipeline", summary: "Verify default-enabled OAuth providers and upload with explicit opt-in policy.", steps: ["storage-list-providers", "--allow-upload storage-upload"]),
    ]

    private static let cachedRootJSON: String = {
        let payload = RootHelpPayload(
            schemaVersion: 1,
            tool: "ferro-capture",
            version: "0.2.0",
            coreBinary: "ferro-capture-core",
            externalCompiler: "ferro (read-only Helms-AI/ferro)",
            platform: "macos-arm64",
            capabilities: [
                "offline_ocr": true,
                "qr_decode": true,
                "pii_scanner": true,
                "oauth_providers_default_enabled": true,
                "universal_hotkeys": true,
                "stdio_mcp": true,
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
    # ferro-capture CLI & MCP (v0.2.0)
    Local-first screen capture, Vision OCR, PII redaction, 9 OAuth storage providers, 23 global hotkeys, and stdio MCP.
    Core binary: `ferro-capture-core` (distinct from external read-only `ferro` compiler).

    ## Discovery (AI-Native)
    - `ferro-capture help --json` — RFC 8259 command/workflow/capability catalog
    - `ferro-capture <cmd> --help --json` — exact schema, side_effects & mcp_tool
    - `ferro-capture mcp` — stdio JSON-RPC 2.0 server (1:1 with CLI)
    - `ferro-capture skills list|get|path` — bundled harness workflow guides

    ## Core Commands
    - Discovery: `status`, `permissions`, `list-displays`, `list-windows`
    - Capture: `capture-region`, `capture-window`, `capture-display`, `record-start`
    - Vision/PII: `ocr-extract --path`, `qr-decode --path`, `redact-scan-pii --text`
    - Vault: `vault-search`, `vault-get`, `vault-tag`, `vault-delete`
    - Storage (9 default-enabled): `storage-list-providers`, `storage-upload` (`--allow-upload`), `storage-queue-status`, `storage-retry-dlq`
    - Automation: `pipeline-list`, `pipeline-run`, `hotkeys-list`, `hotkeys-set`, `hotkeys-preset`
    - AI (offline): `ai-analyze --mode bug-report|stacktrace-pack|design-xray --text`

    ## Process Policy Gates
    - PII auto-redaction ON by default (`--no-auto-redact-pii` disables).
    - Cloud uploads & mic/camera OFF by default (`--allow-upload`, `--allow-av`).
    - Every error returns `{ ok: false, error: { code, message, hint, fix_command, docs_command } }`.
    """

    public static func llmsCheatSheet() -> String { cachedLlmsCard }

    public static func skillsList() -> [String] { ["ferro-capture"] }
}
