using System.Text.Json;
using System.Text.Json.Serialization;

namespace FerroCapture.Windows;

public sealed record LivePrivacyRule(
    string Id,
    string Label,
    string MatchPattern,
    bool Enabled = true);

public static class LivePrivacyEngine
{
    public static readonly IReadOnlyList<LivePrivacyRule> DefaultRules =
    [
        new("env-secrets", ".env & API key buffers", ".env", true),
        new("slack-dms", "Slack DM windows & toasts", "slack", true),
        new("os-toasts", "Incoming OS notification banners", "notification", true),
    ];

    public static LivePrivacyRule? ShouldMaskWindow(
        string title,
        string ownerName,
        IReadOnlyList<LivePrivacyRule> rules)
    {
        var haystack = $"{ownerName} {title}".ToLowerInvariant();
        return rules.FirstOrDefault(r =>
            r.Enabled
            && !string.IsNullOrWhiteSpace(r.MatchPattern)
            && haystack.Contains(r.MatchPattern.ToLowerInvariant(), StringComparison.Ordinal));
    }
}

public static class QuickShelfPolicy
{
    public const int DefaultAutoDismissSeconds = 6;
    public static readonly IReadOnlyList<int> AllowedAutoDismissSeconds = [3, 5, 6, 10, 15, 30, 0];

    public static int NormalizedAutoDismissSeconds(int seconds)
        => seconds <= 0 ? 0 : Math.Min(300, seconds);

    public static string DurationLabel(int seconds)
        => seconds <= 0 ? "Never" : $"{seconds} s";
}

/// <summary>
/// Persistent application settings stored atomically at <c>&lt;stateDir&gt;\settings.json</c>.
/// Mirrors macOS <c>AppSettings</c> keys including split editor toggles, Quick Shelf auto-hide,
/// cursor/sound options, auto-upload, and live privacy rules.
/// </summary>
public sealed record WindowsAppSettings
{
    // General & Tray
    public bool LaunchAtLogin { get; init; } = false;
    public bool KeepInTray { get; init; } = true;
    public bool ShowTrayShortcuts { get; init; } = true;

    // Still Capture & Naming Defaults
    public string DefaultImageFormat { get; init; } = "PNG";
    public string DefaultRetinaScale { get; init; } = "2x";
    public bool IncludeWindowShadow { get; init; } = true;
    public bool IncludeCursorInStillCapture { get; init; } = false;
    public bool PlayCaptureSound { get; init; } = false;
    public bool AutoCopyToClipboard { get; init; } = true;
    public bool OpenInEditorAfterCapture { get; init; } = true;
    public bool OpenVideoInEditorAfterRecording { get; init; } = true;
    public bool ShowQuickShelfAfterCapture { get; init; } = true;
    public int QuickShelfAutoDismissSeconds { get; init; } = QuickShelfPolicy.DefaultAutoDismissSeconds;
    public bool AutoUploadAfterCapture { get; init; } = false;
    public string FilenameTemplate { get; init; } = "{date}_{time}_{app}.{ext}";

    // Video & Audio Defaults
    public string VideoCodec { get; init; } = "H.264 Hardware";
    public string VideoFps { get; init; } = "60 fps";
    public bool SeparateAudioTracks { get; init; } = true;
    public bool ShowCursorInVideo { get; init; } = true;
    public bool AutoCopyVideoToClipboard { get; init; } = false;
    public bool SystemAudioOn { get; init; } = true;
    public bool MicOn { get; init; } = false;
    public int ReplaySeconds { get; init; } = 60;
    public int CountdownSeconds { get; init; } = 0;
    public bool HideDesktopIcons { get; init; } = false;
    public IReadOnlyList<LivePrivacyRule> LivePrivacyRules { get; init; } = LivePrivacyEngine.DefaultRules;

    // Appearance & Storage
    public string ThemeId { get; init; } = "ferro";
    public string DefaultProviderId { get; init; } = "local";
    public string? LocalVaultPath { get; init; } = null;

    // AI Studio
    public bool AiOfflineOnly { get; init; } = true;
    public bool AiProposeMode { get; init; } = true;

    // Video Studio
    public bool VideoAutoZoom { get; init; } = true;
    public bool VideoMotionBlur { get; init; } = true;
    public bool VideoClickRipples { get; init; } = false;
    public double VideoCursorSmoothing { get; init; } = 0.78;
    public string VideoWebcamLayout { get; init; } = "Circle · Bottom Right";
    public string VideoExportFormat { get; init; } = "MP4 · H.264 Hardware";
    public string VideoSizeTarget { get; init; } = "GitHub <= 10 MB";

    public static WindowsAppSettings Default { get; } = new();
}

/// <summary>
/// Process-level CLI/MCP policy stored at <c>&lt;stateDir&gt;\mcp-policy.json</c>.
/// Fail-closed defaults keep cloud uploads and mic/camera capture disabled unless explicitly enabled.
/// </summary>
public sealed record McpPolicyConfig
{
    public bool AutoRedactPii { get; init; } = true;
    public bool PulseTrayOnActivity { get; init; } = true;
    public bool AllowUpload { get; init; } = false;
    public bool AllowAv { get; init; } = false;

    public static McpPolicyConfig Default { get; } = new();
}

public sealed record VaultEntry
{
    public required string Id { get; init; }
    public required string FileName { get; init; }
    public required string FilePath { get; init; }
    public required string Kind { get; init; } // "image" | "video" | "gif" | "ocr"
    public required string CreatedAtIso { get; init; }
    public required long ByteCount { get; init; }
    public int Width { get; init; }
    public int Height { get; init; }
    public double? DurationSeconds { get; init; }
    public string? SourceApp { get; init; }
    public string? OcrText { get; init; }
    public string DisplayTitle { get; init; } = "";
    public string Notes { get; init; } = "";
    public bool IsKept { get; init; }
    public string SessionName { get; init; } = "";
    public long Revision { get; init; } = 1;
    public string? ProviderId { get; init; }
    public IReadOnlyList<string> Tags { get; init; } = Array.Empty<string>();
}

public sealed record PipelineDefinition
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required string Trigger { get; init; }
    public required IReadOnlyList<string> Steps { get; init; }
    public string TargetProviderId { get; init; } = "local";
    public bool Enabled { get; init; } = true;
}

public sealed record AuditLogEntry
{
    public string Id { get; init; } = Guid.NewGuid().ToString("N")[..12];
    public required string TimeLabel { get; init; }
    public required string Harness { get; init; }
    public required string Tool { get; init; }
    public required string Target { get; init; }
    public required string Status { get; init; }
    public bool IsWarning { get; init; }
}

public static class WindowsAppPaths
{
    public static string GetDefaultStateDirectory()
    {
        var baseDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (string.IsNullOrWhiteSpace(baseDir))
        {
            baseDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".ferro-capture");
        }
        return Path.Combine(baseDir, BuildIdentity.DataFolder);
    }

    public static string GetDefaultCapturesDirectory()
    {
        var pictures = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
        if (string.IsNullOrWhiteSpace(pictures))
        {
            pictures = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Pictures");
        }
        return Path.Combine(pictures, BuildIdentity.DataFolder);
    }
}

public static class AtomicJsonFile
{
    public static readonly JsonSerializerOptions SerializerOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static T LoadOrDefault<T>(string filePath, T fallback)
    {
        try
        {
            if (!File.Exists(filePath)) return fallback;
            var json = File.ReadAllText(filePath);
            if (string.IsNullOrWhiteSpace(json)) return fallback;
            return JsonSerializer.Deserialize<T>(json, SerializerOptions) ?? fallback;
        }
        catch (IOException)
        {
            return fallback;
        }
        catch (JsonException)
        {
            return fallback;
        }
    }

    public static void SaveAtomic<T>(string filePath, T value)
    {
        var dir = Path.GetDirectoryName(filePath);
        if (!string.IsNullOrWhiteSpace(dir))
        {
            Directory.CreateDirectory(dir);
        }
        var tmpPath = $"{filePath}.{Environment.ProcessId}.{Guid.NewGuid():N}.tmp";
        var json = JsonSerializer.Serialize(value, SerializerOptions);
        File.WriteAllText(tmpPath, json);
        File.Move(tmpPath, filePath, overwrite: true);
    }
}

public sealed class WindowsSettingsStore
{
    public string FilePath { get; }

    public WindowsSettingsStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "settings.json");
    }

    public WindowsSettingsStore(string filePath, bool isExactFilePath)
    {
        FilePath = isExactFilePath ? filePath : Path.Combine(filePath, "settings.json");
    }

    public WindowsAppSettings Load()
        => AtomicJsonFile.LoadOrDefault(FilePath, WindowsAppSettings.Default);

    public void Save(WindowsAppSettings settings)
    {
        var clamped = settings with
        {
            ReplaySeconds = Math.Clamp(settings.ReplaySeconds, 15, 300),
            CountdownSeconds = Math.Clamp(settings.CountdownSeconds, 0, 10),
            QuickShelfAutoDismissSeconds = QuickShelfPolicy.NormalizedAutoDismissSeconds(settings.QuickShelfAutoDismissSeconds),
            VideoCursorSmoothing = Math.Clamp(settings.VideoCursorSmoothing, 0.0, 1.0),
            LivePrivacyRules = settings.LivePrivacyRules.Count == 0
                ? LivePrivacyEngine.DefaultRules
                : settings.LivePrivacyRules,
        };
        AtomicJsonFile.SaveAtomic(FilePath, clamped);
    }

    public WindowsAppSettings Reset()
    {
        var defaults = WindowsAppSettings.Default;
        Save(defaults);
        return defaults;
    }
}

public sealed class McpPolicyStore
{
    public string FilePath { get; }

    public McpPolicyStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "mcp-policy.json");
    }

    public McpPolicyConfig Load()
        => AtomicJsonFile.LoadOrDefault(FilePath, McpPolicyConfig.Default);

    public void Save(McpPolicyConfig policy)
        => AtomicJsonFile.SaveAtomic(FilePath, policy);
}

public sealed class VaultIndexStore
{
    public string FilePath { get; }
    private string GrantPath => FilePath + ".selection";
    public string VaultIdentity { get; }

    public VaultIndexStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.GetFullPath(Path.Combine(dir, "vault-index.json"));
        VaultIdentity = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(FilePath.ToUpperInvariant())))[..16];
    }

    private T WithCatalog<T>(Func<T> readOrWrite)
    {
        using var mutex = new Mutex(false, "FerroCapture-Vault-" + VaultIdentity);
        try
        {
            if (!mutex.WaitOne(TimeSpan.FromSeconds(5))) throw new IOException("Vault is busy. Try again.");
        }
        catch (AbandonedMutexException)
        {
            // The caller owns the mutex now. Re-read only the last committed snapshot.
        }
        try { return readOrWrite(); }
        finally { mutex.ReleaseMutex(); }
    }

    private List<VaultEntry> Read()
    {
        if (!File.Exists(FilePath)) return [];
        return JsonSerializer.Deserialize<List<VaultEntry>>(File.ReadAllText(FilePath), AtomicJsonFile.SerializerOptions)
            ?? throw new InvalidDataException("Cannot read the Vault catalog.");
    }

    public IReadOnlyList<VaultEntry> Load() => WithCatalog(Read);

    public VaultEntry Register(WindowsCaptureArtifact capture) => Upsert(new VaultEntry
    {
        Id = Guid.NewGuid().ToString("N"), FilePath = capture.FilePath, FileName = Path.GetFileName(capture.FilePath),
        Kind = capture.Mode == WindowsCaptureMode.OcrDirect ? "ocr" : "image",
        CreatedAtIso = capture.CreatedAtIso, ByteCount = capture.ByteCount,
        Width = capture.Width, Height = capture.Height, ProviderId = "local",
        OcrText = capture.ExtractedText is null ? null : PiiScanner.Scan(capture.ExtractedText).RedactedText,
    });

    public VaultEntry Register(WindowsRecordingSummary clip) => Upsert(new VaultEntry
    {
        Id = Guid.NewGuid().ToString("N"), FilePath = clip.FilePath, FileName = Path.GetFileName(clip.FilePath),
        Kind = "video", CreatedAtIso = DateTimeOffset.UtcNow.ToString("O"), ByteCount = clip.ByteCount,
        DurationSeconds = clip.DurationSeconds, ProviderId = "local",
    });

    public VaultEntry Upsert(VaultEntry entry, bool requireExisting = false) => WithCatalog(() =>
    {
        var items = Read();
        int index = items.FindIndex(e => e.Id == entry.Id);
        if ((index < 0 && requireExisting) || (index >= 0 && items[index].Revision != entry.Revision))
            throw new InvalidOperationException("Capture changed. Refresh and review the selection again.");
        if (index < 0) items.Insert(0, entry);
        else items[index] = entry = entry with { Revision = checked(entry.Revision + 1) };
        AtomicJsonFile.SaveAtomic(FilePath, items);
        return entry;
    });

    public bool Delete(string entryId, long? expectedRevision = null) => WithCatalog(() =>
    {
        var items = Read();
        var removed = items.RemoveAll(e => e.Id == entryId && (expectedRevision is null || e.Revision == expectedRevision)) > 0;
        if (removed)
        {
            var grant = AtomicJsonFile.LoadOrDefault<VaultGrant?>(GrantPath, null);
            if (grant?.Sources?.Any(source => source?.Id == entryId) == true) File.Delete(GrantPath);
            AtomicJsonFile.SaveAtomic(FilePath, items);
        }
        return removed;
    });

    public void Grant(IReadOnlyList<VaultEntry> entries, DateTimeOffset now) => WithCatalog(() =>
    {
        var brief = VaultWorkspace.Brief(entries);
        VaultWorkspace.Resolve(Read(), brief.Sources);
        AtomicJsonFile.SaveAtomic(GrantPath, new VaultGrant(now.AddMinutes(30), brief.Sources));
        return true;
    });

    public void Revoke() => WithCatalog(() => { File.Delete(GrantPath); return true; });

    public IReadOnlyList<VaultEntry> Granted() => WithCatalog<IReadOnlyList<VaultEntry>>(() =>
    {
        var grant = AtomicJsonFile.LoadOrDefault<VaultGrant?>(GrantPath, null);
        if (grant?.Sources is null || grant.ExpiresAt <= DateTimeOffset.UtcNow) return [];
        try { return VaultWorkspace.Resolve(Read(), grant.Sources); }
        catch (InvalidOperationException) { return []; }
    });

    public IReadOnlyList<VaultEntry> Search(string? query = null, string? kind = null, string? providerId = null)
    {
        IEnumerable<VaultEntry> items = Load();
        if (string.Equals(kind, "kept", StringComparison.OrdinalIgnoreCase)) items = items.Where(e => e.IsKept);
        else if (!string.IsNullOrWhiteSpace(kind) && !string.Equals(kind, "all", StringComparison.OrdinalIgnoreCase))
        {
            items = items.Where(e => string.Equals(e.Kind, kind, StringComparison.OrdinalIgnoreCase));
        }
        if (!string.IsNullOrWhiteSpace(providerId) && !string.Equals(providerId, "all", StringComparison.OrdinalIgnoreCase))
        {
            items = items.Where(e => string.Equals(e.ProviderId, providerId, StringComparison.OrdinalIgnoreCase));
        }
        if (!string.IsNullOrWhiteSpace(query))
        {
            items = items.Where(e => VaultWorkspace.Match(e, query).Length > 0);
        }
        return items.ToArray();
    }
}

public sealed class PipelineStore
{
    public string FilePath { get; }

    public PipelineStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "pipelines.json");
    }

    public IReadOnlyList<PipelineDefinition> Load()
        => AtomicJsonFile.LoadOrDefault<List<PipelineDefinition>>(FilePath, []);

    public void Save(IEnumerable<PipelineDefinition> pipelines)
        => AtomicJsonFile.SaveAtomic(FilePath, pipelines.ToList());
}

public sealed record PersistedHotkeyState(
    string Preset = "ferro",
    Dictionary<string, string>? Overrides = null);

public sealed class HotkeysStore
{
    public string FilePath { get; }

    public HotkeysStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "hotkeys.json");
    }

    public PersistedHotkeyState Load()
        => AtomicJsonFile.LoadOrDefault(FilePath, new PersistedHotkeyState());

    public void Save(PersistedHotkeyState state)
        => AtomicJsonFile.SaveAtomic(FilePath, state);

    public HotkeyAndTrayHost BuildHost()
    {
        var state = Load();
        var preset = ParsePreset(state.Preset);
        var host = new HotkeyAndTrayHost(preset);
        if (state.Overrides is not null)
        {
            foreach (var (actionId, shortcut) in state.Overrides)
            {
                var binding = host.Bindings.FirstOrDefault(b =>
                    string.Equals(b.ActionId, actionId, StringComparison.OrdinalIgnoreCase));
                if (binding is not null)
                {
                    host.UpdateBinding(binding.Action, shortcut);
                }
            }
        }
        return host;
    }

    public static HotkeyPreset ParsePreset(string? raw) => (raw ?? string.Empty).Trim().ToLowerInvariant() switch
    {
        "macos" or "macosnative" or "macos_native" => HotkeyPreset.MacosNative,
        "cleanshot" => HotkeyPreset.CleanShot,
        "sharex" => HotkeyPreset.ShareX,
        _ => HotkeyPreset.Ferro,
    };
}

public sealed class AuditLogStore
{
    private readonly object _gate = new();
    public string FilePath { get; }

    public AuditLogStore(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "audit.jsonl");
    }

    public void Append(AuditLogEntry entry)
    {
        var line = JsonSerializer.Serialize(entry, new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            WriteIndented = false,
        });
        lock (_gate)
        {
            var dir = Path.GetDirectoryName(FilePath);
            if (!string.IsNullOrWhiteSpace(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(FilePath, line + Environment.NewLine);
        }
    }

    public IReadOnlyList<AuditLogEntry> ReadRecent(int limit = 50)
    {
        if (limit <= 0 || !File.Exists(FilePath)) return Array.Empty<AuditLogEntry>();
        try
        {
            var lines = File.ReadAllLines(FilePath);
            var outList = new List<AuditLogEntry>(Math.Min(limit, lines.Length));
            for (var i = lines.Length - 1; i >= 0 && outList.Count < limit; i--)
            {
                var raw = lines[i].Trim();
                if (raw.Length == 0) continue;
                var entry = JsonSerializer.Deserialize<AuditLogEntry>(raw, AtomicJsonFile.SerializerOptions);
                if (entry is not null) outList.Add(entry);
            }
            return outList;
        }
        catch (IOException)
        {
            return Array.Empty<AuditLogEntry>();
        }
        catch (JsonException)
        {
            return Array.Empty<AuditLogEntry>();
        }
    }
}

/// <summary>
/// Routes file activations (MSIX <c>uap:FileTypeAssociation</c> or command-line paths)
/// directly to Image Studio or Video Studio.
/// </summary>
public static class FileActivationRouter
{
    public static readonly IReadOnlySet<string> ImageExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp",
    };

    public static readonly IReadOnlySet<string> VideoExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        ".mp4", ".mov",
    };

    public static string? ResolveTargetScreen(string? filePath)
    {
        if (string.IsNullOrWhiteSpace(filePath)) return null;
        var ext = Path.GetExtension(filePath.Trim());
        if (ImageExtensions.Contains(ext)) return "studio_image";
        if (VideoExtensions.Contains(ext)) return "studio_video";
        return null;
    }

    public static bool IsImageFile(string? filePath)
        => !string.IsNullOrWhiteSpace(filePath) && ImageExtensions.Contains(Path.GetExtension(filePath.Trim()));

    public static bool IsVideoFile(string? filePath)
        => !string.IsNullOrWhiteSpace(filePath) && VideoExtensions.Contains(Path.GetExtension(filePath.Trim()));
}
