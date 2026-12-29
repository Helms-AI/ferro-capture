using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace FerroCapture.Windows;

/// <summary>
/// Canonical <c>@ferro/theme@1</c> token palette matching macOS SwiftUI and pure-Ferro core 1:1.
/// </summary>
public sealed record FerroThemeTokens(
    string Id,
    string Name,
    bool IsDark,
    string BgCanvas,
    string BgSurface,
    string BgElevated,
    string BorderSubtle,
    string BorderStrong,
    string TextPrimary,
    string TextSecondary,
    string TextMuted,
    string Accent,
    string AccentFg,
    string Success,
    string Warning,
    string Danger)
{
    public int RadiusSm => Id == "high-contrast" ? 2 : 4;
    public int RadiusMd => Id == "high-contrast" ? 4 : 8;
}

/// <summary>
/// All 6 official <c>@ferro/theme@1</c> themes shared identically across macOS, Windows, and Linux.
/// </summary>
public static class FerroThemeCatalog
{
    public static readonly IReadOnlyList<FerroThemeTokens> All =
    [
        new("ferro", "Ferro", true, "#0b0d12", "#131720", "#1c212e", "#272e3f", "#3e4860", "#f1f5f9", "#a1adbf", "#7c879b", "#dc2626", "#ffffff", "#34d399", "#fbbf24", "#f87171"),
        new("ferro-light", "Ferro Light", false, "#f8fafc", "#ffffff", "#f1f5f9", "#e2e8f0", "#94a3b8", "#0f172a", "#475569", "#64748b", "#b91c1c", "#ffffff", "#15803d", "#b45309", "#b91c1c"),
        new("obsidian", "Obsidian", true, "#0b0f17", "#121826", "#1b2436", "#243047", "#3b4c6e", "#e6edf3", "#9fb0c8", "#7c8ea8", "#38bdf8", "#08121f", "#34d399", "#fbbf24", "#f87171"),
        new("paper", "Paper", false, "#f8fafc", "#ffffff", "#f1f5f9", "#e2e8f0", "#94a3b8", "#0f172a", "#475569", "#64748b", "#1d4ed8", "#ffffff", "#15803d", "#b45309", "#b91c1c"),
        new("helms", "Helms", true, "#090d16", "#111827", "#1c2538", "#263248", "#3f5273", "#f1f5f9", "#a5b4cf", "#7b8ba6", "#60a5fa", "#07101f", "#22c55e", "#f59e0b", "#ef4444"),
        new("high-contrast", "High Contrast", true, "#000000", "#0a0a0a", "#161616", "#767676", "#ffffff", "#ffffff", "#e5e5e5", "#cccccc", "#ffd400", "#000000", "#4ade80", "#fde047", "#ff6b6b"),
    ];

    public static FerroThemeTokens Resolve(string themeId)
        => All.FirstOrDefault(t => string.Equals(t.Id, themeId, StringComparison.Ordinal)) ?? All[0];
}

public sealed record CoreIrThemeSummary(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("is_dark")] bool IsDark,
    [property: JsonPropertyName("bg_canvas")] string BgCanvas,
    [property: JsonPropertyName("bg_surface")] string BgSurface,
    [property: JsonPropertyName("text_primary")] string TextPrimary,
    [property: JsonPropertyName("accent")] string Accent);

public sealed record CoreIrPayload(
    [property: JsonPropertyName("schema_version")] int SchemaVersion,
    [property: JsonPropertyName("renderer")] string Renderer,
    [property: JsonPropertyName("contract_id")] string ContractId,
    [property: JsonPropertyName("dir")] string Direction,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("theme")] CoreIrThemeSummary Theme,
    [property: JsonPropertyName("slots")] IReadOnlyList<string> Slots);

public sealed record CoreRenderEnvelope(
    [property: JsonPropertyName("kind")] string Kind,
    [property: JsonPropertyName("screen")] string Screen,
    [property: JsonPropertyName("pillar")] string Pillar,
    [property: JsonPropertyName("theme")] string Theme,
    [property: JsonPropertyName("audit_ok")] bool AuditOk,
    [property: JsonPropertyName("ir")] CoreIrPayload? Ir);

/// <summary>
/// Typed commands accepted by the pure-Ferro <c>ferro-capture-core</c> binary over <c>stdio_ndjson</c>.
/// Matches <c>src/main.ferro</c> verbatim.
/// </summary>
public sealed record CoreBridgeCommand(
    [property: JsonPropertyName("op")] string Op,
    [property: JsonPropertyName("screen")] string? Screen = null,
    [property: JsonPropertyName("theme_id")] string? ThemeId = null,
    [property: JsonPropertyName("id")] string? Id = null,
    [property: JsonPropertyName("value")] string? Value = null)
{
    public static CoreBridgeCommand Navigate(string screen) => new("nav", Screen: screen);
    public static CoreBridgeCommand SetTheme(string themeId) => new("theme", ThemeId: themeId);
    public static CoreBridgeCommand Toggle(string controlId) => new("toggle", Id: controlId);
    public static CoreBridgeCommand Select(string controlId, string value) => new("select", Id: controlId, Value: value);
    public static CoreBridgeCommand Action(string actionId) => new("action", Id: actionId);
    public static CoreBridgeCommand Quit() => new("quit");
}

/// <summary>
/// Canonical 11 screens emitted by <c>ferro-capture-core</c> (<c>windows-x86_64</c>).
/// </summary>
public static class FerroScreens
{
    public static readonly IReadOnlyList<string> All =
    [
        "capture_hub",
        "studio_image",
        "studio_video",
        "vault",
        "pipelines",
        "ai_studio",
        "settings_hotkeys",
        "settings_capture",
        "settings_storage",
        "settings_appearance",
        "settings_mcp",
    ];
}

/// <summary>
/// <c>stdio_ndjson</c> bridge driving the cross-compiled pure-Ferro <c>ferro-capture-core</c> binary on Windows x64.
/// </summary>
public sealed class FerroCoreBridge : IDisposable
{
    public const string TargetTriple = "windows-x86_64";
    public const string DefaultCoreArtifactName = "ferro-capture-core.exe";
    public const string DefaultCoreObjectName = "ferro-capture-core-win64.obj";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        PropertyNameCaseInsensitive = true,
    };

    private Process? _process;
    private readonly SemaphoreSlim _ioGate = new(1, 1);

    public FerroThemeTokens ActiveTheme { get; private set; } = FerroThemeCatalog.All[0];
    public CoreRenderEnvelope? LastEnvelope { get; private set; }
    public bool IsRunning => _process is { HasExited: false };

    public static string ResolveDefaultCorePath(string? baseDirectory = null)
    {
        var root = baseDirectory ?? AppContext.BaseDirectory;
        var candidate = Path.Combine(root, DefaultCoreArtifactName);
        if (File.Exists(candidate)) return candidate;
        return Path.GetFullPath(Path.Combine(root, "..", "..", "..", "..", "..", ".build", DefaultCoreArtifactName));
    }

    public async Task<CoreRenderEnvelope?> StartAsync(
        string coreBinaryPath,
        string screen = "capture_hub",
        string theme = "ferro",
        CancellationToken ct = default)
    {
        if (!File.Exists(coreBinaryPath))
        {
            throw new FileNotFoundException(
                $"ferro-capture-core binary not found for {TargetTriple}. Link {DefaultCoreObjectName} into {DefaultCoreArtifactName}.",
                coreBinaryPath);
        }

        ActiveTheme = FerroThemeCatalog.Resolve(theme);
        var psi = new ProcessStartInfo
        {
            FileName = coreBinaryPath,
            Arguments = $"--stdio --screen {screen} --theme {ActiveTheme.Id}",
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        _process = Process.Start(psi);
        return await ReadEnvelopeAsync(ct).ConfigureAwait(false);
    }

    public Task<CoreRenderEnvelope?> NavigateAsync(string screen, CancellationToken ct = default)
        => SendAsync(CoreBridgeCommand.Navigate(screen), ct);

    public async Task<CoreRenderEnvelope?> SetThemeAsync(string themeId, CancellationToken ct = default)
    {
        ActiveTheme = FerroThemeCatalog.Resolve(themeId);
        return await SendAsync(CoreBridgeCommand.SetTheme(ActiveTheme.Id), ct).ConfigureAwait(false);
    }

    public Task<CoreRenderEnvelope?> ToggleAsync(string controlId, CancellationToken ct = default)
        => SendAsync(CoreBridgeCommand.Toggle(controlId), ct);

    public Task<CoreRenderEnvelope?> SelectAsync(string controlId, string value, CancellationToken ct = default)
        => SendAsync(CoreBridgeCommand.Select(controlId, value), ct);

    public Task<CoreRenderEnvelope?> SendActionAsync(string actionId, CancellationToken ct = default)
        => SendAsync(CoreBridgeCommand.Action(actionId), ct);

    public async Task<CoreRenderEnvelope?> SendAsync(CoreBridgeCommand command, CancellationToken ct = default)
    {
        if (_process is null || _process.HasExited) return null;

        await _ioGate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            var payload = JsonSerializer.Serialize(command, JsonOptions);
            await _process.StandardInput.WriteLineAsync(payload.AsMemory(), ct).ConfigureAwait(false);
            await _process.StandardInput.FlushAsync(ct).ConfigureAwait(false);
            return await ReadEnvelopeUnlockedAsync(ct).ConfigureAwait(false);
        }
        finally
        {
            _ioGate.Release();
        }
    }

    private async Task<CoreRenderEnvelope?> ReadEnvelopeAsync(CancellationToken ct)
    {
        await _ioGate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            return await ReadEnvelopeUnlockedAsync(ct).ConfigureAwait(false);
        }
        finally
        {
            _ioGate.Release();
        }
    }

    private async Task<CoreRenderEnvelope?> ReadEnvelopeUnlockedAsync(CancellationToken ct)
    {
        if (_process is null) return null;
        var line = await _process.StandardOutput.ReadLineAsync(ct).ConfigureAwait(false);
        if (string.IsNullOrWhiteSpace(line)) return null;
        var env = JsonSerializer.Deserialize<CoreRenderEnvelope>(line, JsonOptions);
        if (env is not null)
        {
            LastEnvelope = env;
            ActiveTheme = FerroThemeCatalog.Resolve(env.Theme);
        }
        return env;
    }

    public void Dispose()
    {
        if (_process is { HasExited: false })
        {
            try
            {
                _process.StandardInput.WriteLine(JsonSerializer.Serialize(CoreBridgeCommand.Quit(), JsonOptions));
                _process.StandardInput.Flush();
                if (!_process.WaitForExit(1000))
                {
                    _process.Kill(entireProcessTree: true);
                }
            }
            catch (IOException)
            {
                _process.Kill(entireProcessTree: true);
            }
        }
        _process?.Dispose();
        _ioGate.Dispose();
    }
}
