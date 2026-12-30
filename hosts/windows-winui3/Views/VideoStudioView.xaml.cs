using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace FerroCapture.Windows.Views;

public sealed partial class VideoStudioView : UserControl
{
    private readonly IWindowsCaptureEngine _engine;
    private readonly IClipboardService _clipboard;
    private readonly Func<WindowsAppSettings> _getSettings;
    private string? _loadedPath;

    public VideoStudioView(
        IWindowsCaptureEngine engine,
        IClipboardService clipboard,
        Func<WindowsAppSettings> getSettings)
    {
        InitializeComponent();
        _engine = engine;
        _clipboard = clipboard;
        _getSettings = getSettings;
    }

    public void LoadVideo(string filePath)
    {
        if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath))
        {
            VideoStatus.Text = "Video file not found.";
            return;
        }
        _loadedPath = filePath;
        VideoPathBox.Text = filePath;
        var bytes = new FileInfo(filePath).Length;
        VideoStatus.Text = $"Loaded {Path.GetFileName(filePath)} ({bytes / 1024.0:F0} KB).";
    }

    private void OnLoadClick(object sender, RoutedEventArgs e)
        => LoadVideo(VideoPathBox.Text.Trim());

    private void OnCopyFileClick(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(_loadedPath) || !File.Exists(_loadedPath))
        {
            VideoStatus.Text = "Load a video file before copying.";
            return;
        }
        var ok = _clipboard.CopyFileDrop([_loadedPath]);
        VideoStatus.Text = ok ? "Copied video file to clipboard." : "Clipboard copy unavailable.";
    }

    private async void OnToggleRecordClick(object sender, RoutedEventArgs e)
    {
        try
        {
            var settings = _getSettings();
            if (!_engine.IsRecording)
            {
                var codec = settings.VideoCodec.Contains("HEVC", StringComparison.OrdinalIgnoreCase)
                    ? WindowsVideoCodec.Hevc
                    : WindowsVideoCodec.H264;
                await _engine.StartRecordingAsync(new WindowsRecordingConfig(
                    null, null, null,
                    FrameRate: settings.VideoFps.StartsWith("30", StringComparison.Ordinal) ? 30 : 60,
                    Codec: codec,
                    SystemAudioWasapiLoopback: settings.SystemAudioOn,
                    MicrophoneWasapi: settings.MicOn,
                    ReplayBufferSeconds: settings.ReplaySeconds));
                RecordBtn.Content = "Stop Recording";
                PauseBtn.IsEnabled = true;
                PauseBtn.Content = "Pause";
                VideoStatus.Text = "Recording started.";
            }
            else
            {
                var summary = await _engine.StopRecordingAsync();
                RecordBtn.Content = "Start Recording";
                PauseBtn.IsEnabled = false;
                LoadVideo(summary.FilePath);
                if (settings.AutoCopyVideoToClipboard && File.Exists(summary.FilePath))
                {
                    _ = _clipboard.CopyFileDrop([summary.FilePath]);
                }
            }
        }
        catch (Exception ex)
        {
            VideoStatus.Text = ex.Message;
        }
    }

    private async void OnPauseResumeClick(object sender, RoutedEventArgs e)
    {
        try
        {
            await _engine.PauseOrResumeRecordingAsync();
            PauseBtn.Content = _engine.IsRecordingPaused ? "Resume" : "Pause";
            VideoStatus.Text = _engine.IsRecordingPaused ? "Recording paused." : "Recording resumed.";
        }
        catch (Exception ex)
        {
            VideoStatus.Text = ex.Message;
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
            LoadVideo(summary.FilePath);
        }
        catch (Exception ex)
        {
            VideoStatus.Text = ex.Message;
        }
    }
}
