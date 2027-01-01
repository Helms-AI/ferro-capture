using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace FerroCapture.Windows.Views;

public sealed partial class CaptureHubView : UserControl
{
    private readonly IWindowsCaptureEngine _engine;
    private readonly VaultIndexStore _vaultStore;
    private readonly IClipboardService _clipboard;
    private readonly Func<WindowsAppSettings> _getSettings;
    private readonly Action<WindowsCaptureArtifact> _onCapture;
    private readonly Action<WindowsRecordingSummary> _onRecording;
    private readonly Action<VaultEntry> _inspect;

    public CaptureHubView(
        IWindowsCaptureEngine engine,
        VaultIndexStore vaultStore,
        IClipboardService clipboard,
        Func<WindowsAppSettings> getSettings,
        Action<WindowsCaptureArtifact> onCapture,
        Action<WindowsRecordingSummary> onRecording,
        Action<VaultEntry> inspect)
    {
        InitializeComponent();
        _engine = engine;
        _vaultStore = vaultStore;
        _clipboard = clipboard;
        _getSettings = getSettings;
        _onCapture = onCapture;
        _onRecording = onRecording;
        _inspect = inspect;
        Refresh();
    }

    public void Refresh()
    {
        VaultEntry[] items;
        try { items = _vaultStore.Load().Take(8).ToArray(); }
        catch (Exception error)
        {
            RecentList.Visibility = Visibility.Collapsed;
            EmptyStateText.Visibility = Visibility.Collapsed;
            StatusMessage.Text = $"Unable to read Vault. {error.Message}";
            return;
        }
        if (items.Length == 0)
        {
            EmptyStateText.Visibility = Visibility.Visible;
            RecentList.Visibility = Visibility.Collapsed;
        }
        else
        {
            EmptyStateText.Visibility = Visibility.Collapsed;
            RecentList.Visibility = Visibility.Visible;
            RecentList.ItemsSource = items;
        }

        RecordToggleBtn.Content = _engine.IsRecording ? "Stop Recording" : "Start Recording";
        PauseResumeBtn.IsEnabled = _engine.IsRecording;
        PauseResumeBtn.Content = _engine.IsRecordingPaused ? "Resume" : "Pause";
        ReplayToggleBtn.Content = _engine.IsRollingReplayActive ? "Stop Rolling Replay" : "Start Rolling Replay";
    }

    public async Task TriggerDisplayCaptureAsync()
    {
        await RunCaptureAsync(WindowsCaptureMode.Display);
    }

    private void OnInspectCapture(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is VaultEntry item) _inspect(item);
    }

    private async void OnCaptureDisplayClick(object sender, RoutedEventArgs e)
        => await RunCaptureAsync(WindowsCaptureMode.Display);

    private async void OnCaptureOcrClick(object sender, RoutedEventArgs e)
        => await RunCaptureAsync(WindowsCaptureMode.OcrDirect);

    private async Task RunCaptureAsync(WindowsCaptureMode mode)
    {
        try
        {
            var settings = _getSettings();
            var outDir = string.IsNullOrWhiteSpace(settings.LocalVaultPath)
                ? WindowsAppPaths.GetDefaultCapturesDirectory()
                : settings.LocalVaultPath;
            var artifact = await _engine.CaptureAsync(new WindowsCaptureRequest(
                Mode: mode,
                OutputDirectory: outDir,
                CountdownSeconds: settings.CountdownSeconds,
                HideDesktopIcons: settings.HideDesktopIcons,
                CopyToClipboard: settings.AutoCopyToClipboard));
            StatusMessage.Text = mode == WindowsCaptureMode.OcrDirect && !string.IsNullOrEmpty(artifact.ExtractedText)
                ? $"Captured and extracted {artifact.ExtractedText.Length} characters."
                : $"Saved {Path.GetFileName(artifact.FilePath)}.";
            _onCapture(artifact);
            Refresh();
        }
        catch (Exception ex)
        {
            StatusMessage.Text = ex.Message;
        }
    }

    private async void OnToggleRecordClick(object sender, RoutedEventArgs e)
    {
        try
        {
            var settings = _getSettings();
            if (!_engine.IsRecording)
            {
                await _engine.StartRecordingAsync(BuildRecordingConfig(settings));
                StatusMessage.Text = "Recording started.";
            }
            else
            {
                var summary = await _engine.StopRecordingAsync();
                StatusMessage.Text = $"Saved {Path.GetFileName(summary.FilePath)} ({summary.DurationSeconds:F1}s, {summary.SegmentCount} segment(s)).";
                _onRecording(summary);
            }
            Refresh();
        }
        catch (Exception ex)
        {
            StatusMessage.Text = ex.Message;
        }
    }

    private async void OnPauseResumeClick(object sender, RoutedEventArgs e)
    {
        try
        {
            await _engine.PauseOrResumeRecordingAsync();
            StatusMessage.Text = _engine.IsRecordingPaused ? "Recording paused." : "Recording resumed.";
            Refresh();
        }
        catch (Exception ex)
        {
            StatusMessage.Text = ex.Message;
        }
    }

    private async void OnToggleReplayClick(object sender, RoutedEventArgs e)
    {
        try
        {
            var settings = _getSettings();
            if (!_engine.IsRollingReplayActive)
            {
                await _engine.StartRollingReplayAsync(BuildRecordingConfig(settings));
                StatusMessage.Text = $"Rolling replay buffer active ({settings.ReplaySeconds}s window).";
            }
            else
            {
                await _engine.StopRollingReplayAsync();
                StatusMessage.Text = "Rolling replay buffer stopped.";
            }
            Refresh();
        }
        catch (Exception ex)
        {
            StatusMessage.Text = ex.Message;
        }
    }

    private async void OnSaveReplayClick(object sender, RoutedEventArgs e)
    {
        try
        {
            var settings = _getSettings();
            var outDir = string.IsNullOrWhiteSpace(settings.LocalVaultPath)
                ? WindowsAppPaths.GetDefaultCapturesDirectory()
                : settings.LocalVaultPath;
            var summary = await _engine.SaveRollingReplayAsync(outDir);
            StatusMessage.Text = $"Saved replay {Path.GetFileName(summary.FilePath)} ({summary.DurationSeconds:F1}s).";
            _onRecording(summary);
            _ = _clipboard;
            Refresh();
        }
        catch (Exception ex)
        {
            StatusMessage.Text = ex.Message;
        }
    }

    private static WindowsRecordingConfig BuildRecordingConfig(WindowsAppSettings settings)
    {
        var codec = settings.VideoCodec.Contains("HEVC", StringComparison.OrdinalIgnoreCase)
            ? WindowsVideoCodec.Hevc
            : WindowsVideoCodec.H264;
        var fps = settings.VideoFps.StartsWith("30", StringComparison.Ordinal) ? 30 : 60;
        return new WindowsRecordingConfig(
            Region: null,
            WindowHandle: null,
            DisplayId: null,
            FrameRate: fps,
            Codec: codec,
            SystemAudioWasapiLoopback: settings.SystemAudioOn,
            MicrophoneWasapi: settings.MicOn,
            ReplayBufferSeconds: settings.ReplaySeconds);
    }
}
