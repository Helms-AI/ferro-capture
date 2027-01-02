using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace FerroCapture.Windows;

public sealed record PiiFinding(string Kind, string MaskedPreview);

public sealed record PiiScanResult(string RedactedText, IReadOnlyList<PiiFinding> Findings);

/// <summary>
/// Deterministic local PII/secret scanner used by CLI <c>redact-scan-pii</c> and MCP audit logs.
/// </summary>
public static partial class PiiScanner
{
    [GeneratedRegex(@"\b(sk|pk|ghp|gho|xoxb|xoxp|AKIA)[-_A-Za-z0-9]{12,}\b")]
    private static partial Regex TokenRegex();

    [GeneratedRegex(@"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}")]
    private static partial Regex EmailRegex();

    [GeneratedRegex(@"\b(?:\d{1,3}\.){3}\d{1,3}\b")]
    private static partial Regex Ipv4Regex();

    public static PiiScanResult Scan(string input)
    {
        if (string.IsNullOrEmpty(input))
        {
            return new PiiScanResult(string.Empty, Array.Empty<PiiFinding>());
        }

        var findings = new List<PiiFinding>();
        var text = TokenRegex().Replace(input, _ =>
        {
            findings.Add(new PiiFinding("secret_token", "[REDACTED_TOKEN]"));
            return "[REDACTED_TOKEN]";
        });
        text = EmailRegex().Replace(text, _ =>
        {
            findings.Add(new PiiFinding("email", "[REDACTED_EMAIL]"));
            return "[REDACTED_EMAIL]";
        });
        text = Ipv4Regex().Replace(text, _ =>
        {
            findings.Add(new PiiFinding("ipv4", "[REDACTED_IP]"));
            return "[REDACTED_IP]";
        });

        return new PiiScanResult(text, findings);
    }
}

public sealed record HelpCommandSpec(
    [property: JsonPropertyName("command")] string Command,
    [property: JsonPropertyName("mcp_tool")] string McpTool,
    [property: JsonPropertyName("summary")] string Summary,
    [property: JsonPropertyName("side_effects")] string SideEffects,
    [property: JsonPropertyName("requires_permission")] IReadOnlyList<string> RequiresPermission,
    [property: JsonPropertyName("requires_policy")] IReadOnlyList<string> RequiresPolicy,
    [property: JsonPropertyName("args_schema")] IReadOnlyDictionary<string, string> ArgsSchema,
    [property: JsonPropertyName("examples")] IReadOnlyList<string> Examples);

public sealed record HelpWorkflowSpec(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("summary")] string Summary,
    [property: JsonPropertyName("steps")] IReadOnlyList<string> Steps);

public sealed record RootHelpPayload(
    [property: JsonPropertyName("schema_version")] int SchemaVersion,
    [property: JsonPropertyName("tool")] string Tool,
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("core_binary")] string CoreBinary,
    [property: JsonPropertyName("external_compiler")] string ExternalCompiler,
    [property: JsonPropertyName("platform")] string Platform,
    [property: JsonPropertyName("capabilities")] IReadOnlyDictionary<string, bool> Capabilities,
    [property: JsonPropertyName("commands")] IReadOnlyList<HelpCommandSpec> Commands,
    [property: JsonPropertyName("workflows")] IReadOnlyList<HelpWorkflowSpec> Workflows);

public sealed record CliErrorDetail(
    [property: JsonPropertyName("code")] string Code,
    [property: JsonPropertyName("message")] string Message,
    [property: JsonPropertyName("hint")] string Hint,
    [property: JsonPropertyName("fix_command")] string? FixCommand = null,
    [property: JsonPropertyName("docs_command")] string DocsCommand = "ferro-capture help --llms");

public sealed record CliEnvelope(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("schema_version")] int SchemaVersion,
    [property: JsonPropertyName("command")] string Command,
    [property: JsonPropertyName("data")] JsonElement? Data = null,
    [property: JsonPropertyName("error")] CliErrorDetail? Error = null)
{
    private static readonly JsonSerializerOptions CompactJson = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static CliEnvelope Success<T>(string command, T payload)
    {
        var element = JsonSerializer.SerializeToElement(payload, AtomicJsonFile.SerializerOptions);
        return new CliEnvelope(true, 1, command, element, null);
    }

    public static CliEnvelope Failure(string command, CliErrorDetail error)
        => new(false, 1, command, null, error);

    public string ToJsonString() => JsonSerializer.Serialize(this, CompactJson);
}

public static class WindowsAiNativeHelp
{
    public const string Version = BuildIdentity.Version;

    /// <summary>
    /// All 37 canonical CLI/MCP verbs matching macOS <c>AiNativeHelp.swift</c> (35) plus
    /// <c>settings-get</c> and <c>settings-set</c>.
    /// </summary>
    public static readonly IReadOnlyList<HelpCommandSpec> CommandSpecs =
    [
        new("status", "capture_status", "Return runtime version, vault counts, replay state, and policy flags.", "read_only", [], [], new Dictionary<string, string> { ["scope"] = "optional vault" }, ["ferro-capture status --json"]),
        new("permissions", "capture_permissions", "Check Windows capture, OCR, ffmpeg, and audio prerequisites.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture permissions --json"]),
        new("list-displays", "capture_list_displays", "List active Windows monitors with logical dimensions and DPI scale.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture list-displays --json"]),
        new("list-windows", "capture_list_windows", "List visible on-screen windows with HWND handles and DWM bounds.", "read_only", [], [], new Dictionary<string, string> { ["limit"] = "optional integer" }, ["ferro-capture list-windows --limit 15 --json"]),
        new("capture-region", "capture_region", "Capture a screen region to the local vault.", "local_write", [], [], new Dictionary<string, string> { ["region"] = "required x,y,w,h", ["out"] = "optional folder" }, ["ferro-capture capture-region --region 100,100,640,480 --json"]),
        new("capture-window", "capture_window", "Capture a window by HWND handle.", "local_write", [], [], new Dictionary<string, string> { ["window_id"] = "optional integer handle", ["out"] = "optional directory" }, ["ferro-capture capture-window --window_id 42 --json"]),
        new("capture-display", "capture_display", "Capture the primary display to the local vault.", "local_write", [], [], new Dictionary<string, string> { ["out"] = "optional directory" }, ["ferro-capture capture-display --json"]),
        new("record-start", "record_start", "Start segmented WGC/ffmpeg recording through MCP (mic requires allow_av).", "av_capture", [], ["allow_av (only when mic=true)"], new Dictionary<string, string> { ["fps"] = "optional integer", ["codec"] = "optional h264|hevc", ["mic"] = "optional bool", ["system_audio"] = "optional bool" }, ["ferro-capture record-start --fps 60 --codec h264 --json"]),
        new("record-stop", "record_stop", "Stop active recording session and merge segments into MP4.", "local_write", [], [], new Dictionary<string, string>(), ["ferro-capture record-stop --json"]),
        new("record-status", "record_status", "Inspect active recording, pause state, and rolling replay buffer.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture record-status --json"]),
        new("replay-save", "replay_save", "Save rolling replay ring buffer segments to MP4.", "local_write", [], [], new Dictionary<string, string> { ["out"] = "optional directory" }, ["ferro-capture replay-save --json"]),
        new("scroll-stitch", "scroll_stitch", "Stitch sequential scrolling frames into a single image.", "local_write", [], [], new Dictionary<string, string> { ["paths"] = "required comma-separated image paths", ["out"] = "optional output path", ["direction"] = "optional vertical|horizontal" }, ["ferro-capture scroll-stitch --paths a.png,b.png --json"]),
        new("studio-export", "studio_export", "Export an image with optional PII redaction.", "local_write", [], [], new Dictionary<string, string> { ["path"] = "required input image path", ["out"] = "optional output path", ["format"] = "optional png|jpeg|webp|bmp", ["scale"] = "optional 1|2" }, ["ferro-capture studio-export --path in.png --format png --json"]),
        new("video-silence-trim", "video_silence_trim", "Trim silent pauses from a video file via ffmpeg.", "local_write", [], [], new Dictionary<string, string> { ["path"] = "required input video path", ["out"] = "optional output mp4 path", ["threshold_db"] = "optional dBFS threshold" }, ["ferro-capture video-silence-trim --path in.mp4 --json"]),
        new("video-reframe", "video_reframe", "Compute cursor-aware 9:16, 1:1, 4:5, or 16:9 reframe crop rect.", "read_only", [], [], new Dictionary<string, string> { ["width"] = "source width", ["height"] = "source height", ["aspect"] = "9:16|1:1|4:5|16:9" }, ["ferro-capture video-reframe --width 3840 --height 2160 --aspect 9:16 --json"]),
        new("vault-sessions", "vault_sessions", "Group local vault captures into app-based Smart Sessions.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture vault-sessions --json"]),
        new("vault-diff", "vault_diff", "Compute OCR and metadata diff between two vault entries.", "read_only", [], [], new Dictionary<string, string> { ["left"] = "left entry id", ["right"] = "right entry id" }, ["ferro-capture vault-diff --left id1 --right id2 --json"]),
        new("ai-build-pipeline", "ai_build_pipeline", "Build a conflict-free automation pipeline from plain English.", "read_only", [], [], new Dictionary<string, string> { ["prompt"] = "plain-English workflow description" }, ["ferro-capture ai-build-pipeline --prompt \"capture window redact secrets upload google drive\" --json"]),
        new("ocr-extract", "ocr_extract", "Run offline Windows.Media.Ocr (tesseract fallback) on an image file.", "read_only", [], [], new Dictionary<string, string> { ["path"] = "required image path" }, ["ferro-capture ocr-extract --path shot.png --json"]),
        new("qr-decode", "qr_decode", "Decode QR codes and barcodes offline using zbarimg.", "read_only", [], [], new Dictionary<string, string> { ["path"] = "required image path" }, ["ferro-capture qr-decode --path code.png --json"]),
        new("redact-scan-pii", "redact_scan_pii", "Detect and mask API keys, tokens, emails, and IPv4 addresses locally.", "read_only", [], [], new Dictionary<string, string> { ["text"] = "required string" }, ["ferro-capture redact-scan-pii --text sample --json"]),
        new("vault-search", "vault_search", "Search local vault index entries by filename, app, OCR text, or tag.", "read_only", [], [], new Dictionary<string, string> { ["query"] = "optional string", ["type"] = "optional image|video|gif|ocr", ["provider"] = "optional provider id" }, ["ferro-capture vault-search --json"]),
        new("vault-get", "vault_get", "Fetch one capture by ID or a redacted brief by sources. MCP reads only the shared selection.", "read_only", [], [], new Dictionary<string, string> { ["id"] = "single capture ID when sources is omitted", ["sources"] = "ordered array of id and revision pairs for a redacted brief" }, ["ferro-capture vault-get --id id1 --json"]),
        new("vault-tag", "vault_tag", "Attach comma-separated tags to a local vault entry.", "local_write", [], [], new Dictionary<string, string> { ["id"] = "required entry id", ["tags"] = "required csv tags" }, ["ferro-capture vault-tag --id id1 --tags docs,win --json"]),
        new("vault-delete", "vault_delete", "Remove a local vault entry from vault-index.json.", "local_write", [], [], new Dictionary<string, string> { ["id"] = "required entry id" }, ["ferro-capture vault-delete --id id1 --json"]),
        new("storage-list-providers", "storage_list_providers", "List @ferro/storage@1 providers with Windows availability status.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture storage-list-providers --json"]),
        new("storage-upload", "storage_upload", "Upload a vault entry via configured provider (requires allow_upload policy).", "network_upload", [], ["allow_upload"], new Dictionary<string, string> { ["provider"] = "required provider id", ["id"] = "required entry id" }, ["ferro-capture --allow-upload storage-upload --provider google-drive --id id1 --json"]),
        new("storage-queue-status", "storage_queue_status", "Inspect pending offline DLQ upload count and recent receipts.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture storage-queue-status --json"]),
        new("storage-retry-dlq", "storage_retry_dlq", "Retry queued offline uploads (requires allow_upload policy).", "network_upload", [], ["allow_upload"], new Dictionary<string, string>(), ["ferro-capture --allow-upload storage-retry-dlq --json"]),
        new("pipeline-list", "pipeline_list", "List persisted automation pipelines from pipelines.json.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture pipeline-list --json"]),
        new("pipeline-run", "pipeline_run", "Not available on Windows yet. Run pipelines from the FerroCapture app.", "local_write", [], [], new Dictionary<string, string> { ["id"] = "required pipeline id" }, ["ferro-capture pipeline-run --id p1 --json"]),
        new("hotkeys-list", "hotkeys_list", "List all 25 global hotkey bindings and conflict status.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture hotkeys-list --json"]),
        new("hotkeys-set", "hotkeys_set", "Update and persist a global shortcut binding in hotkeys.json.", "local_write", [], [], new Dictionary<string, string> { ["action"] = "required action id", ["shortcut"] = "required combo" }, ["ferro-capture hotkeys-set --action capture_region_image --shortcut Alt+Win+4 --json"]),
        new("hotkeys-preset", "hotkeys_preset", "Switch and persist keymap preset (ferro|macos|cleanshot|sharex).", "local_write", [], [], new Dictionary<string, string> { ["preset"] = "required preset id" }, ["ferro-capture hotkeys-preset --preset cleanshot --json"]),
        new("ai-analyze", "ai_analyze", "Analyze text deterministically offline with PII redaction.", "read_only", [], [], new Dictionary<string, string> { ["mode"] = "bug-report|stacktrace-pack|design-xray", ["sources"] = "ordered array of id and revision pairs instead of text", ["text"] = "text unless sources supplied" }, ["ferro-capture ai-analyze --mode stacktrace-pack --text err --json"]),
        new("settings-get", "settings_get", "Return persisted Windows app settings (all or single --key).", "read_only", [], [], new Dictionary<string, string> { ["key"] = "optional setting key" }, ["ferro-capture settings-get --json"]),
        new("settings-set", "settings_set", "Update and persist a Windows app setting in settings.json.", "local_write", [], [], new Dictionary<string, string> { ["key"] = "required setting key", ["value"] = "required value" }, ["ferro-capture settings-set --key quickShelfAutoDismissSeconds --value 10 --json"]),
        new("capture-wait-for-change", "capture_wait_for_change", "Compare two BMP images and report whether the change reached the threshold. Watching the screen is not available on Windows yet.", "read_only", [], [], new Dictionary<string, string> { ["left"] = "required baseline BMP path", ["right"] = "required new BMP path", ["threshold"] = "optional diff percent (default 1)" }, ["ferro-capture capture-wait-for-change --left a.bmp --right b.bmp --json"]),
        new("capture-assert-visual", "capture_assert_visual", "Assert two BMP images match within max pixel diff percent.", "read_only", [], [], new Dictionary<string, string> { ["baseline"] = "baseline BMP path", ["path"] = "actual BMP path", ["max_diff_percent"] = "optional max diff percent" }, ["ferro-capture capture-assert-visual --baseline a.bmp --path b.bmp --json"]),
        new("capture-annotate", "capture_annotate", "Draw a rectangle annotation onto a BMP image and save output.", "local_write", [], [], new Dictionary<string, string> { ["path"] = "input BMP path", ["out"] = "output BMP path", ["x"] = "rect x", ["y"] = "rect y", ["width"] = "rect width", ["height"] = "rect height" }, ["ferro-capture capture-annotate --path in.bmp --out out.bmp --x 10 --y 10 --width 80 --height 40 --json"]),
        new("vault-semantic-search", "vault_semantic_search", "Search vault entries with offline synonym expansion and relevance scoring.", "read_only", [], [], new Dictionary<string, string> { ["query"] = "search text", ["limit"] = "optional max results" }, ["ferro-capture vault-semantic-search --query error --json"]),
        new("vault-dedupe", "vault_dedupe", "Cluster near-duplicate BMP vault captures using 64-bit dHash.", "read_only", [], [], new Dictionary<string, string> { ["max_distance"] = "optional Hamming distance (default 6)" }, ["ferro-capture vault-dedupe --json"]),
        new("vault-retention", "vault_retention", "Plan or execute age-based vault cleanup (dry-run by default).", "local_write", [], [], new Dictionary<string, string> { ["max_age_days"] = "optional max age (default 30)", ["uploaded_only"] = "optional bool (default true; Windows does not record uploads yet)", ["apply"] = "optional bool, true deletes (default false)" }, ["ferro-capture vault-retention --max_age_days 30 --json"]),
        new("replay-ask-ai", "replay_ask_ai", "Analyze trailing replay notes/transcript offline with PII redaction.", "read_only", [], [], new Dictionary<string, string> { ["prompt"] = "optional question", ["text"] = "optional OCR/transcript context" }, ["ferro-capture replay-ask-ai --prompt \"why did it fail?\" --json"]),
        new("sop-generate", "sop_generate", "Generate PII-scrubbed Markdown SOP, PR walkthrough, or bug ticket.", "read_only", [], [], new Dictionary<string, string> { ["format"] = "sop-guide|pr-walkthrough|bug-ticket", ["app"] = "optional app name", ["notes"] = "optional transcript/notes" }, ["ferro-capture sop-generate --format sop-guide --app FerroCapture --json"]),
    ];

    public static readonly IReadOnlyList<HelpWorkflowSpec> Workflows =
    [
        new("capture-and-redact", "Capture a region, run offline OCR, and redact secrets before sharing.", ["capture-region", "ocr-extract", "redact-scan-pii"]),
        new("record-and-save", "Record segmented MP4 video with pause/resume support.", ["record-start", "record-status", "record-stop"]),
        new("safe-upload-pipeline", "Verify available providers before uploading with explicit opt-in policy.", ["storage-list-providers", "--allow-upload storage-upload"]),
    ];

    public static RootHelpPayload BuildRootPayload() => new(
        SchemaVersion: 1,
        Tool: "ferro-capture",
        Version: Version,
        CoreBinary: "ferro-capture-core.exe",
        ExternalCompiler: "ferro (read-only Helms-AI/ferro)",
        Platform: "windows-x86_64",
        Capabilities: new Dictionary<string, bool>
        {
            ["offline_ocr"] = true,
            ["qr_decode"] = true,
            ["pii_scanner"] = true,
            ["screen_recording"] = true,
            ["segmented_pause_resume"] = true,
            ["rolling_replay"] = true,
            ["universal_hotkeys_25"] = true,
            ["live_privacy_rules"] = true,
            ["stdio_mcp"] = true,
            ["default_image_editor"] = true,
        },
        Commands: CommandSpecs,
        Workflows: Workflows);

    public static string RootHelpJson()
        => JsonSerializer.Serialize(BuildRootPayload(), new JsonSerializerOptions { WriteIndented = false });
}

public sealed class McpPolicyGuard
{
    public McpPolicyConfig Policy { get; }
    public AuditLogStore AuditLog { get; }

    public McpPolicyGuard(McpPolicyConfig policy, AuditLogStore auditLog)
    {
        Policy = policy;
        AuditLog = auditLog;
    }

    public CliErrorDetail? Check(string command, IReadOnlyDictionary<string, string> args)
    {
        var rawNormalized = command.Trim().ToLowerInvariant();
        var matchedSpec = WindowsAiNativeHelp.CommandSpecs.FirstOrDefault(s =>
            string.Equals(s.Command, rawNormalized, StringComparison.OrdinalIgnoreCase)
            || string.Equals(s.McpTool, rawNormalized, StringComparison.OrdinalIgnoreCase));
        var normalized = matchedSpec?.Command ?? rawNormalized.Replace('_', '-');

        if ((normalized is "storage-upload" or "storage-retry-dlq") && !Policy.AllowUpload)
        {
            return new CliErrorDetail(
                "POLICY_UPLOAD_DISABLED",
                "Cloud uploads are disabled for CLI/MCP by host policy (mcp-policy.json).",
                "Enable 'Allow MCP cloud uploads' in Settings > CLI/MCP or pass --allow-upload for interactive CLI runs.",
                $"ferro-capture {normalized} --help --json");
        }

        var wantsAv = normalized == "record-start" && (IsTruthy(args, "mic") || IsTruthy(args, "camera") || IsTruthy(args, "webcam"));
        if (wantsAv && !Policy.AllowAv)
        {
            return new CliErrorDetail(
                "POLICY_AV_DISABLED",
                "Microphone and camera capture are disabled for CLI/MCP by host policy (mcp-policy.json).",
                "Enable 'Allow MCP mic & camera' in Settings > CLI/MCP or pass --allow-av for interactive CLI runs.",
                "ferro-capture record-start --help --json");
        }

        return null;
    }

    public void RecordAudit(string harness, string tool, string target, string status, bool isWarning)
    {
        var safeTarget = Policy.AutoRedactPii ? PiiScanner.Scan(target).RedactedText : target;
        AuditLog.Append(new AuditLogEntry
        {
            TimeLabel = DateTime.Now.ToString("HH:mm:ss"),
            Harness = harness,
            Tool = tool,
            Target = safeTarget,
            Status = status,
            IsWarning = isWarning,
        });
    }

    private static bool IsTruthy(IReadOnlyDictionary<string, string> args, string key)
    {
        if (!args.TryGetValue(key, out var raw)) return false;
        var v = raw.Trim().ToLowerInvariant();
        return v is "true" or "1" or "yes";
    }
}

public sealed class WindowsCliDispatcher
{
    private readonly WindowsSettingsStore _settingsStore;
    private readonly McpPolicyStore _policyStore;
    private readonly VaultIndexStore _vaultStore;
    private readonly PipelineStore _pipelineStore;
    private readonly HotkeysStore _hotkeysStore;
    private readonly AuditLogStore _auditStore;
    private readonly StorageProviderClient _storageClient;
    private readonly IWindowsCaptureEngine? _captureEngine;

    public WindowsCliDispatcher(
        string? stateDirectory = null,
        IWindowsCaptureEngine? captureEngine = null,
        StorageProviderClient? storageClient = null)
    {
        _settingsStore = new WindowsSettingsStore(stateDirectory);
        _policyStore = new McpPolicyStore(stateDirectory);
        _vaultStore = new VaultIndexStore(stateDirectory);
        _pipelineStore = new PipelineStore(stateDirectory);
        _hotkeysStore = new HotkeysStore(stateDirectory);
        _auditStore = new AuditLogStore(stateDirectory);
        _storageClient = storageClient ?? new StorageProviderClient();
        _captureEngine = captureEngine;
    }

    public async Task<CliEnvelope> DispatchAsync(
        string command,
        IReadOnlyDictionary<string, string> args,
        string harness = "CLI",
        bool allowUploadOverride = false,
        bool allowAvOverride = false,
        bool disableRedaction = false,
        CancellationToken ct = default)
    {
        var rawNormalized = command.Trim().ToLowerInvariant();
        var matchedSpec = WindowsAiNativeHelp.CommandSpecs.FirstOrDefault(s =>
            string.Equals(s.Command, rawNormalized, StringComparison.OrdinalIgnoreCase)
            || string.Equals(s.McpTool, rawNormalized, StringComparison.OrdinalIgnoreCase));
        var normalized = matchedSpec?.Command ?? rawNormalized.Replace('_', '-');

        var loadedPolicy = _policyStore.Load();
        var effectivePolicy = loadedPolicy with
        {
            AllowUpload = loadedPolicy.AllowUpload || allowUploadOverride,
            AllowAv = loadedPolicy.AllowAv || allowAvOverride,
            AutoRedactPii = loadedPolicy.AutoRedactPii && !disableRedaction,
        };
        var guard = new McpPolicyGuard(effectivePolicy, _auditStore);

        var denied = guard.Check(normalized, args);
        if (denied is not null)
        {
            guard.RecordAudit(harness, normalized, denied.Code, "denied", isWarning: true);
            return CliEnvelope.Failure(normalized, denied);
        }

        bool agent = harness == "MCP";
        if (agent && normalized is "vault-delete" or "vault-tag" or "vault-retention" or "vault-dedupe" or "storage-upload")
        {
            guard.RecordAudit(harness, normalized, "", "denied", isWarning: true);
            return CliEnvelope.Failure(normalized, new CliErrorDetail("REVIEW_REQUIRED", "Review this operation in Vault.", "Open Vault."));
        }

        if (matchedSpec is not null && UnsupportedArgument(matchedSpec, args) is { } unsupported)
        {
            return CliEnvelope.Failure(normalized, unsupported);
        }

        try
        {
            if (normalized == "status" && args.GetValueOrDefault("scope") == "vault")
            {
                int count = _vaultStore.Granted().Count;
                return CliEnvelope.Success(normalized, new
                {
                    vaultIdentity = _vaultStore.VaultIdentity, sourceCount = count, access = count == 0 ? "none" : "selection",
                });
            }
            if (normalized == "vault-get" || (normalized == "ai-analyze" && args.ContainsKey("sources"))
                || (agent && normalized.StartsWith("vault-",StringComparison.Ordinal)))
            {
                if (agent || args.ContainsKey("sources"))
                {
                    var current = agent ? _vaultStore.Granted() : _vaultStore.Load();
                    if (current.Count == 0)
                        return CliEnvelope.Failure(normalized, new CliErrorDetail("VAULT_ACCESS_REQUIRED","No active Vault selection.","Review a brief and enable MCP access."));
                    guard.RecordAudit(harness,normalized,"selection","read",isWarning:false);
                    if (normalized is "vault-get" or "ai-analyze")
                    {
                        var selected = args.TryGetValue("sources", out var raw)
                            ? VaultWorkspace.Resolve(current,JsonSerializer.Deserialize<VaultSource[]>(raw,AtomicJsonFile.SerializerOptions))
                            : current.Where(e=>e.Id == args.GetValueOrDefault("id")).ToArray();
                        var brief = VaultWorkspace.Brief(selected);
                        if (normalized == "vault-get") return CliEnvelope.Success(normalized,brief);
                        args = new Dictionary<string,string>(args) { ["text"] = brief.Markdown };
                    }
                    else
                    {
                        var reviewed = current.Select(VaultWorkspace.Reviewed).ToArray();
                        if (normalized == "vault-sessions")
                        {
                            var groups = VaultWorkspace.Sessions(reviewed);
                            return CliEnvelope.Success(normalized,new {sessionCount=groups.Length,sessions=groups});
                        }
                        if (normalized == "vault-diff")
                        {
                            var left = reviewed.SingleOrDefault(e=>e.Id == args.GetValueOrDefault("left"));
                            var right = reviewed.SingleOrDefault(e=>e.Id == args.GetValueOrDefault("right"));
                            if (left is null || right is null || left.Id == right.Id)
                                throw new InvalidOperationException("Select two distinct shared captures.");
                            return CliEnvelope.Success(normalized,new {leftId=left.Id,rightId=right.Id,ocrChanged=left.OcrText != right.OcrText,left=left.OcrText,right=right.OcrText});
                        }
                        if (normalized is not ("vault-search" or "vault-semantic-search"))
                            throw new InvalidOperationException("Operation unavailable for this selection.");
                        string query = args.GetValueOrDefault("query") ?? "";
                        var kind = args.GetValueOrDefault("type");
                        var matches = reviewed.Where(e=>kind is null or "all" || e.Kind == kind)
                            .Where(e=>string.IsNullOrWhiteSpace(query) || VaultWorkspace.Match(e,query).Length>0)
                            .Select(e=>new VaultMatch(e.Id,e.Revision,e.Kind,e.CreatedAtIso,e.DisplayTitle,
                                string.IsNullOrWhiteSpace(query) ? (e.OcrText ?? "")[..Math.Min(160,e.OcrText?.Length ?? 0)] : VaultWorkspace.Match(e,query)))
                            .ToArray();
                        return normalized=="vault-search"
                            ? CliEnvelope.Success(normalized,new { count=matches.Length,entries=matches })
                            : CliEnvelope.Success(normalized,new { count=matches.Length,hits=matches });
                    }
                }
            }
            switch (normalized)
            {
                case "status":
                {
                    var entries = agent ? _vaultStore.Granted() : _vaultStore.Load();
                    var payload = new
                    {
                        version = WindowsAiNativeHelp.Version,
                        platform = "windows-x86_64",
                        vaultCount = entries.Count,
                        commandCount = WindowsAiNativeHelp.CommandSpecs.Count,
                        hotkeyCount = _hotkeysStore.BuildHost().Bindings.Count,
                        isRecording = _captureEngine?.IsRecording ?? false,
                        isRecordingPaused = _captureEngine?.IsRecordingPaused ?? false,
                        isRollingReplayActive = _captureEngine?.IsRollingReplayActive ?? false,
                        replayBufferSeconds = _captureEngine?.ReplayBufferSeconds ?? _settingsStore.Load().ReplaySeconds,
                        policy = effectivePolicy,
                    };
                    return CliEnvelope.Success(normalized, payload);
                }
                case "permissions":
                {
                    var wgc = WgcMediaFoundationProbe.Probe();
                    return CliEnvelope.Success(normalized, new
                    {
                        platform = OperatingSystem.IsWindows() ? "windows" : "non-windows",
                        isWindows = OperatingSystem.IsWindows(),
                        videoBackend = wgc.SelectedBackend,
                        wgcSupported = wgc.GraphicsCaptureSupported,
                        mediaFoundationAvailable = wgc.MediaFoundationAvailable,
                        ffmpegOnPath = IsCommandAvailable("ffmpeg"),
                        tesseractOnPath = IsCommandAvailable("tesseract"),
                        zbarimgOnPath = IsCommandAvailable("zbarimg"),
                    });
                }
                case "capture-wait-for-change":
                case "capture-assert-visual":
                {
                    var waiting = normalized == "capture-wait-for-change";
                    if (waiting && !args.ContainsKey("left") && !args.ContainsKey("right"))
                    {
                        return NotSupported(normalized, "Waiting for a change on screen is not available on Windows yet.", "Compare two images with --left and --right.");
                    }
                    var (leftName, rightName, limitName) = waiting ? ("left", "right", "threshold") : ("baseline", "path", "max_diff_percent");
                    if (!args.TryGetValue(leftName, out var leftPath) || !File.Exists(leftPath)) return MissingArg(normalized, leftName);
                    if (!args.TryGetValue(rightName, out var rightPath) || !File.Exists(rightPath)) return MissingArg(normalized, rightName);
                    var maxDiff = 1.0;
                    if (args.TryGetValue(limitName, out var md)
                        && !double.TryParse(md, System.Globalization.CultureInfo.InvariantCulture, out maxDiff))
                    {
                        return InvalidArg(normalized, $"{limitName} must be a number.", "Example: 0.5");
                    }
                    var left = BmpPixelCodec.DecodeToGray(await File.ReadAllBytesAsync(leftPath, ct));
                    var right = BmpPixelCodec.DecodeToGray(await File.ReadAllBytesAsync(rightPath, ct));
                    var diff = VisualDiffEngine.Compare(left, right, maxDiffPercent: maxDiff);
                    return CliEnvelope.Success(normalized, new
                    {
                        changed = diff.ChangedPixels > 0,
                        diffPercent = diff.DiffPercent,
                        changedPixels = diff.ChangedPixels,
                        totalPixels = diff.TotalPixels,
                        passed = waiting ? diff.DiffPercent >= maxDiff : diff.Passed,
                    });
                }
                case "capture-annotate":
                {
                    if (!args.TryGetValue("path", out var inPath) || !File.Exists(inPath)) return MissingArg(normalized, "path");
                    var outPath = args.TryGetValue("out", out var op) && !string.IsNullOrWhiteSpace(op) ? op : inPath;
                    var x = args.TryGetValue("x", out var xs) && int.TryParse(xs, out var xi) ? xi : 0;
                    var y = args.TryGetValue("y", out var ys) && int.TryParse(ys, out var yi) ? yi : 0;
                    var w = args.TryGetValue("width", out var ws) && int.TryParse(ws, out var wi) ? wi : 32;
                    var h = args.TryGetValue("height", out var hs) && int.TryParse(hs, out var hi) ? hi : 32;
                    var src = await File.ReadAllBytesAsync(inPath, ct);
                    var annotated = BmpPixelCodec.DrawAnnotationRect(src, x, y, w, h, 220, 38, 38);
                    await File.WriteAllBytesAsync(outPath, annotated, ct);
                    return CliEnvelope.Success(normalized, new { path = outPath, byteCount = annotated.LongLength });
                }
                case "vault-semantic-search":
                {
                    args.TryGetValue("query", out var q);
                    var limit = args.TryGetValue("limit", out var ls) && int.TryParse(ls, out var li) ? li : 20;
                    var hits = SemanticVaultSearcher.Search(q ?? string.Empty, _vaultStore.Load(), limit);
                    return CliEnvelope.Success(normalized, new { count = hits.Count, hits });
                }
                case "vault-dedupe":
                {
                    var maxDist = args.TryGetValue("max_distance", out var md) && int.TryParse(md, out var mi) ? mi : 6;
                    var hashes = new List<(string Id, ulong Hash)>();
                    foreach (var entry in _vaultStore.Load())
                    {
                        if (!File.Exists(entry.FilePath) || !entry.FilePath.EndsWith(".bmp", StringComparison.OrdinalIgnoreCase)) continue;
                        try
                        {
                            var gray = BmpPixelCodec.DecodeToGray(await File.ReadAllBytesAsync(entry.FilePath, ct));
                            hashes.Add((entry.Id, PerceptualHash.ComputeDHash(gray)));
                        }
                        catch
                        {
                            // Skip unreadable images during dedupe scan.
                        }
                    }
                    var clusters = PerceptualHash.FindNearDuplicates(hashes, maxDist);
                    return CliEnvelope.Success(normalized, new { scanned = hashes.Count, clusterCount = clusters.Count, clusters });
                }
                case "vault-retention":
                {
                    var maxAge = args.TryGetValue("max_age_days", out var ma) && int.TryParse(ma, out var mi) ? mi : 30;
                    var uploadedOnly = !args.TryGetValue("uploaded_only", out var only) || only != "false";
                    var dryRun = !args.TryGetValue("apply", out var apply) || apply != "true";
                    var plan = RetentionPlanner.Plan(
                        _vaultStore.Load(),
                        new HashSet<string>(StringComparer.Ordinal),
                        DateTimeOffset.UtcNow,
                        new RetentionPolicy(MaxAgeDays: maxAge, OnlyUploaded: uploadedOnly));
                    var deleted = RetentionPlanner.Execute(plan, dryRun, _vaultStore);
                    return CliEnvelope.Success(normalized, new
                    {
                        dryRun,
                        maxAgeDays = maxAge,
                        uploadedOnly,
                        note = uploadedOnly ? "Windows does not record uploads yet, so nothing counts as uploaded. Use uploaded_only=false to include every capture." : null,
                        keepCount = plan.Keep.Count,
                        removeCount = plan.Remove.Count,
                        reclaimBytes = plan.ReclaimBytes,
                        deletedCount = deleted,
                    });
                }
                case "replay-ask-ai":
                {
                    args.TryGetValue("prompt", out var prompt);
                    args.TryGetValue("text", out var rawCtx);
                    var scrubbed = PiiScanner.Scan(rawCtx ?? string.Empty);
                    return CliEnvelope.Success(normalized, new
                    {
                        offline = true,
                        prompt = string.IsNullOrWhiteSpace(prompt) ? "What just happened and why did it fail?" : prompt,
                        redactedFindingCount = scrubbed.Findings.Count,
                        summary = scrubbed.RedactedText.Length == 0
                            ? "No trailing replay OCR context provided."
                            : $"Analyzed {scrubbed.RedactedText.Length} chars offline ({scrubbed.Findings.Count} sensitive items scrubbed).",
                        contextPreview = scrubbed.RedactedText,
                    });
                }
                case "sop-generate":
                {
                    args.TryGetValue("format", out var fmt);
                    args.TryGetValue("app", out var app);
                    args.TryGetValue("notes", out var txt);
                    var doc = WorkflowDocumentGenerator.Generate(fmt ?? "sop-guide", app ?? "FerroCapture", txt);
                    return CliEnvelope.Success(normalized, doc);
                }
                case "settings-get":
                    return HandleSettingsGet(normalized, args);
                case "settings-set":
                    return HandleSettingsSet(normalized, args, guard, harness);
                case "storage-list-providers":
                {
                    var providers = StorageProviderCatalog.ForWindows().Select(p => new
                    {
                        id = p.Id,
                        displayName = p.DisplayName,
                        authKind = p.AuthKind.ToString(),
                        supportsShareLink = p.SupportsShareLink,
                        availability = _storageClient.Availability(p.Id) == StorageProviderAvailability.Available
                            ? "available"
                            : "coming_soon",
                        connected = _storageClient.HasStoredToken(p.Id),
                    }).ToArray();
                    return CliEnvelope.Success(normalized, new { providers });
                }
                case "storage-queue-status":
                    return CliEnvelope.Success(normalized, new
                    {
                        deadLetterCount = _storageClient.DeadLetterQueue.Count,
                        receiptCount = _storageClient.Receipts.Count,
                        recentReceipts = _storageClient.Receipts.TakeLast(10).ToArray(),
                    });
                case "storage-retry-dlq":
                {
                    var retried = _storageClient.RetryDeadLetterQueue(isOnline: true);
                    guard.RecordAudit(harness, normalized, $"retried={retried.Count}", "ok", isWarning: false);
                    return CliEnvelope.Success(normalized, new { retriedCount = retried.Count, receipts = retried });
                }
                case "storage-upload":
                {
                    if (!args.TryGetValue("provider", out var providerId) || string.IsNullOrWhiteSpace(providerId))
                    {
                        return MissingArg(normalized, "provider");
                    }
                    if (!args.TryGetValue("id", out var entryId) || string.IsNullOrWhiteSpace(entryId))
                    {
                        return MissingArg(normalized, "id");
                    }
                    var entry = _vaultStore.Load().FirstOrDefault(e => string.Equals(e.Id, entryId, StringComparison.Ordinal));
                    if (entry is null || !File.Exists(entry.FilePath))
                    {
                        return CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", $"Vault entry '{entryId}' not found on disk.", "Run ferro-capture vault-search --json."));
                    }
                    var bytes = await File.ReadAllBytesAsync(entry.FilePath, ct);
                    var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes)).ToLowerInvariant();
                    var receipt = await _storageClient.UploadFileAsync(
                        new UploadEnvelope(Guid.NewGuid().ToString("N")[..12], entry.Id, providerId, entry.FileName, hash, bytes.LongLength),
                        bytes,
                        isOnline: true,
                        ct: ct);
                    guard.RecordAudit(harness, normalized, $"{providerId}:{entry.FileName}", "ok", isWarning: false);
                    return CliEnvelope.Success(normalized, receipt);
                }
                case "vault-search":
                {
                    args.TryGetValue("query", out var q);
                    args.TryGetValue("type", out var t);
                    args.TryGetValue("provider", out var p);
                    var items = _vaultStore.Search(q, t, p);
                    return CliEnvelope.Success(normalized, new { count = items.Count, entries = items });
                }
                case "vault-get":
                {
                    if (!args.TryGetValue("id", out var id) || string.IsNullOrWhiteSpace(id)) return MissingArg(normalized, "id");
                    var entry = _vaultStore.Load().FirstOrDefault(e => string.Equals(e.Id, id, StringComparison.Ordinal));
                    return entry is null
                        ? CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", $"Vault entry '{id}' not found.", "Run vault-search --json."))
                        : CliEnvelope.Success(normalized, entry);
                }
                case "vault-tag":
                {
                    if (!args.TryGetValue("id", out var id) || string.IsNullOrWhiteSpace(id)) return MissingArg(normalized, "id");
                    if (!args.TryGetValue("tags", out var rawTags)) return MissingArg(normalized, "tags");
                    var entry = _vaultStore.Load().FirstOrDefault(e => string.Equals(e.Id, id, StringComparison.Ordinal));
                    if (entry is null) return CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", $"Vault entry '{id}' not found.", "Run vault-search --json."));
                    var tags = rawTags.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                        .Concat(entry.Tags)
                        .Distinct(StringComparer.OrdinalIgnoreCase)
                        .ToArray();
                    var updated = _vaultStore.Upsert(entry with { Tags = tags }, requireExisting:true);
                    return CliEnvelope.Success(normalized, updated);
                }
                case "vault-delete":
                {
                    if (!args.TryGetValue("id", out var id) || string.IsNullOrWhiteSpace(id)) return MissingArg(normalized, "id");
                    var removed = _vaultStore.Delete(id);
                    return removed
                        ? CliEnvelope.Success(normalized, new { deleted = true, id })
                        : CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", $"Vault entry '{id}' not found.", "Run vault-search --json."));
                }
                case "vault-sessions":
                {
                    var groups = VaultWorkspace.Sessions(_vaultStore.Load());
                    return CliEnvelope.Success(normalized, new { sessionCount = groups.Length, sessions = groups });
                }
                case "vault-diff":
                {
                    if (!args.TryGetValue("left", out var leftId) || string.IsNullOrWhiteSpace(leftId)) return MissingArg(normalized, "left");
                    if (!args.TryGetValue("right", out var rightId) || string.IsNullOrWhiteSpace(rightId)) return MissingArg(normalized, "right");
                    var all = _vaultStore.Load();
                    var left = all.FirstOrDefault(e => string.Equals(e.Id, leftId, StringComparison.Ordinal));
                    var right = all.FirstOrDefault(e => string.Equals(e.Id, rightId, StringComparison.Ordinal));
                    if (left is null || right is null) return CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", "One or both vault entries were not found.", "Run vault-search --json."));
                    return CliEnvelope.Success(normalized, new
                    {
                        leftId = left.Id,
                        rightId = right.Id,
                        sizeDeltaBytes = right.ByteCount - left.ByteCount,
                        widthDelta = right.Width - left.Width,
                        heightDelta = right.Height - left.Height,
                        ocrChanged = !string.Equals(left.OcrText ?? string.Empty, right.OcrText ?? string.Empty, StringComparison.Ordinal),
                    });
                }
                case "pipeline-list":
                    return CliEnvelope.Success(normalized, new { pipelines = _pipelineStore.Load() });
                case "pipeline-run":
                {
                    if (!args.TryGetValue("id", out var pid) || string.IsNullOrWhiteSpace(pid)) return MissingArg(normalized, "id");
                    var pipeline = _pipelineStore.Load().FirstOrDefault(p => string.Equals(p.Id, pid, StringComparison.Ordinal));
                    if (pipeline is null) return CliEnvelope.Failure(normalized, new CliErrorDetail("NOT_FOUND", $"Pipeline '{pid}' not found.", "Run pipeline-list --json."));
                    return NotSupported(normalized, $"Running pipeline '{pipeline.Name}' from the command line is not available on Windows yet.", "Run each step as its own command.");
                }
                case "ai-build-pipeline":
                {
                    args.TryGetValue("prompt", out var prompt);
                    var built = BuildPipelineFromPrompt(prompt ?? string.Empty);
                    return CliEnvelope.Success(normalized, built);
                }
                case "ai-analyze":
                {
                    args.TryGetValue("mode", out var mode);
                    args.TryGetValue("text", out var rawText);
                    var scanned = PiiScanner.Scan(rawText ?? string.Empty);
                    return CliEnvelope.Success(normalized, new
                    {
                        mode = string.IsNullOrWhiteSpace(mode) ? "stacktrace-pack" : mode,
                        offline = true,
                        findingCount = scanned.Findings.Count,
                        summary = $"Analyzed {scanned.RedactedText.Length} chars offline ({scanned.Findings.Count} sensitive items redacted).",
                        redactedText = scanned.RedactedText,
                    });
                }
                case "hotkeys-list":
                {
                    var host = _hotkeysStore.BuildHost();
                    var bindings = host.Bindings.Select(b => new
                    {
                        action = b.ActionId,
                        title = b.Title,
                        category = b.Category.ToString().ToLowerInvariant(),
                        shortcut = b.DisplayString,
                    }).ToArray();
                    return CliEnvelope.Success(normalized, new
                    {
                        preset = host.Preset.ToString().ToLowerInvariant(),
                        count = bindings.Length,
                        conflicts = host.DetectConflicts(),
                        bindings,
                    });
                }
                case "hotkeys-set":
                {
                    if (!args.TryGetValue("action", out var actionId) || string.IsNullOrWhiteSpace(actionId)) return MissingArg(normalized, "action");
                    if (!args.TryGetValue("shortcut", out var shortcut) || string.IsNullOrWhiteSpace(shortcut)) return MissingArg(normalized, "shortcut");
                    var host = _hotkeysStore.BuildHost();
                    var binding = host.Bindings.FirstOrDefault(b => string.Equals(b.ActionId, actionId, StringComparison.OrdinalIgnoreCase));
                    if (binding is null) return CliEnvelope.Failure(normalized, new CliErrorDetail("UNKNOWN_ACTION", $"Unknown hotkey action '{actionId}'.", "Run hotkeys-list --json."));
                    var state = _hotkeysStore.Load();
                    var overrides = state.Overrides is not null
                        ? new Dictionary<string, string>(state.Overrides, StringComparer.OrdinalIgnoreCase)
                        : new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    overrides[binding.ActionId] = shortcut.Trim();
                    _hotkeysStore.Save(state with { Overrides = overrides });
                    return CliEnvelope.Success(normalized, new { action = binding.ActionId, shortcut = shortcut.Trim() });
                }
                case "hotkeys-preset":
                {
                    if (!args.TryGetValue("preset", out var presetRaw) || string.IsNullOrWhiteSpace(presetRaw)) return MissingArg(normalized, "preset");
                    var preset = HotkeysStore.ParsePreset(presetRaw);
                    _hotkeysStore.Save(new PersistedHotkeyState(preset.ToString().ToLowerInvariant(), new Dictionary<string, string>()));
                    var host = new HotkeyAndTrayHost(preset);
                    return CliEnvelope.Success(normalized, new { preset = preset.ToString().ToLowerInvariant(), count = host.Bindings.Count, conflicts = host.DetectConflicts() });
                }
                case "video-reframe":
                {
                    var w = args.TryGetValue("width", out var ws) && int.TryParse(ws, out var wi) ? Math.Max(1, wi) : 1920;
                    var h = args.TryGetValue("height", out var hs) && int.TryParse(hs, out var hi) ? Math.Max(1, hi) : 1080;
                    var aspect = args.TryGetValue("aspect", out var asp) && !string.IsNullOrWhiteSpace(asp) ? asp.Trim() : "9:16";
                    var (cropW, cropH) = ComputeReframeSize(w, h, aspect);
                    var cropX = (w - cropW) / 2;
                    var cropY = (h - cropH) / 2;
                    return CliEnvelope.Success(normalized, new { aspect, x = cropX, y = cropY, width = cropW, height = cropH });
                }
                case "scroll-stitch":
                    return CliEnvelope.Failure(normalized, new CliErrorDetail("PLATFORM_BACKEND_REQUIRED", "Scrolling image stitching requires a Windows graphics session or ImageSharp/ffmpeg backend.", "Use Capture Hub > Scrolling 2D Capture on Windows 10/11."));
                case "studio-export":
                    return CliEnvelope.Failure(normalized, new CliErrorDetail("PLATFORM_BACKEND_REQUIRED", "Studio rendering export requires the Windows WinUI 3 host session.", "Open the image in Image Studio on Windows 10/11."));
                case "video-silence-trim":
                    return CliEnvelope.Failure(normalized, new CliErrorDetail("PLATFORM_BACKEND_REQUIRED", "Silence trimming requires ffmpeg audio analysis on the target host.", "Ensure ffmpeg is installed on PATH and retry."));
                case "redact-scan-pii":
                {
                    args.TryGetValue("text", out var raw);
                    var result = PiiScanner.Scan(raw ?? string.Empty);
                    return CliEnvelope.Success(normalized, new
                    {
                        redactedText = result.RedactedText,
                        findingCount = result.Findings.Count,
                        findings = result.Findings,
                    });
                }
                case "record-status":
                    return CliEnvelope.Success(normalized, new
                    {
                        isRecording = _captureEngine?.IsRecording ?? false,
                        isPaused = _captureEngine?.IsRecordingPaused ?? false,
                        isRollingReplayActive = _captureEngine?.IsRollingReplayActive ?? false,
                        replayBufferSeconds = _captureEngine?.ReplayBufferSeconds ?? _settingsStore.Load().ReplaySeconds,
                    });
                case "record-start":
                {
                    if (harness == "CLI")
                    {
                        return CliEnvelope.Failure(normalized, new CliErrorDetail(
                            "RECORDING_NEEDS_SESSION",
                            "A typed command ends at once, so on Windows it cannot keep a recording running.",
                            "Use record_start through the MCP server, or record from the FerroCapture app."));
                    }
                    EnsureEngine();
                    var settings = _settingsStore.Load();
                    var fps = args.TryGetValue("fps", out var fs) && int.TryParse(fs, out var fi) ? fi : 60;
                    var codec = args.TryGetValue("codec", out var cs) && string.Equals(cs, "hevc", StringComparison.OrdinalIgnoreCase)
                        ? WindowsVideoCodec.Hevc
                        : WindowsVideoCodec.H264;
                    var mic = args.TryGetValue("mic", out var ms) && ms.Equals("true", StringComparison.OrdinalIgnoreCase);
                    await _captureEngine!.StartRecordingAsync(new WindowsRecordingConfig(
                        null, null, null, fps, codec,
                        SystemAudioWasapiLoopback: args.TryGetValue("system_audio", out var audio) ? audio == "true" : settings.SystemAudioOn,
                        MicrophoneWasapi: mic,
                        ReplayBufferSeconds: settings.ReplaySeconds), ct);
                    return CliEnvelope.Success(normalized, new { recording = true, fps, codec = codec.ToString().ToLowerInvariant(), mic });
                }
                case "record-stop":
                {
                    EnsureEngine();
                    var summary = await _captureEngine!.StopRecordingAsync(ct);
                    return IndexedClip(normalized, summary);
                }
                case "list-displays":
                    EnsureEngine();
                    return CliEnvelope.Success(normalized, new { displays = await _captureEngine!.ListDisplaysAsync(ct) });
                case "list-windows":
                    EnsureEngine();
                    return CliEnvelope.Success(normalized, new { windows = (await _captureEngine!.ListWindowsAsync(ct)).Take(args.TryGetValue("limit", out var lim) && int.TryParse(lim, out var max) ? max : int.MaxValue).ToArray() });
                case "capture-display":
                case "capture-region":
                case "capture-window":
                {
                    EnsureEngine();
                    WindowsCaptureRect? region = null;
                    long? hwnd = null;
                    if (normalized == "capture-region")
                    {
                        if (!args.TryGetValue("region", out var rawRegion)) return MissingArg(normalized, "region");
                        region = ParseRegion(rawRegion);
                        if (region is null) return InvalidArg(normalized, "region must be x,y,width,height in whole pixels.", "Example: 100,100,640,480");
                    }
                    else if (normalized == "capture-window")
                    {
                        if (!args.TryGetValue("window_id", out var rawWindow)) return MissingArg(normalized, "window_id");
                        if (!long.TryParse(rawWindow, out var handle) || handle == 0) return InvalidArg(normalized, "window_id must be a window handle.", "Run ferro-capture list-windows --json.");
                        hwnd = handle;
                    }
                    var outDir = args.TryGetValue("out", out var d) && !string.IsNullOrWhiteSpace(d)
                        ? d
                        : WindowsAppPaths.GetDefaultCapturesDirectory();
                    if (Path.HasExtension(outDir) && !Directory.Exists(outDir)) return InvalidArg(normalized, "On Windows, out must be a folder.", "The file name is chosen for you and returned in the reply.");
                    var settings = _settingsStore.Load();
                    var mode = normalized switch
                    {
                        "capture-region" => WindowsCaptureMode.Region,
                        "capture-window" => WindowsCaptureMode.Window,
                        _ => WindowsCaptureMode.Display,
                    };
                    var artifact = await _captureEngine!.CaptureAsync(new WindowsCaptureRequest(
                        mode,
                        outDir,
                        Region: region,
                        WindowHandle: hwnd,
                        CopyToClipboard: settings.AutoCopyToClipboard), ct);
                    guard.RecordAudit(harness, normalized, Path.GetFileName(artifact.FilePath), "ok", isWarning: false);
                    var entry = _vaultStore.Register(artifact);
                    return CliEnvelope.Success(normalized, new
                    {
                        entry.Id, entry.Revision, artifact.FilePath, artifact.Mode, artifact.Width,
                        artifact.Height, artifact.ByteCount, artifact.CreatedAtIso, artifact.ExtractedText,
                    });
                }
                case "ocr-extract":
                {
                    EnsureEngine();
                    if (!args.TryGetValue("path", out var imgPath) || string.IsNullOrWhiteSpace(imgPath))
                    {
                        return MissingArg(normalized, "path");
                    }
                    var text = await _captureEngine!.ExtractTextOfflineAsync(imgPath, ct);
                    var output = effectivePolicy.AutoRedactPii ? PiiScanner.Scan(text).RedactedText : text;
                    return CliEnvelope.Success(normalized, new { path = imgPath, text = output });
                }
                case "qr-decode":
                {
                    EnsureEngine();
                    if (!args.TryGetValue("path", out var qrPath) || string.IsNullOrWhiteSpace(qrPath))
                    {
                        return MissingArg(normalized, "path");
                    }
                    var codes = await _captureEngine!.DecodeQrCodesAsync(qrPath, ct);
                    return CliEnvelope.Success(normalized, new { path = qrPath, codes });
                }
                case "replay-save":
                {
                    EnsureEngine();
                    var outDir = args.TryGetValue("out", out var d) && !string.IsNullOrWhiteSpace(d)
                        ? d
                        : WindowsAppPaths.GetDefaultCapturesDirectory();
                    var summary = await _captureEngine!.SaveRollingReplayAsync(outDir, ct);
                    guard.RecordAudit(harness, normalized, Path.GetFileName(summary.FilePath), "ok", isWarning: false);
                    return IndexedClip(normalized, summary);
                }
                default:
                    return CliEnvelope.Failure(normalized, new CliErrorDetail(
                        "UNKNOWN_COMMAND",
                        $"Command '{normalized}' is not implemented or unknown.",
                        "Run ferro-capture help --json to list supported commands."));
            }
        }
        catch (Exception ex)
        {
            guard.RecordAudit(harness, normalized, ex.Message, "error", isWarning: true);
            return CliEnvelope.Failure(normalized, new CliErrorDetail(
                "EXECUTION_ERROR",
                ex.Message,
                "Check prerequisites and retry with --help --json."));
        }
    }

    /// <summary>Records a refusal made by the shared front end.</summary>
    public void AuditRefusal(string harness, string command, string target)
        => new McpPolicyGuard(_policyStore.Load(), _auditStore).RecordAudit(harness, command, target, "denied", isWarning: true);

    /// <summary>
    /// Names an argument that the shared definition accepts but this platform would ignore. Ignoring one can do the
    /// wrong thing without a message, such as recording the whole screen instead of a region.
    /// </summary>
    private static CliErrorDetail? UnsupportedArgument(HelpCommandSpec spec, IReadOnlyDictionary<string, string> args)
    {
        var name = args.Keys.FirstOrDefault(key =>
            !spec.ArgsSchema.ContainsKey(key)
            && !(spec.Command == "replay-ask-ai" && key == "text")
            && !(spec.Command == "record-start" && key == "camera" && args[key] == "false"));
        if (name is null) return null;
        var supported = spec.ArgsSchema.Count == 0 ? "no arguments" : string.Join(", ", spec.ArgsSchema.Keys);
        return new CliErrorDetail(
            "UNSUPPORTED_ARGUMENT",
            $"{spec.Command} does not support {name} on Windows yet.",
            $"Supported on Windows: {supported}.",
            $"ferro-capture {spec.Command} --help --json");
    }

    private static CliEnvelope NotSupported(string command, string message, string hint)
        => CliEnvelope.Failure(command, new CliErrorDetail("NOT_SUPPORTED", message, hint));

    private static WindowsCaptureRect? ParseRegion(string raw)
    {
        var parts = raw.Split(',', StringSplitOptions.TrimEntries);
        var numbers = new int[4];
        if (parts.Length != 4) return null;
        for (var i = 0; i < 4; i++)
        {
            if (!int.TryParse(parts[i], System.Globalization.CultureInfo.InvariantCulture, out numbers[i])) return null;
        }
        return numbers[2] > 0 && numbers[3] > 0 ? new WindowsCaptureRect(numbers[0], numbers[1], numbers[2], numbers[3]) : null;
    }

    private CliEnvelope HandleSettingsGet(string normalized, IReadOnlyDictionary<string, string> args)
    {
        var settings = _settingsStore.Load();
        if (!args.TryGetValue("key", out var key) || string.IsNullOrWhiteSpace(key))
        {
            return CliEnvelope.Success(normalized, settings);
        }

        object? value = key.Trim() switch
        {
            "openInEditorAfterCapture" => settings.OpenInEditorAfterCapture,
            "openVideoInEditorAfterRecording" => settings.OpenVideoInEditorAfterRecording,
            "includeCursorInStillCapture" => settings.IncludeCursorInStillCapture,
            "playCaptureSound" => settings.PlayCaptureSound,
            "autoCopyToClipboard" => settings.AutoCopyToClipboard,
            "autoCopyVideoToClipboard" => settings.AutoCopyVideoToClipboard,
            "showQuickShelfAfterCapture" => settings.ShowQuickShelfAfterCapture,
            "quickShelfAutoDismissSeconds" => settings.QuickShelfAutoDismissSeconds,
            "autoUploadAfterCapture" => settings.AutoUploadAfterCapture,
            "showCursorInVideo" => settings.ShowCursorInVideo,
            "includeWindowShadow" => settings.IncludeWindowShadow,
            "hideDesktopIcons" => settings.HideDesktopIcons,
            "separateAudioTracks" => settings.SeparateAudioTracks,
            "systemAudioOn" => settings.SystemAudioOn,
            "micOn" => settings.MicOn,
            "replaySeconds" => settings.ReplaySeconds,
            "countdownSeconds" => settings.CountdownSeconds,
            "themeId" => settings.ThemeId,
            "defaultProviderId" => settings.DefaultProviderId,
            "defaultImageFormat" => settings.DefaultImageFormat,
            "livePrivacyRules" => settings.LivePrivacyRules,
            _ => null,
        };

        return value is null
            ? CliEnvelope.Failure(normalized, new CliErrorDetail("UNKNOWN_KEY", $"Unknown setting key '{key}'.", "Run ferro-capture settings-get --json."))
            : CliEnvelope.Success(normalized, new { key = key.Trim(), value });
    }

    private CliEnvelope HandleSettingsSet(
        string normalized,
        IReadOnlyDictionary<string, string> args,
        McpPolicyGuard guard,
        string harness)
    {
        if (!args.TryGetValue("key", out var key) || string.IsNullOrWhiteSpace(key)) return MissingArg(normalized, "key");
        if (!args.TryGetValue("value", out var rawValue)) return MissingArg(normalized, "value");

        var current = _settingsStore.Load();
        WindowsAppSettings updated;
        switch (key.Trim())
        {
            case "openInEditorAfterCapture":
                updated = current with { OpenInEditorAfterCapture = ParseBool(rawValue) };
                break;
            case "openVideoInEditorAfterRecording":
                updated = current with { OpenVideoInEditorAfterRecording = ParseBool(rawValue) };
                break;
            case "includeCursorInStillCapture":
                updated = current with { IncludeCursorInStillCapture = ParseBool(rawValue) };
                break;
            case "playCaptureSound":
                updated = current with { PlayCaptureSound = ParseBool(rawValue) };
                break;
            case "autoCopyToClipboard":
                updated = current with { AutoCopyToClipboard = ParseBool(rawValue) };
                break;
            case "autoCopyVideoToClipboard":
                updated = current with { AutoCopyVideoToClipboard = ParseBool(rawValue) };
                break;
            case "showQuickShelfAfterCapture":
                updated = current with { ShowQuickShelfAfterCapture = ParseBool(rawValue) };
                break;
            case "quickShelfAutoDismissSeconds":
                if (!int.TryParse(rawValue, out var secs))
                {
                    return CliEnvelope.Failure(normalized, new CliErrorDetail("INVALID_VALUE", $"Expected integer for '{key}'.", "Use one of: 3, 5, 6, 10, 15, 30, 0."));
                }
                updated = current with { QuickShelfAutoDismissSeconds = QuickShelfPolicy.NormalizedAutoDismissSeconds(secs) };
                break;
            case "autoUploadAfterCapture":
                updated = current with { AutoUploadAfterCapture = ParseBool(rawValue) };
                break;
            case "showCursorInVideo":
                updated = current with { ShowCursorInVideo = ParseBool(rawValue) };
                break;
            case "replaySeconds":
                if (!int.TryParse(rawValue, out var rSecs))
                {
                    return CliEnvelope.Failure(normalized, new CliErrorDetail("INVALID_VALUE", $"Expected integer for '{key}'.", "Use 15..300."));
                }
                updated = current with { ReplaySeconds = rSecs };
                break;
            case "themeId":
                updated = current with { ThemeId = FerroThemeCatalog.Resolve(rawValue).Id };
                break;
            case "defaultProviderId":
                updated = current with { DefaultProviderId = rawValue.Trim() };
                break;
            default:
                return CliEnvelope.Failure(normalized, new CliErrorDetail("UNKNOWN_KEY", $"Unknown or unsupported setting key '{key}'.", "Run ferro-capture settings-get --json."));
        }

        _settingsStore.Save(updated);
        guard.RecordAudit(harness, normalized, $"{key.Trim()}={rawValue}", "ok", isWarning: false);
        return CliEnvelope.Success(normalized, updated);
    }

    private static PipelineDefinition BuildPipelineFromPrompt(string prompt)
    {
        var lower = prompt.ToLowerInvariant();
        var steps = new List<string> { lower.Contains("window") ? "Capture Window" : "Capture Region" };
        if (lower.Contains("redact") || lower.Contains("secret") || lower.Contains("pii")) steps.Add("Auto-Redact Secrets");
        if (lower.Contains("frame") || lower.Contains("beautif")) steps.Add("Apply Dark Frame");
        if (lower.Contains("ocr") || lower.Contains("text")) steps.Add("Offline OCR");
        steps.Add("Save Local Vault");

        var provider = "local";
        if (lower.Contains("google drive") || lower.Contains("drive"))
        {
            steps.Add("Upload to Google Drive");
            provider = "google-drive";
        }
        else if (lower.Contains("onedrive"))
        {
            steps.Add("Upload to OneDrive");
            provider = "onedrive";
        }
        else if (lower.Contains("dropbox"))
        {
            steps.Add("Upload to Dropbox");
            provider = "dropbox";
        }
        else if (lower.Contains("s3") || lower.Contains("r2"))
        {
            steps.Add("Upload to S3 / R2");
            provider = "s3";
        }

        if (lower.Contains("link") || lower.Contains("copy")) steps.Add("Copy Share Link");
        return new PipelineDefinition
        {
            Id = $"ai-{Guid.NewGuid().ToString("N")[..8]}",
            Name = string.IsNullOrWhiteSpace(prompt) ? "Custom Capture Pipeline" : prompt.Trim(),
            Trigger = "manual",
            Steps = steps,
            TargetProviderId = provider,
            Enabled = true,
        };
    }

    private static (int Width, int Height) ComputeReframeSize(int srcW, int srcH, string aspect)
    {
        var ratio = aspect switch
        {
            "1:1" => 1.0,
            "4:5" => 0.8,
            "16:9" => 16.0 / 9.0,
            _ => 9.0 / 16.0,
        };
        var srcRatio = (double)srcW / srcH;
        if (srcRatio > ratio)
        {
            var cropW = (int)Math.Round(srcH * ratio);
            return (Math.Max(1, Math.Min(srcW, cropW)), srcH);
        }
        var cropH = (int)Math.Round(srcW / ratio);
        return (srcW, Math.Max(1, Math.Min(srcH, cropH)));
    }

    private static bool ParseBool(string raw)
        => raw.Trim().ToLowerInvariant() is "true" or "1" or "yes" or "on";

    private static bool IsCommandAvailable(string tool)
    {
        var pathEnv = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(pathEnv)) return false;
        var sep = OperatingSystem.IsWindows() ? ';' : ':';
        var exts = OperatingSystem.IsWindows() ? new[] { ".exe", ".cmd", ".bat", "" } : new[] { "" };
        foreach (var dir in pathEnv.Split(sep, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            foreach (var ext in exts)
            {
                try
                {
                    if (File.Exists(Path.Combine(dir, tool + ext))) return true;
                }
                catch
                {
                    // Ignore invalid PATH entry.
                }
            }
        }
        return false;
    }

    private static CliEnvelope MissingArg(string command, string argName)
        => CliEnvelope.Failure(command, new CliErrorDetail("MISSING_ARG", $"Missing required '--{argName}' argument.", $"Pass --{argName} <value>."));

    private CliEnvelope IndexedClip(string command, WindowsRecordingSummary clip)
    {
        var entry = _vaultStore.Register(clip);
        return CliEnvelope.Success(command, new
        {
            entry.Id, entry.Revision, clip.FilePath, clip.DurationSeconds, clip.ByteCount, clip.Codec,
            clip.IncludedSystemAudio, clip.IncludedMicrophone, clip.SegmentCount, clip.PauseCount,
        });
    }

    private static CliEnvelope InvalidArg(string command, string message, string hint)
        => CliEnvelope.Failure(command, new CliErrorDetail("INVALID_ARGUMENT", message, hint, $"ferro-capture {command} --help --json"));

    private void EnsureEngine()
    {
        if (_captureEngine is null)
        {
            throw new PlatformNotSupportedException("Capture engine is unavailable in this host configuration.");
        }
    }
}

/// <summary>
/// Thin stdio JSON-RPC 2.0 MCP server delegating <c>tools/call</c> to <see cref="WindowsCliDispatcher"/>.
/// </summary>
public sealed class WindowsMcpServer
{
    private readonly WindowsCliDispatcher _dispatcher;
    private readonly bool _allowUpload;
    private readonly bool _allowAv;
    private readonly bool _disableRedaction;

    public WindowsMcpServer(WindowsCliDispatcher dispatcher, bool allowUpload = false, bool allowAv = false, bool disableRedaction = false)
    {
        _dispatcher = dispatcher;
        _allowUpload = allowUpload;
        _allowAv = allowAv;
        _disableRedaction = disableRedaction;
    }

    /// <summary>Reads lines from the shared relay (<c>cli/mcp.ferro</c>), never from the agent.</summary>
    public async Task RunLoopAsync(TextReader input, TextWriter output, CancellationToken ct = default)
    {
        while (!ct.IsCancellationRequested)
        {
            var line = await input.ReadLineAsync(ct);
            if (line is null) break;
            var trimmed = line.Trim();
            if (trimmed.Length == 0) continue;
            var response = await HandleCheckedLineAsync(trimmed, ct);
            if (response is not null)
            {
                await output.WriteLineAsync(response);
                await output.FlushAsync(ct);
            }
        }
    }

    /// <summary>
    /// Handles one line from the relay: <c>=reply</c> to print, <c>!command TAB target TAB reply</c> for a policy
    /// refusal to audit and print, or a checked request to run.
    /// </summary>
    public async Task<string?> HandleCheckedLineAsync(string line, CancellationToken ct = default)
    {
        if (line.StartsWith('=')) return line[1..];
        if (!line.StartsWith('!')) return await HandleLineAsync(line, ct);
        var fields = line[1..].Split('\t', 3);
        if (fields.Length != 3) return MakeError(null, -32603, "Internal error: malformed relay line");
        _dispatcher.AuditRefusal("MCP", fields[0], fields[1]);
        return fields[2];
    }

    public async Task<string?> HandleLineAsync(string line, CancellationToken ct = default)
    {
        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(line);
        }
        catch (JsonException)
        {
            return MakeError(null, -32700, "Parse error");
        }

        using (doc)
        {
            var root = doc.RootElement;
            if (!root.TryGetProperty("method", out var methodEl) || methodEl.ValueKind != JsonValueKind.String)
            {
                return MakeError(null, -32600, "Invalid Request");
            }
            var method = methodEl.GetString()!;
            if (!root.TryGetProperty("id", out var idEl))
            {
                return null;
            }
            var idRaw = idEl.GetRawText();

            switch (method)
            {
                case "initialize":
                    return MakeResult(idRaw, new
                    {
                        protocolVersion = "2024-11-05",
                        serverInfo = new { name = "ferro-capture", version = WindowsAiNativeHelp.Version },
                        capabilities = new { tools = new { } },
                    });
                case "ping":
                    return MakeResult(idRaw, new { });
                case "tools/list":
                {
                    var tools = WindowsAiNativeHelp.CommandSpecs.Select(spec =>
                    {
                        var properties = spec.ArgsSchema.ToDictionary(
                            kv => kv.Key,
                            kv => (object)new { type = "string", description = kv.Value });
                        if (properties.ContainsKey("sources"))
                        {
                            properties["sources"] = new
                            {
                                type="array", minItems=1, maxItems=20,
                                items=new { type="object", required=new[]{"id","revision"}, properties=new {id=new {type="string"},revision=new {type="integer"}} },
                            };
                        }
                        return new
                        {
                            name = spec.McpTool,
                            description = $"{spec.Summary} [side_effects={spec.SideEffects}]",
                            inputSchema = new { type = "object", properties },
                        };
                    }).ToArray();
                    return MakeResult(idRaw, new { tools });
                }
                case "tools/call":
                {
                    if (!root.TryGetProperty("params", out var paramsEl)
                        || !paramsEl.TryGetProperty("name", out var nameEl)
                        || nameEl.ValueKind != JsonValueKind.String)
                    {
                        return MakeError(idRaw, -32602, "Invalid params: missing tool name");
                    }

                    var toolName = nameEl.GetString()!;
                    var strArgs = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    if (paramsEl.TryGetProperty("arguments", out var argsEl) && argsEl.ValueKind == JsonValueKind.Object)
                    {
                        foreach (var prop in argsEl.EnumerateObject())
                        {
                            strArgs[prop.Name] = prop.Value.ValueKind == JsonValueKind.String
                                ? (prop.Value.GetString() ?? string.Empty)
                                : prop.Value.GetRawText();
                        }
                    }

                    var envelope = await _dispatcher.DispatchAsync(toolName, strArgs, "MCP", _allowUpload, _allowAv, _disableRedaction, ct);
                    return MakeResult(idRaw, new
                    {
                        isError = !envelope.Ok,
                        content = new[]
                        {
                            new { type = "text", text = envelope.ToJsonString() },
                        },
                    });
                }
                default:
                    return MakeError(idRaw, -32601, $"Method not found: {method}");
            }
        }
    }

    private static string MakeResult(string idRaw, object result)
        => $"{{\"jsonrpc\":\"2.0\",\"id\":{idRaw},\"result\":{JsonSerializer.Serialize(result)}}}";

    private static string MakeError(string? idRaw, int code, string message)
        => $"{{\"jsonrpc\":\"2.0\",\"id\":{idRaw ?? "null"},\"error\":{{\"code\":{code},\"message\":{JsonSerializer.Serialize(message)}}}}}";
}

/// <summary>
/// Portable headless entrypoint for <c>--cli</c>, <c>help --llms</c>, <c>help --json</c>, and <c>mcp</c>.
/// </summary>
public static class WindowsCliMcpHost
{
    public static bool IsCliInvocation(string[] args)
    {
        if (args.Length == 0) return false;
        var first = args[0].Trim();
        if (first is "--cli" or "mcp" or "help" or "--help" or "-h" or "--version" or "-v")
        {
            return true;
        }
        return WindowsAiNativeHelp.CommandSpecs.Any(s =>
            string.Equals(s.Command, first, StringComparison.OrdinalIgnoreCase));
    }

    public static async Task<int> RunAsync(
        string[] rawArgs,
        TextWriter output,
        string? stateDirectory = null,
        IWindowsCaptureEngine? captureEngine = null,
        string? sharedProgram = null,
        CancellationToken ct = default)
    {
        var args = rawArgs.Length > 0 && rawArgs[0] == "--cli" ? rawArgs[1..] : rawArgs;
        if (args.Length > 0 && args[0] is "--version" or "-v")
        {
            await output.WriteLineAsync($"ferro-capture {WindowsAiNativeHelp.Version} (windows-x86_64)");
            return 0;
        }

        // There is no way around the front end: without it, nothing runs.
        var frontEnd = new SharedFrontEnd(sharedProgram ?? SharedFrontEnd.DefaultProgramPath);
        if (!frontEnd.IsInstalled)
        {
            return await FailAsync(output, "RUNTIME_MISSING", "The shared ferro-capture program is missing.", "Reinstall the plugin, or run ferro-kit build --platform windows-x86_64.");
        }

        var defaultFolder = stateDirectory ?? WindowsAppPaths.GetDefaultStateDirectory();
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (args.Contains("mcp"))
        {
            // "mcp" may also be a value, such as `vault-search --query mcp`, so the front end decides.
            var (code, route) = await frontEnd.RunAsync(["route", home, .. args], ct);
            if (code != 0) return await FailAsync(output, "INVALID_ARGUMENT", "--vault-root needs one folder.", "Example: --vault-root C:\\Captures");
            route = route.TrimEnd('\r', '\n');
            if (route.StartsWith("mcp ", StringComparison.Ordinal))
            {
                var folder = route.Length > 4 ? route[4..] : defaultFolder;
                var server = new WindowsMcpServer(
                    new WindowsCliDispatcher(folder, captureEngine),
                    args.Contains("--allow-upload"),
                    args.Contains("--allow-av"),
                    args.Contains("--no-auto-redact-pii"));
                using var relay = frontEnd.Start(["relay", "--state-dir", folder, .. args]);
                await server.RunLoopAsync(relay.StandardOutput, output, ct);
                await relay.WaitForExitAsync(ct);
                return relay.ExitCode;
            }
        }

        var (_, plan) = await frontEnd.RunAsync(["plan", defaultFolder, home, .. args], ct);
        var outcome = await CheckedCommand.RunAsync(plan, defaultFolder, captureEngine, ct);
        await output.WriteLineAsync(outcome.Reply);
        return outcome.ExitCode;
    }

    private static async Task<int> FailAsync(TextWriter output, string code, string message, string hint)
    {
        await output.WriteLineAsync(CliEnvelope.Failure("ferro-capture", new CliErrorDetail(code, message, hint)).ToJsonString());
        return 1;
    }
}
