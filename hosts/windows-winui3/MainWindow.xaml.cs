using FerroCapture.Windows.Views;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace FerroCapture.Windows;

/// <summary>
/// Main frameless WinUI 3 shell hosting all FerroCapture screens, live 6-theme token switching,
/// settings persistence, capture defaults (auto-open/auto-copy), and file activation routing.
/// </summary>
public sealed partial class MainWindow : Window
{
    private readonly WindowsSettingsStore _settingsStore = new();
    private readonly McpPolicyStore _policyStore = new();
    private readonly VaultIndexStore _vaultStore = new();
    private readonly PipelineStore _pipelineStore = new();
    private readonly AuditLogStore _auditStore = new();
    private readonly IWindowsCaptureEngine _captureEngine = new WindowsCaptureEngine();
    private readonly IClipboardService _clipboard = new WindowsClipboardHelper();
    private readonly StorageProviderClient _storageClient = new(new CredentialLockerSecretStore());
    private readonly HotkeyAndTrayHost _hotkeyHost = new();

    private readonly CaptureHubView _captureHubView;
    private readonly ImageStudioView _imageStudioView;
    private readonly VideoStudioView _videoStudioView;
    private readonly VaultView _vaultView;
    private readonly PipelinesView _pipelinesView;
    private readonly AiStudioView _aiStudioView;
    private readonly SettingsView _settingsView;

    private WindowsAppSettings _settings;
    private string _activeScreen = "capture_hub";

    public MainWindow()
    {
        InitializeComponent();
        _settings = _settingsStore.Load();

        _captureHubView = new CaptureHubView(_captureEngine, _vaultStore, _clipboard, () => _settings, HandleCaptureCreated, HandleRecordingCreated, ShowScreen);
        _imageStudioView = new ImageStudioView(_captureEngine, _clipboard);
        _videoStudioView = new VideoStudioView(_captureEngine, _clipboard, () => _settings);
        _vaultView = new VaultView(_vaultStore, OpenActivatedFile, () => ShowScreen("capture_hub"));
        _pipelinesView = new PipelinesView(_pipelineStore);
        _aiStudioView = new AiStudioView(_captureEngine);
        _settingsView = new SettingsView(
            _settingsStore,
            _policyStore,
            _auditStore,
            _storageClient,
            _hotkeyHost,
            () => _settings,
            ApplyUpdatedSettings);

        ApplyTheme(_settings.ThemeId);
        UpdateStatusBar();
        ShowScreen("capture_hub");
    }

    public void OpenActivatedFile(string filePath)
    {
        var target = FileActivationRouter.ResolveTargetScreen(filePath);
        if (target == "studio_image")
        {
            _imageStudioView.LoadImage(filePath);
            ShowScreen("studio_image");
        }
        else if (target == "studio_video")
        {
            _videoStudioView.LoadVideo(filePath);
            ShowScreen("studio_video");
        }
    }

    private void HandleCaptureCreated(WindowsCaptureArtifact artifact)
    {
        var entry = new VaultEntry
        {
            Id = Guid.NewGuid().ToString("N")[..12],
            FileName = Path.GetFileName(artifact.FilePath),
            FilePath = artifact.FilePath,
            Kind = artifact.Mode == WindowsCaptureMode.OcrDirect ? "ocr" : "image",
            CreatedAtIso = artifact.CreatedAtIso,
            ByteCount = artifact.ByteCount,
            Width = artifact.Width,
            Height = artifact.Height,
            OcrText = artifact.ExtractedText,
            ProviderId = _settings.DefaultProviderId,
        };
        _vaultStore.Upsert(entry);
        _vaultView.Refresh();

        if (_settings.OpenInEditorAfterCapture)
        {
            _imageStudioView.LoadImage(artifact.FilePath);
            ShowScreen("studio_image");
        }
    }

    private void HandleRecordingCreated(WindowsRecordingSummary summary)
    {
        var entry = new VaultEntry
        {
            Id = Guid.NewGuid().ToString("N")[..12],
            FileName = Path.GetFileName(summary.FilePath),
            FilePath = summary.FilePath,
            Kind = "video",
            CreatedAtIso = DateTimeOffset.UtcNow.ToString("O"),
            ByteCount = summary.ByteCount,
            DurationSeconds = summary.DurationSeconds,
            ProviderId = _settings.DefaultProviderId,
        };
        _vaultStore.Upsert(entry);
        _vaultView.Refresh();

        if (_settings.AutoCopyVideoToClipboard && File.Exists(summary.FilePath))
        {
            _ = _clipboard.CopyFileDrop([summary.FilePath]);
        }

        if (_settings.OpenVideoInEditorAfterRecording)
        {
            _videoStudioView.LoadVideo(summary.FilePath);
            ShowScreen("studio_video");
        }
    }

    private void ApplyUpdatedSettings(WindowsAppSettings updated)
    {
        _settings = updated;
        _settingsStore.Save(updated);
        ApplyTheme(updated.ThemeId);
        UpdateStatusBar();
    }

    private void ApplyTheme(string themeId)
    {
        var tokens = FerroThemeCatalog.Resolve(themeId);
        RootShell.Background = new SolidColorBrush(ParseHex(tokens.BgCanvas));
        SetBrush("FerroBgCanvas", tokens.BgCanvas);
        SetBrush("FerroBgSurface", tokens.BgSurface);
        SetBrush("FerroBgElevated", tokens.BgElevated);
        SetBrush("FerroBorderSubtle", tokens.BorderSubtle);
        SetBrush("FerroBorderStrong", tokens.BorderStrong);
        SetBrush("FerroTextPrimary", tokens.TextPrimary);
        SetBrush("FerroTextSecondary", tokens.TextSecondary);
        SetBrush("FerroTextMuted", tokens.TextMuted);
        SetBrush("FerroAccent", tokens.Accent);
        SetBrush("FerroAccentFg", tokens.AccentFg);
        SetBrush("FerroSuccess", tokens.Success);
        SetBrush("FerroWarning", tokens.Warning);
        SetBrush("FerroDanger", tokens.Danger);
        UpdateNavButtonStyles();
    }

    private void SetBrush(string key, string hex)
    {
        if (RootShell.Resources.TryGetValue(key, out var obj) && obj is SolidColorBrush brush)
        {
            brush.Color = ParseHex(hex);
        }
    }

    private static Color ParseHex(string hex)
    {
        var clean = hex.TrimStart('#');
        if (clean.Length != 6) return Color.FromArgb(255, 11, 13, 18);
        var r = Convert.ToByte(clean[..2], 16);
        var g = Convert.ToByte(clean[2..4], 16);
        var b = Convert.ToByte(clean[4..6], 16);
        return Color.FromArgb(255, r, g, b);
    }

    private void UpdateStatusBar()
    {
        if (_captureEngine.IsRecording)
        {
            ReplayStatusText.Text = _captureEngine.IsRecordingPaused ? "Recording paused" : "Recording";
        }
        else if (_captureEngine.IsRollingReplayActive)
        {
            ReplayStatusText.Text = $"Replay {_settings.ReplaySeconds}s active";
        }
        else
        {
            ReplayStatusText.Text = $"Replay {_settings.ReplaySeconds}s";
        }
    }

    public void ShowScreen(string screen)
    {
        _activeScreen = screen;
        switch (screen)
        {
            case "studio_image":
                SubBarTitle.Text = "Image Studio";
                SubBarSubtitle.Text = "Open, OCR, copy, and export local captures";
                WorkspaceContent.Content = _imageStudioView;
                break;
            case "studio_video":
                SubBarTitle.Text = "Video Studio";
                SubBarSubtitle.Text = "Segmented recording, pause/resume, and rolling replay";
                WorkspaceContent.Content = _videoStudioView;
                break;
            case "vault":
                SubBarTitle.Text = "Vault";
                SubBarSubtitle.Text = "Local index of real captures and recordings";
                _vaultView.Refresh();
                WorkspaceContent.Content = _vaultView;
                break;
            case "pipelines":
                SubBarTitle.Text = "Pipelines";
                SubBarSubtitle.Text = "Persisted automation workflows (pipelines.json)";
                _pipelinesView.Refresh();
                WorkspaceContent.Content = _pipelinesView;
                break;
            case "ai_studio":
                SubBarTitle.Text = "AI Studio";
                SubBarSubtitle.Text = "Offline PII redaction & OCR context builder";
                WorkspaceContent.Content = _aiStudioView;
                break;
            case "settings":
                SubBarTitle.Text = "Settings";
                SubBarSubtitle.Text = "Hotkeys · Capture & Audio · Storage · Appearance · CLI/MCP";
                _settingsView.Refresh();
                WorkspaceContent.Content = _settingsView;
                break;
            default:
                _activeScreen = "capture_hub";
                SubBarTitle.Text = "Capture Hub";
                SubBarSubtitle.Text = "WGC · Media Foundation · Windows.Media.Ocr";
                _captureHubView.Refresh();
                WorkspaceContent.Content = _captureHubView;
                break;
        }
        UpdateNavButtonStyles();
    }

    private void UpdateNavButtonStyles()
    {
        var elevated = RootShell.Resources["FerroBgElevated"] as SolidColorBrush;
        var primary = RootShell.Resources["FerroTextPrimary"] as SolidColorBrush;
        var secondary = RootShell.Resources["FerroTextSecondary"] as SolidColorBrush;
        var border = RootShell.Resources["FerroBorderSubtle"] as SolidColorBrush;
        var transparent = new SolidColorBrush(Color.FromArgb(0, 0, 0, 0));

        SetNavStyle(NavCaptureBtn, _activeScreen == "capture_hub", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavImageStudioBtn, _activeScreen == "studio_image", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavVideoStudioBtn, _activeScreen == "studio_video", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavVaultBtn, _activeScreen == "vault", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavPipelinesBtn, _activeScreen == "pipelines", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavAiBtn, _activeScreen == "ai_studio", elevated, primary, secondary, border, transparent);
        SetNavStyle(NavSettingsBtn, _activeScreen == "settings", elevated, primary, secondary, border, transparent);
    }

    private static void SetNavStyle(
        Button btn,
        bool isActive,
        SolidColorBrush? elevated,
        SolidColorBrush? primary,
        SolidColorBrush? secondary,
        SolidColorBrush? border,
        SolidColorBrush transparent)
    {
        btn.Background = isActive ? elevated : transparent;
        btn.Foreground = isActive ? primary : secondary;
        btn.BorderBrush = isActive ? border : transparent;
        btn.BorderThickness = new Thickness(isActive ? 1 : 0);
    }

    private void OnNavCaptureClick(object sender, RoutedEventArgs e) => ShowScreen("capture_hub");
    private void OnNavImageStudioClick(object sender, RoutedEventArgs e) => ShowScreen("studio_image");
    private void OnNavVideoStudioClick(object sender, RoutedEventArgs e) => ShowScreen("studio_video");
    private void OnNavVaultClick(object sender, RoutedEventArgs e) => ShowScreen("vault");
    private void OnNavPipelinesClick(object sender, RoutedEventArgs e) => ShowScreen("pipelines");
    private void OnNavAiClick(object sender, RoutedEventArgs e) => ShowScreen("ai_studio");
    private void OnNavSettingsClick(object sender, RoutedEventArgs e) => ShowScreen("settings");

    private async void OnPrimaryCaptureClick(object sender, RoutedEventArgs e)
    {
        await _captureHubView.TriggerDisplayCaptureAsync();
        UpdateStatusBar();
    }
}
