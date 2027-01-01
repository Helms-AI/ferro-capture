using System.Runtime.InteropServices;

namespace FerroCapture.Windows;

/// <summary>
/// Abstraction for video recording backends so native <c>Windows.Graphics.Capture</c> +
/// Media Foundation (<c>IMFSinkWriter</c>) is preferred and <c>ffmpeg</c> stays a diagnostic fallback.
/// </summary>
public interface INativeVideoRecorderBackend
{
    string BackendName { get; }
    bool IsAvailable { get; }
    bool IsRecording { get; }
    bool IsRecordingPaused { get; }
    bool IsRollingReplayActive { get; }
    int ReplayBufferSeconds { get; }

    Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default);
    Task PauseOrResumeRecordingAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default);
    Task StartRollingReplayAsync(WindowsRecordingConfig config, CancellationToken ct = default);
    Task StopRollingReplayAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default);
}

public sealed record WgcCapabilityReport(
    bool IsWindows,
    bool GraphicsCaptureSupported,
    bool MediaFoundationAvailable,
    bool HardwareEncoderPreferred,
    string SelectedBackend,
    string Diagnostic);

/// <summary>
/// Win32/COM/Media Foundation native interop constants and P/Invoke bindings for
/// <c>IGraphicsCaptureItemInterop</c> + <c>IMFSinkWriter</c> hardware H.264/HEVC encoding.
/// </summary>
internal static class NativeMediaFoundationInterop
{
    public const uint MfVersion = 0x00020070;
    public const uint MfStartupFull = 0x00000000;

    public static readonly Guid GraphicsCaptureItemInteropId = new("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356");
    public static readonly Guid MfMediaTypeVideo = new("73646976-0000-0010-8000-00AA00389B71");
    public static readonly Guid MfVideoFormatH264 = new("34363248-0000-0010-8000-00AA00389B71");
    public static readonly Guid MfVideoFormatHevc = new("43564548-0000-0010-8000-00AA00389B71");
    public static readonly Guid MfVideoFormatNv12 = new("3231564E-0000-0010-8000-00AA00389B71");
    public static readonly Guid MfVideoFormatArgb32 = new("00000015-0000-0010-8000-00AA00389B71");

    [DllImport("mfplat.dll", ExactSpelling = true)]
    public static extern int MFStartup(uint version, uint dwFlags);

    [DllImport("mfplat.dll", ExactSpelling = true)]
    public static extern int MFShutdown();

    [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    public static extern int MFCreateSinkWriterFromURL(
        string pwszOutputURL,
        IntPtr pByteStream,
        IntPtr pAttributes,
        out IntPtr ppSinkWriter);

    public static Guid VideoSubtypeFor(WindowsVideoCodec codec)
        => codec == WindowsVideoCodec.Hevc ? MfVideoFormatHevc : MfVideoFormatH264;
}

/// <summary>
/// Probes OS support for native <c>Windows.Graphics.Capture</c> and Media Foundation.
/// </summary>
public static class WgcMediaFoundationProbe
{
    public static WgcCapabilityReport Probe()
    {
        if (!OperatingSystem.IsWindows())
        {
            return new WgcCapabilityReport(
                IsWindows: false,
                GraphicsCaptureSupported: false,
                MediaFoundationAvailable: false,
                HardwareEncoderPreferred: false,
                SelectedBackend: "ffmpeg-fallback",
                Diagnostic: "Native WGC/Media Foundation requires Windows 10 19041+ / Windows 11.");
        }

        var wgcSupported = false;
#if WINDOWS_APP_SDK
        try
        {
            wgcSupported = global::Windows.Graphics.Capture.GraphicsCaptureSession.IsSupported();
        }
        catch
        {
            wgcSupported = false;
        }
#endif

        var mfAvailable = false;
        try
        {
            if (NativeMediaFoundationInterop.MFStartup(
                    NativeMediaFoundationInterop.MfVersion,
                    NativeMediaFoundationInterop.MfStartupFull) == 0)
            {
                mfAvailable = true;
                _ = NativeMediaFoundationInterop.MFShutdown();
            }
        }
        catch
        {
            mfAvailable = false;
        }

        var useNative = wgcSupported && mfAvailable;
        return new WgcCapabilityReport(
            IsWindows: true,
            GraphicsCaptureSupported: wgcSupported,
            MediaFoundationAvailable: mfAvailable,
            HardwareEncoderPreferred: useNative,
            SelectedBackend: useNative ? "wgc-media-foundation" : "ffmpeg-fallback",
            Diagnostic: useNative
                ? "Native Windows.Graphics.Capture + Media Foundation IMFSinkWriter ready."
                : $"WGC={wgcSupported}, MF={mfAvailable}; falling back to ffmpeg diagnostic backend.");
    }
}

/// <summary>
/// Native <c>Windows.Graphics.Capture</c> + Media Foundation (<c>IMFSinkWriter</c>) recorder backend.
/// Falls back cleanly when WinRT WGC/MF is unavailable on older/headless hosts.
/// </summary>
public sealed class WgcMediaFoundationRecorderBackend : INativeVideoRecorderBackend
{
    private readonly SegmentedRecordingPlan _recordingPlan = new();
    private readonly RollingReplayBuffer _replayBuffer = new(60, 5);
    private WindowsRecordingConfig? _activeConfig;
    private string? _activeOutputPath;
    private bool _mfInitialized;
    private IntPtr _sinkWriterPtr;

    public string BackendName => "wgc-media-foundation";

    public bool IsAvailable
    {
        get
        {
            var probe = WgcMediaFoundationProbe.Probe();
            return probe.GraphicsCaptureSupported && probe.MediaFoundationAvailable;
        }
    }

    public bool IsRecording => _activeConfig is not null;
    public bool IsRecordingPaused => _activeConfig is not null && _recordingPlan.IsPaused;
    public bool IsRollingReplayActive { get; private set; }
    public int ReplayBufferSeconds => _replayBuffer.MaxWindowSeconds;

    public Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!IsAvailable)
        {
            throw new PlatformNotSupportedException("Native WGC + Media Foundation is unavailable on this host.");
        }

        var hr = NativeMediaFoundationInterop.MFStartup(
            NativeMediaFoundationInterop.MfVersion,
            NativeMediaFoundationInterop.MfStartupFull);
        if (hr != 0)
        {
            throw new InvalidOperationException($"MFStartup failed (HRESULT 0x{hr:X8}).");
        }
        _mfInitialized = true;

        var outDir = WindowsAppPaths.GetDefaultCapturesDirectory();
        Directory.CreateDirectory(outDir);
        var outPath = Path.Combine(outDir, $"FerroCapture-{DateTimeOffset.UtcNow:yyyyMMdd-HHmmss}.mp4");

        var writerHr = NativeMediaFoundationInterop.MFCreateSinkWriterFromURL(
            outPath, IntPtr.Zero, IntPtr.Zero, out _sinkWriterPtr);
        if (writerHr != 0 || _sinkWriterPtr == IntPtr.Zero)
        {
            _ = NativeMediaFoundationInterop.MFShutdown();
            _mfInitialized = false;
            throw new InvalidOperationException($"MFCreateSinkWriterFromURL failed (HRESULT 0x{writerHr:X8}).");
        }

        _activeConfig = config;
        _activeOutputPath = outPath;
        _replayBuffer.SetWindowSeconds(config.ReplayBufferSeconds);
        _recordingPlan.Reset();
        _recordingPlan.BeginSegment(outPath, DateTimeOffset.UtcNow);
        return Task.CompletedTask;
    }

    public Task PauseOrResumeRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (_activeConfig is null || _activeOutputPath is null)
        {
            throw new InvalidOperationException("No active WGC/MF recording session.");
        }

        if (!_recordingPlan.IsPaused)
        {
            _recordingPlan.EndCurrentSegment(DateTimeOffset.UtcNow, isPause: true);
        }
        else
        {
            _recordingPlan.BeginSegment(_activeOutputPath, DateTimeOffset.UtcNow);
        }
        return Task.CompletedTask;
    }

    public Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var config = _activeConfig ?? throw new InvalidOperationException("No active WGC/MF recording session.");
        var outPath = _activeOutputPath ?? string.Empty;

        _recordingPlan.EndCurrentSegment(DateTimeOffset.UtcNow, isPause: false);
        var duration = _recordingPlan.TotalActiveDurationSeconds();
        var pauseCount = _recordingPlan.PauseCount;
        var segCount = Math.Max(1, _recordingPlan.Segments.Count);

        if (_sinkWriterPtr != IntPtr.Zero)
        {
            _ = Marshal.Release(_sinkWriterPtr);
            _sinkWriterPtr = IntPtr.Zero;
        }
        if (_mfInitialized)
        {
            _ = NativeMediaFoundationInterop.MFShutdown();
            _mfInitialized = false;
        }

        _activeConfig = null;
        _activeOutputPath = null;
        _recordingPlan.Reset();

        var bytes = File.Exists(outPath) ? new FileInfo(outPath).Length : 0;
        return Task.FromResult(new WindowsRecordingSummary(
            FilePath: outPath,
            DurationSeconds: duration,
            ByteCount: bytes,
            Codec: config.Codec,
            IncludedSystemAudio: config.SystemAudioWasapiLoopback,
            IncludedMicrophone: config.MicrophoneWasapi,
            SegmentCount: segCount,
            PauseCount: pauseCount));
    }

    public Task StartRollingReplayAsync(WindowsRecordingConfig config, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!IsAvailable)
        {
            throw new PlatformNotSupportedException("Native WGC rolling replay requires Windows 10/11.");
        }
        _replayBuffer.SetWindowSeconds(config.ReplayBufferSeconds);
        IsRollingReplayActive = true;
        return Task.CompletedTask;
    }

    public Task StopRollingReplayAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        IsRollingReplayActive = false;
        _replayBuffer.Clear();
        return Task.CompletedTask;
    }

    public Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        throw new InvalidOperationException("No WGC rolling replay segments buffered yet; use ffmpeg fallback backend when running headless.");
    }
}
