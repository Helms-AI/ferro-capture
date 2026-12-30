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
        var text = TokenRegex().Replace(input, match =>
        {
            findings.Add(new PiiFinding("secret_token", "[REDACTED_TOKEN]"));
            return "[REDACTED_TOKEN]";
        });
        text = EmailRegex().Replace(text, match =>
        {
            findings.Add(new PiiFinding("email", "[REDACTED_EMAIL]"));
            return "[REDACTED_EMAIL]";
        });
        text = Ipv4Regex().Replace(text, match =>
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
    public const string Version = "0.2.0";

    public static readonly IReadOnlyList<HelpCommandSpec> CommandSpecs =
    [
        new("status", "capture_status", "Return runtime version, vault counts, replay state, and policy flags.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture status --json"]),
        new("settings-get", "settings_get", "Return persisted Windows app settings.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture settings-get --json"]),
        new("list-displays", "capture_list_displays", "List active Windows monitors with logical dimensions and DPI scale.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture list-displays --json"]),
        new("list-windows", "capture_list_windows", "List visible on-screen windows with HWND handles and DWM bounds.", "read_only", [], [], new Dictionary<string, string> { ["limit"] = "optional integer" }, ["ferro-capture list-windows --limit 15 --json"]),
        new("capture-region", "capture_region", "Capture a screen region to the local vault.", "local_write", [], [], new Dictionary<string, string> { ["region"] = "optional x,y,w,h", ["out"] = "optional directory" }, ["ferro-capture capture-region --region 100,100,640,480 --json"]),
        new("capture-display", "capture_display", "Capture the primary display to the local vault.", "local_write", [], [], new Dictionary<string, string> { ["out"] = "optional directory" }, ["ferro-capture capture-display --json"]),
        new("record-start", "record_start", "Start segmented WGC/ffmpeg recording (mic/camera require allow_av).", "av_capture", [], ["allow_av (only when mic=true or camera=true)"], new Dictionary<string, string> { ["fps"] = "optional integer", ["codec"] = "optional h264|hevc", ["mic"] = "optional bool", ["camera"] = "optional bool" }, ["ferro-capture record-start --fps 60 --codec h264 --json"]),
        new("record-stop", "record_stop", "Stop active recording session and merge segments into MP4.", "local_write", [], [], new Dictionary<string, string>(), ["ferro-capture record-stop --json"]),
        new("record-status", "record_status", "Inspect active recording, pause state, and rolling replay buffer.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture record-status --json"]),
        new("replay-save", "replay_save", "Save rolling replay ring buffer segments to MP4.", "local_write", [], [], new Dictionary<string, string> { ["out"] = "optional directory" }, ["ferro-capture replay-save --json"]),
        new("ocr-extract", "ocr_extract", "Run offline Windows.Media.Ocr (tesseract fallback) on an image file.", "read_only", [], [], new Dictionary<string, string> { ["path"] = "required image path" }, ["ferro-capture ocr-extract --path shot.png --json"]),
        new("qr-decode", "qr_decode", "Decode QR codes and barcodes offline using zbarimg.", "read_only", [], [], new Dictionary<string, string> { ["path"] = "required image path" }, ["ferro-capture qr-decode --path code.png --json"]),
        new("redact-scan-pii", "redact_scan_pii", "Detect and mask API keys, tokens, emails, and IPv4 addresses locally.", "read_only", [], [], new Dictionary<string, string> { ["text"] = "required string" }, ["ferro-capture redact-scan-pii --text sample --json"]),
        new("vault-search", "vault_search", "Search local vault index entries by filename, app, OCR text, or tag.", "read_only", [], [], new Dictionary<string, string> { ["query"] = "optional string", ["type"] = "optional image|video|gif|ocr", ["provider"] = "optional provider id" }, ["ferro-capture vault-search --json"]),
        new("storage-list-providers", "storage_list_providers", "List @ferro/storage@1 providers with Windows availability status.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture storage-list-providers --json"]),
        new("storage-upload", "storage_upload", "Upload a vault entry via configured provider (requires allow_upload policy).", "network_upload", [], ["allow_upload"], new Dictionary<string, string> { ["provider"] = "required provider id", ["id"] = "required entry id" }, ["ferro-capture --allow-upload storage-upload --provider google-drive --id <id> --json"]),
        new("pipeline-list", "pipeline_list", "List persisted automation pipelines from pipelines.json.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture pipeline-list --json"]),
        new("hotkeys-list", "hotkeys_list", "List all 23 global hotkey bindings and conflict status.", "read_only", [], [], new Dictionary<string, string>(), ["ferro-capture hotkeys-list --json"]),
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
            ["universal_hotkeys"] = true,
            ["stdio_mcp"] = true,
            ["default_image_editor"] = true,
        },
        Commands: CommandSpecs,
        Workflows: Workflows);

    public static string RootHelpJson()
        => JsonSerializer.Serialize(BuildRootPayload(), new JsonSerializerOptions { WriteIndented = false });

    public static string CommandHelpJson(string command)
    {
        var spec = CommandSpecs.FirstOrDefault(s =>
            string.Equals(s.Command, command, StringComparison.OrdinalIgnoreCase)
            || string.Equals(s.McpTool, command, StringComparison.OrdinalIgnoreCase));
        if (spec is null)
        {
            return CliEnvelope.Failure(command, new CliErrorDetail(
                "UNKNOWN_COMMAND",
                $"Unknown command '{command}'.",
                "Run ferro-capture help --json to list all commands.")).ToJsonString();
        }
        return JsonSerializer.Serialize(spec);
    }

    public static string LlmsCheatSheet() => string.Join('\n',
        "# ferro-capture Windows CLI & MCP (v0.2.0)",
        "Local-first capture, segmented recording, rolling replay, offline OCR, PII redaction, hotkeys & stdio MCP.",
        "",
        "## Discovery",
        "- `ferro-capture help --json` - schema_version 1 command & workflow catalog",
        "- `ferro-capture <cmd> --help --json` - exact args_schema, side_effects & mcp_tool",
        "- `ferro-capture mcp` - stdio JSON-RPC 2.0 server enforcing mcp-policy.json",
        "",
        "## Core Commands",
        "- Discovery: `status`, `settings-get`, `list-displays`, `list-windows`",
        "- Capture: `capture-region`, `capture-display`",
        "- Video: `record-start`, `record-stop`, `record-status`, `replay-save`",
        "- Vision/PII: `ocr-extract --path`, `qr-decode --path`, `redact-scan-pii --text`",
        "- Vault: `vault-search --query --type --provider`",
        "- Storage: `storage-list-providers`, `storage-upload` (`--allow-upload`)",
        "- Automation: `pipeline-list`, `hotkeys-list`",
        "",
        "## Policy Gates",
        "- PII auto-redaction ON by default (`mcp-policy.json`).",
        "- Cloud uploads & mic/camera OFF by default (`--allow-upload`, `--allow-av`).",
        "- Errors return `{ ok: false, schema_version: 1, error: { code, message, hint } }`.");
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
        if (normalized == "storage-upload" && !Policy.AllowUpload)
        {
            return new CliErrorDetail(
                "POLICY_UPLOAD_DISABLED",
                "Cloud uploads are disabled for CLI/MCP by host policy (mcp-policy.json).",
                "Enable 'Allow MCP cloud uploads' in Settings > CLI/MCP or pass --allow-upload for interactive CLI runs.",
                "ferro-capture storage-upload --help --json");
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
    private readonly AuditLogStore _auditStore;
    private readonly StorageProviderClient _storageClient;
    private readonly HotkeyAndTrayHost _hotkeyHost;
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
        _auditStore = new AuditLogStore(stateDirectory);
        _storageClient = storageClient ?? new StorageProviderClient();
        _hotkeyHost = new HotkeyAndTrayHost();
        _captureEngine = captureEngine;
    }

    public async Task<CliEnvelope> DispatchAsync(
        string command,
        IReadOnlyDictionary<string, string> args,
        string harness = "CLI",
        bool allowUploadOverride = false,
        bool allowAvOverride = false,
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
        };
        var guard = new McpPolicyGuard(effectivePolicy, _auditStore);

        var denied = guard.Check(normalized, args);
        if (denied is not null)
        {
            guard.RecordAudit(harness, normalized, denied.Code, "denied", isWarning: true);
            return CliEnvelope.Failure(normalized, denied);
        }

        try
        {
            switch (normalized)
            {
                case "status":
                {
                    var entries = _vaultStore.Load();
                    var payload = new
                    {
                        version = WindowsAiNativeHelp.Version,
                        platform = "windows-x86_64",
                        vaultCount = entries.Count,
                        isRecording = _captureEngine?.IsRecording ?? false,
                        isRecordingPaused = _captureEngine?.IsRecordingPaused ?? false,
                        isRollingReplayActive = _captureEngine?.IsRollingReplayActive ?? false,
                        replayBufferSeconds = _captureEngine?.ReplayBufferSeconds ?? _settingsStore.Load().ReplaySeconds,
                        policy = effectivePolicy,
                    };
                    return CliEnvelope.Success(normalized, payload);
                }
                case "settings-get":
                    return CliEnvelope.Success(normalized, _settingsStore.Load());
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
                case "vault-search":
                {
                    args.TryGetValue("query", out var q);
                    args.TryGetValue("type", out var t);
                    args.TryGetValue("provider", out var p);
                    var items = _vaultStore.Search(q, t, p);
                    return CliEnvelope.Success(normalized, new { count = items.Count, entries = items });
                }
                case "pipeline-list":
                    return CliEnvelope.Success(normalized, new { pipelines = _pipelineStore.Load() });
                case "hotkeys-list":
                {
                    var bindings = _hotkeyHost.Bindings.Select(b => new
                    {
                        action = b.ActionId,
                        title = b.Title,
                        category = b.Category.ToString().ToLowerInvariant(),
                        shortcut = b.DisplayString,
                    }).ToArray();
                    return CliEnvelope.Success(normalized, new
                    {
                        preset = _hotkeyHost.Preset.ToString().ToLowerInvariant(),
                        conflicts = _hotkeyHost.DetectConflicts(),
                        bindings,
                    });
                }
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
                case "list-displays":
                    EnsureEngine();
                    return CliEnvelope.Success(normalized, new { displays = await _captureEngine!.ListDisplaysAsync(ct) });
                case "list-windows":
                    EnsureEngine();
                    return CliEnvelope.Success(normalized, new { windows = await _captureEngine!.ListWindowsAsync(ct) });
                case "capture-display":
                {
                    EnsureEngine();
                    var outDir = args.TryGetValue("out", out var d) && !string.IsNullOrWhiteSpace(d)
                        ? d
                        : WindowsAppPaths.GetDefaultCapturesDirectory();
                    var settings = _settingsStore.Load();
                    var artifact = await _captureEngine!.CaptureAsync(new WindowsCaptureRequest(
                        WindowsCaptureMode.Display,
                        outDir,
                        CopyToClipboard: settings.AutoCopyToClipboard), ct);
                    guard.RecordAudit(harness, normalized, Path.GetFileName(artifact.FilePath), "ok", isWarning: false);
                    return CliEnvelope.Success(normalized, artifact);
                }
                case "ocr-extract":
                {
                    EnsureEngine();
                    if (!args.TryGetValue("path", out var imgPath) || string.IsNullOrWhiteSpace(imgPath))
                    {
                        return CliEnvelope.Failure(normalized, new CliErrorDetail("MISSING_ARG", "Missing required '--path' argument.", "Pass --path <image-file>."));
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
                        return CliEnvelope.Failure(normalized, new CliErrorDetail("MISSING_ARG", "Missing required '--path' argument.", "Pass --path <image-file>."));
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
                    return CliEnvelope.Success(normalized, summary);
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

    public WindowsMcpServer(WindowsCliDispatcher dispatcher)
    {
        _dispatcher = dispatcher;
    }

    public async Task RunLoopAsync(TextReader input, TextWriter output, CancellationToken ct = default)
    {
        while (!ct.IsCancellationRequested)
        {
            var line = await input.ReadLineAsync(ct);
            if (line is null) break;
            var trimmed = line.Trim();
            if (trimmed.Length == 0) continue;
            var response = await HandleLineAsync(trimmed, ct);
            if (response is not null)
            {
                await output.WriteLineAsync(response);
                await output.FlushAsync(ct);
            }
        }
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
                return null; // Notification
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

                    var envelope = await _dispatcher.DispatchAsync(toolName, strArgs, harness: "MCP", ct: ct);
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
        TextReader input,
        TextWriter output,
        string? stateDirectory = null,
        IWindowsCaptureEngine? captureEngine = null,
        CancellationToken ct = default)
    {
        var args = rawArgs.Length > 0 && rawArgs[0] == "--cli"
            ? rawArgs.Skip(1).ToArray()
            : rawArgs;

        if (args.Length == 0 || args[0] is "--help" or "-h" || (args[0] == "help" && args.Contains("--llms")))
        {
            await output.WriteLineAsync(WindowsAiNativeHelp.LlmsCheatSheet());
            return 0;
        }

        if (args[0] is "--version" or "-v")
        {
            await output.WriteLineAsync($"ferro-capture {WindowsAiNativeHelp.Version} (windows-x86_64)");
            return 0;
        }

        if (args[0] == "help" && args.Contains("--json"))
        {
            await output.WriteLineAsync(WindowsAiNativeHelp.RootHelpJson());
            return 0;
        }

        var dispatcher = new WindowsCliDispatcher(stateDirectory, captureEngine);
        if (args[0] == "mcp")
        {
            var server = new WindowsMcpServer(dispatcher);
            await server.RunLoopAsync(input, output, ct);
            return 0;
        }

        var allowUpload = args.Contains("--allow-upload");
        var allowAv = args.Contains("--allow-av");
        var positional = args.Where(a => !a.StartsWith("--", StringComparison.Ordinal)).FirstOrDefault() ?? "help";

        if (args.Contains("--help"))
        {
            await output.WriteLineAsync(WindowsAiNativeHelp.CommandHelpJson(positional));
            return 0;
        }

        var parsed = ParseKeyValueFlags(args);
        var envelope = await dispatcher.DispatchAsync(positional, parsed, "CLI", allowUpload, allowAv, ct);
        await output.WriteLineAsync(envelope.ToJsonString());
        return envelope.Ok ? 0 : 1;
    }

    private static Dictionary<string, string> ParseKeyValueFlags(string[] args)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < args.Length; i++)
        {
            var token = args[i];
            if (!token.StartsWith("--", StringComparison.Ordinal)) continue;
            var key = token[2..];
            if (key is "json" or "allow-upload" or "allow-av" or "help") continue;
            if (i + 1 < args.Length && !args[i + 1].StartsWith("--", StringComparison.Ordinal))
            {
                map[key] = args[i + 1];
                i++;
            }
            else
            {
                map[key] = "true";
            }
        }
        return map;
    }
}
