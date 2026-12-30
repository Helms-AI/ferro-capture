using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace FerroCapture.Windows;

public enum WindowsCaptureMode
{
    Region,
    Window,
    Display,
    Scroll2D,
    Video4K,
    GifWebp,
    ReplaySave,
    OcrDirect,
    RulerEyedropper,
}

public enum WindowsVideoCodec
{
    H264,
    Hevc,
}

public enum WindowsHardwareEncoder
{
    Auto,
    Nvenc,
    IntelQsv,
    AmdAmf,
}

public sealed record WindowsDisplayInfo(
    string Id,
    string Name,
    int Width,
    int Height,
    double Scale,
    bool IsPrimary);

public sealed record WindowsWindowInfo(
    long Handle,
    string ProcessName,
    string Title,
    int X,
    int Y,
    int Width,
    int Height);

public sealed record WindowsCaptureRect(int X, int Y, int Width, int Height);

public sealed record WindowsCaptureRequest(
    WindowsCaptureMode Mode,
    string OutputDirectory,
    WindowsCaptureRect? Region = null,
    long? WindowHandle = null,
    string? DisplayId = null,
    int CountdownSeconds = 0,
    bool HideDesktopIcons = false,
    bool CopyToClipboard = true);

public sealed record WindowsCaptureArtifact(
    string FilePath,
    WindowsCaptureMode Mode,
    int Width,
    int Height,
    long ByteCount,
    string CreatedAtIso,
    string? ExtractedText = null);

public sealed record WindowsRecordingConfig(
    WindowsCaptureRect? Region,
    long? WindowHandle,
    string? DisplayId,
    int FrameRate = 60,
    WindowsVideoCodec Codec = WindowsVideoCodec.H264,
    WindowsHardwareEncoder Encoder = WindowsHardwareEncoder.Auto,
    bool SystemAudioWasapiLoopback = true,
    bool MicrophoneWasapi = true,
    int ReplayBufferSeconds = 60);

public sealed record WindowsRecordingSummary(
    string FilePath,
    double DurationSeconds,
    long ByteCount,
    WindowsVideoCodec Codec,
    bool IncludedSystemAudio,
    bool IncludedMicrophone,
    int SegmentCount = 1,
    int PauseCount = 0);

public sealed record WindowsQrResult(string Payload, string Symbology);

public sealed record RollingReplaySegment(
    string FilePath,
    DateTimeOffset CreatedAtUtc,
    double DurationSeconds,
    long ByteCount = 0);

public sealed record RecordingSegmentInterval(
    string FilePath,
    DateTimeOffset StartedAtUtc,
    DateTimeOffset? EndedAtUtc = null);

public sealed record DefaultEditorRegistrationEntry(
    string HiveAndSubKey,
    string ValueName,
    string ValueData);

public interface IClipboardService
{
    bool CopyText(string text);
    bool CopyFileDrop(IReadOnlyList<string> filePaths);
    bool CopyImageBmpBytes(byte[] bmpBytes);
}

public interface IWindowsCaptureEngine
{
    bool IsRecording { get; }
    bool IsRecordingPaused { get; }
    bool IsRollingReplayActive { get; }
    int ReplayBufferSeconds { get; }
    Task<IReadOnlyList<WindowsDisplayInfo>> ListDisplaysAsync(CancellationToken ct = default);
    Task<IReadOnlyList<WindowsWindowInfo>> ListWindowsAsync(CancellationToken ct = default);
    Task<WindowsCaptureArtifact> CaptureAsync(WindowsCaptureRequest request, CancellationToken ct = default);
    Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default);
    Task PauseOrResumeRecordingAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default);
    Task StartRollingReplayAsync(WindowsRecordingConfig config, CancellationToken ct = default);
    Task StopRollingReplayAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default);
    Task<string> ExtractTextOfflineAsync(string imagePath, CancellationToken ct = default);
    Task<IReadOnlyList<WindowsQrResult>> DecodeQrCodesAsync(string imagePath, CancellationToken ct = default);
    Task<bool> SetDesktopIconsVisibleAsync(bool visible, CancellationToken ct = default);
}

/// <summary>
/// Deterministic segmented ring-buffer planner for retroactive rolling replay exports.
/// Manages MPEG-TS/MP4 segment retention and generates ffmpeg concat demuxer manifests.
/// </summary>
public sealed class RollingReplayBuffer
{
    private readonly List<RollingReplaySegment> _segments = [];
    private readonly object _gate = new();

    public int MaxWindowSeconds { get; private set; }
    public int SegmentDurationSeconds { get; }

    public RollingReplayBuffer(int maxWindowSeconds = 60, int segmentDurationSeconds = 5)
    {
        MaxWindowSeconds = Math.Clamp(maxWindowSeconds, 15, 300);
        SegmentDurationSeconds = Math.Clamp(segmentDurationSeconds, 1, 30);
    }

    public void SetWindowSeconds(int seconds)
    {
        lock (_gate)
        {
            MaxWindowSeconds = Math.Clamp(seconds, 15, 300);
        }
    }

    public void AddSegment(RollingReplaySegment segment)
    {
        lock (_gate)
        {
            _segments.Add(segment);
        }
    }

    public IReadOnlyList<RollingReplaySegment> Snapshot()
    {
        lock (_gate)
        {
            return _segments.OrderBy(s => s.CreatedAtUtc).ToArray();
        }
    }

    public void Clear()
    {
        lock (_gate)
        {
            _segments.Clear();
        }
    }

    /// <summary>
    /// Removes segments whose timestamp falls before <paramref name="nowUtc"/> minus <see cref="MaxWindowSeconds"/>,
    /// while always preserving the newest segment when non-empty.
    /// </summary>
    public IReadOnlyList<RollingReplaySegment> PruneExpired(DateTimeOffset nowUtc, bool deleteFiles = false)
    {
        List<RollingReplaySegment> pruned = [];
        lock (_gate)
        {
            if (_segments.Count <= 1) return pruned;
            _segments.Sort((a, b) => a.CreatedAtUtc.CompareTo(b.CreatedAtUtc));
            var cutoff = nowUtc.AddSeconds(-MaxWindowSeconds);

            while (_segments.Count > 1 && _segments[0].CreatedAtUtc < cutoff)
            {
                var expired = _segments[0];
                _segments.RemoveAt(0);
                pruned.Add(expired);
            }
        }

        if (deleteFiles)
        {
            foreach (var seg in pruned)
            {
                try
                {
                    if (File.Exists(seg.FilePath)) File.Delete(seg.FilePath);
                }
                catch (IOException)
                {
                    // Best-effort cleanup of expired ring segment.
                }
            }
        }
        return pruned;
    }

    /// <summary>
    /// Selects trailing segments covering up to <paramref name="lastSeconds"/> (defaults to full buffer window).
    /// </summary>
    public IReadOnlyList<RollingReplaySegment> SelectForSave(int? lastSeconds = null)
    {
        var window = Math.Clamp(lastSeconds ?? MaxWindowSeconds, 1, MaxWindowSeconds);
        IReadOnlyList<RollingReplaySegment> ordered;
        lock (_gate)
        {
            ordered = _segments.OrderBy(s => s.CreatedAtUtc).ToArray();
        }

        if (ordered.Count == 0) return Array.Empty<RollingReplaySegment>();

        var selected = new List<RollingReplaySegment>();
        var total = 0.0;
        for (var i = ordered.Count - 1; i >= 0; i--)
        {
            var seg = ordered[i];
            selected.Add(seg);
            total += Math.Max(0.1, seg.DurationSeconds);
            if (total >= window) break;
        }

        selected.Reverse();
        return selected;
    }

    /// <summary>
    /// Formats an ffmpeg concat demuxer playlist with safe single-quote escaping.
    /// </summary>
    public static string BuildConcatManifest(IReadOnlyList<string> segmentPaths)
    {
        var sb = new StringBuilder();
        foreach (var rawPath in segmentPaths)
        {
            var normalized = rawPath.Replace('\\', '/').Replace("'", "'\\''");
            sb.Append("file '").Append(normalized).AppendLine("'");
        }
        return sb.ToString();
    }
}

/// <summary>
/// Tracks multi-segment recordings across pause/resume boundaries so active duration
/// excludes paused intervals and output concat merges segments cleanly.
/// </summary>
public sealed class SegmentedRecordingPlan
{
    private readonly List<RecordingSegmentInterval> _segments = [];

    public int PauseCount { get; private set; }
    public bool IsPaused { get; private set; }
    public IReadOnlyList<RecordingSegmentInterval> Segments => _segments;

    public string BeginSegment(string filePath, DateTimeOffset startedAtUtc)
    {
        _segments.Add(new RecordingSegmentInterval(filePath, startedAtUtc));
        IsPaused = false;
        return filePath;
    }

    public void EndCurrentSegment(DateTimeOffset endedAtUtc, bool isPause)
    {
        if (_segments.Count == 0) return;
        var lastIdx = _segments.Count - 1;
        var last = _segments[lastIdx];
        if (last.EndedAtUtc is null)
        {
            var clampedEnd = endedAtUtc < last.StartedAtUtc ? last.StartedAtUtc : endedAtUtc;
            _segments[lastIdx] = last with { EndedAtUtc = clampedEnd };
        }
        if (isPause)
        {
            PauseCount++;
            IsPaused = true;
        }
        else
        {
            IsPaused = false;
        }
    }

    public double TotalActiveDurationSeconds(DateTimeOffset? fallbackNowUtc = null)
    {
        var now = fallbackNowUtc ?? DateTimeOffset.UtcNow;
        var total = 0.0;
        foreach (var seg in _segments)
        {
            var end = seg.EndedAtUtc ?? now;
            if (end > seg.StartedAtUtc)
            {
                total += (end - seg.StartedAtUtc).TotalSeconds;
            }
        }
        return total;
    }

    public IReadOnlyList<string> ExistingSegmentPaths()
        => _segments.Select(s => s.FilePath).Where(File.Exists).ToArray();

    public string BuildConcatManifest()
        => RollingReplayBuffer.BuildConcatManifest(_segments.Select(s => s.FilePath).ToArray());

    public void Reset()
    {
        _segments.Clear();
        PauseCount = 0;
        IsPaused = false;
    }
}

/// <summary>
/// Builds and applies Windows clipboard payloads (<c>CF_DIB</c>, <c>CF_HDROP</c>, <c>CF_UNICODETEXT</c>).
/// </summary>
public sealed class WindowsClipboardHelper : IClipboardService
{
    public const uint CfDib = 8;
    public const uint CfUnicodeText = 13;
    public const uint CfHdrop = 15;
    private const uint GmemMoveable = 0x0002;
    private const int BmpFileHeaderSize = 14;
    private const int DropFilesHeaderSize = 20;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool OpenClipboard(IntPtr hWndNewOwner);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool CloseClipboard();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool EmptyClipboard();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetClipboardData(uint uFormat, IntPtr hMem);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GlobalAlloc(uint uFlags, UIntPtr dwBytes);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GlobalLock(IntPtr hMem);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GlobalUnlock(IntPtr hMem);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GlobalFree(IntPtr hMem);

    /// <summary>
    /// Strips the 14-byte <c>BITMAPFILEHEADER</c> from a BMP payload to produce a raw <c>CF_DIB</c> block.
    /// </summary>
    public static byte[] BuildDibFromBmp(byte[] bmpBytes)
    {
        if (bmpBytes.Length <= BmpFileHeaderSize || bmpBytes[0] != (byte)'B' || bmpBytes[1] != (byte)'M')
        {
            throw new ArgumentException("Payload is not a valid BMP image.", nameof(bmpBytes));
        }
        var dib = new byte[bmpBytes.Length - BmpFileHeaderSize];
        Buffer.BlockCopy(bmpBytes, BmpFileHeaderSize, dib, 0, dib.Length);
        return dib;
    }

    /// <summary>
    /// Builds a Windows <c>DROPFILES</c> (<c>CF_HDROP</c>) UTF-16LE double-null-terminated payload.
    /// </summary>
    public static byte[] BuildDropFilesPayload(IReadOnlyList<string> filePaths)
    {
        if (filePaths.Count == 0)
        {
            throw new ArgumentException("At least one file path is required.", nameof(filePaths));
        }

        var pathList = string.Join('\0', filePaths.Where(p => !string.IsNullOrWhiteSpace(p))) + "\0\0";
        var pathBytes = Encoding.Unicode.GetBytes(pathList);
        var buffer = new byte[DropFilesHeaderSize + pathBytes.Length];

        // DROPFILES layout: pFiles (offset 0), pt.x (4), pt.y (8), fNC (12), fWide (16).
        BitConverter.TryWriteBytes(buffer.AsSpan(0, 4), DropFilesHeaderSize);
        BitConverter.TryWriteBytes(buffer.AsSpan(16, 4), 1); // fWide = TRUE (UTF-16LE)
        Buffer.BlockCopy(pathBytes, 0, buffer, DropFilesHeaderSize, pathBytes.Length);
        return buffer;
    }

    public bool CopyText(string text)
    {
        if (!OperatingSystem.IsWindows()) return false;
        var bytes = Encoding.Unicode.GetBytes(text + "\0");
        return WriteClipboardFormat(CfUnicodeText, bytes);
    }

    public bool CopyFileDrop(IReadOnlyList<string> filePaths)
    {
        if (!OperatingSystem.IsWindows() || filePaths.Count == 0) return false;
        var bytes = BuildDropFilesPayload(filePaths);
        return WriteClipboardFormat(CfHdrop, bytes);
    }

    public bool CopyImageBmpBytes(byte[] bmpBytes)
    {
        if (!OperatingSystem.IsWindows()) return false;
        var dib = BuildDibFromBmp(bmpBytes);
        return WriteClipboardFormat(CfDib, dib);
    }

    private static bool WriteClipboardFormat(uint format, byte[] payload)
    {
        if (!OpenClipboard(IntPtr.Zero)) return false;
        try
        {
            if (!EmptyClipboard()) return false;
            var hMem = GlobalAlloc(GmemMoveable, (UIntPtr)payload.Length);
            if (hMem == IntPtr.Zero) return false;
            var ptr = GlobalLock(hMem);
            if (ptr == IntPtr.Zero)
            {
                GlobalFree(hMem);
                return false;
            }
            try
            {
                Marshal.Copy(payload, 0, ptr, payload.Length);
            }
            finally
            {
                GlobalUnlock(hMem);
            }

            if (SetClipboardData(format, hMem) == IntPtr.Zero)
            {
                GlobalFree(hMem);
                return false;
            }
            return true;
        }
        finally
        {
            CloseClipboard();
        }
    }
}

/// <summary>
/// Registers FerroCapture as a candidate default image editor under <c>HKCU\Software\Classes</c>
/// for all supported image extensions (no admin privileges required).
/// </summary>
public static class WindowsDefaultEditorRegistrar
{
    public const string ProgId = "FerroCapture.Image";
    public const string AppKeyName = "FerroCapture";

    public static readonly IReadOnlyList<string> ImageExtensions =
        [".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"];

    public static IReadOnlyList<DefaultEditorRegistrationEntry> BuildRegistrationEntries(string executablePath)
    {
        var quotedExe = $"\"{executablePath}\" \"%1\"";
        var entries = new List<DefaultEditorRegistrationEntry>
        {
            new($@"HKCU\Software\Classes\{ProgId}", "", "FerroCapture Image"),
            new($@"HKCU\Software\Classes\{ProgId}\shell\open\command", "", quotedExe),
            new($@"HKCU\Software\{AppKeyName}\Capabilities", "ApplicationName", "FerroCapture"),
            new($@"HKCU\Software\{AppKeyName}\Capabilities", "ApplicationDescription", "Screen capture, image annotation, OCR, and video studio."),
            new(@"HKCU\Software\RegisteredApplications", AppKeyName, $@"Software\{AppKeyName}\Capabilities"),
        };

        foreach (var ext in ImageExtensions)
        {
            entries.Add(new($@"HKCU\Software\{AppKeyName}\Capabilities\FileAssociations", ext, ProgId));
            entries.Add(new($@"HKCU\Software\Classes\{ext}\OpenWithProgids", ProgId, ""));
        }

        return entries;
    }

    public static bool RegisterForCurrentUser(string executablePath, out string statusMessage)
    {
        if (!OperatingSystem.IsWindows())
        {
            statusMessage = "Default image editor registration requires Windows 10/11.";
            return false;
        }

        try
        {
            var entries = BuildRegistrationEntries(executablePath);
            foreach (var entry in entries)
            {
                var psi = new ProcessStartInfo("reg.exe")
                {
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true,
                };
                psi.ArgumentList.Add("add");
                psi.ArgumentList.Add(entry.HiveAndSubKey);
                if (string.IsNullOrEmpty(entry.ValueName))
                {
                    psi.ArgumentList.Add("/ve");
                }
                else
                {
                    psi.ArgumentList.Add("/v");
                    psi.ArgumentList.Add(entry.ValueName);
                }
                psi.ArgumentList.Add("/t");
                psi.ArgumentList.Add("REG_SZ");
                psi.ArgumentList.Add("/d");
                psi.ArgumentList.Add(entry.ValueData);
                psi.ArgumentList.Add("/f");

                using var proc = Process.Start(psi);
                proc?.WaitForExit(5000);
                if (proc is null || proc.ExitCode != 0)
                {
                    statusMessage = $"Failed writing registry entry {entry.HiveAndSubKey}.";
                    return false;
                }
            }

            // Open Windows Default Apps page so the user can confirm file association ownership (Windows 10/11 requirement).
            Process.Start(new ProcessStartInfo("ms-settings:defaultapps") { UseShellExecute = true });
            statusMessage = "Registered FerroCapture for .png, .jpg, .jpeg, .webp, .gif, .bmp. Confirm in Windows Default Apps.";
            return true;
        }
        catch (Exception ex)
        {
            statusMessage = $"Registration failed: {ex.Message}";
            return false;
        }
    }
}

internal static partial class WindowsNativeMethods
{
    public const int DwmwaExtendedFrameBounds = 9;
    public const int Srccopy = 0x00CC0020;
    public const int CaptureBlt = 0x40000000;
    public const uint MonitorInfoPrimary = 1;
    public const uint WmCommand = 0x0111;
    public const uint ToggleDesktopIconsCmd = 0x7402;
    public const int SwHide = 0;
    public const int SwShow = 5;
    public const int BiRgb = 0;
    public const uint DibRgbColors = 0;

    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref NativeRect lprcMonitor, IntPtr dwData);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
        public int Width => Right - Left;
        public int Height => Bottom - Top;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct MonitorInfoExW
    {
        public uint Size;
        public NativeRect Monitor;
        public NativeRect Work;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string DeviceName;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct BitmapInfoHeader
    {
        public uint BiSize;
        public int BiWidth;
        public int BiHeight;
        public ushort BiPlanes;
        public ushort BiBitCount;
        public uint BiCompression;
        public uint BiSizeImage;
        public int BiXPelsPerMeter;
        public int BiYPelsPerMeter;
        public uint BiClrUsed;
        public uint BiClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct BitmapInfo
    {
        public BitmapInfoHeader BmiHeader;
        public uint BmiColors;
    }

    [DllImport("user32.dll")]
    public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool GetMonitorInfoW(IntPtr hMonitor, ref MonitorInfoExW lpmi);

    [DllImport("shcore.dll")]
    public static extern int GetDpiForMonitor(IntPtr hMonitor, int dpiType, out uint dpiX, out uint dpiY);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowTextLengthW(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowTextW(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("dwmapi.dll")]
    public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out NativeRect pvAttribute, int cbAttribute);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out NativeRect lpRect);

    [DllImport("user32.dll")]
    public static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll")]
    public static extern IntPtr CreateCompatibleDC(IntPtr hdc);

    [DllImport("gdi32.dll")]
    public static extern bool DeleteDC(IntPtr hdc);

    [DllImport("gdi32.dll")]
    public static extern IntPtr CreateCompatibleBitmap(IntPtr hdc, int nWidth, int nHeight);

    [DllImport("gdi32.dll")]
    public static extern IntPtr SelectObject(IntPtr hdc, IntPtr hObject);

    [DllImport("gdi32.dll")]
    public static extern bool DeleteObject(IntPtr hObject);

    [DllImport("gdi32.dll")]
    public static extern bool BitBlt(IntPtr hdcDest, int nXDest, int nYDest, int nWidth, int nHeight, IntPtr hdcSrc, int nXSrc, int nYSrc, int dwRop);

    [DllImport("gdi32.dll")]
    public static extern int GetDIBits(IntPtr hdc, IntPtr hbmp, uint uStartScan, uint cScanLines, byte[]? lpvBits, ref BitmapInfo lpbmi, uint uUsage);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindowW(string? lpClassName, string? lpWindowName);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr FindWindowExW(IntPtr hWndParent, IntPtr hWndChildAfter, string? lpszClass, string? lpszWindow);

    [DllImport("user32.dll")]
    public static extern IntPtr SendMessageW(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int nIndex);
}

/// <summary>
/// Native Windows 11 capture host powered by Win32 P/Invoke, segmented ffmpeg recording (real pause/resume),
/// segmented ring-buffer rolling replay, native <c>Windows.Media.Ocr</c> with <c>tesseract</c> fallback,
/// and Win32 <c>CF_DIB</c>/<c>CF_HDROP</c> clipboard copy.
/// </summary>
public sealed class WindowsCaptureEngine : IWindowsCaptureEngine
{
    public static readonly IReadOnlyList<string> AllProviderContractIds =
        StorageProviderCatalog.AllContracts.Select(p => p.Id).ToArray();

    public static readonly IReadOnlyList<string> DefaultEnabledProviders =
        StorageProviderCatalog.ForWindows().Select(p => p.Id).ToArray();

    private readonly IClipboardService _clipboard;
    private readonly SegmentedRecordingPlan _recordingPlan = new();
    private readonly RollingReplayBuffer _replayBuffer = new(60, 5);

    private WindowsRecordingConfig? _activeRecording;
    private Process? _activeRecorderProcess;
    private string? _activeRecordingSessionDir;
    private string? _activeRecordingOutputPath;

    private WindowsRecordingConfig? _activeReplayConfig;
    private Process? _replayProcess;
    private string? _replayDir;
    private Timer? _replayScanTimer;

    public bool IsRecording => _activeRecording is not null;
    public bool IsRecordingPaused => _activeRecording is not null && _recordingPlan.IsPaused;
    public bool IsRollingReplayActive => _replayProcess is { HasExited: false };
    public int ReplayBufferSeconds => _replayBuffer.MaxWindowSeconds;

    public WindowsCaptureEngine(IClipboardService? clipboard = null)
    {
        _clipboard = clipboard ?? new WindowsClipboardHelper();
    }

    public Task<IReadOnlyList<WindowsDisplayInfo>> ListDisplaysAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Win32 display enumeration requires Windows 10/11.");
        }

        var results = new List<WindowsDisplayInfo>();
        WindowsNativeMethods.EnumDisplayMonitors(
            IntPtr.Zero,
            IntPtr.Zero,
            (IntPtr hMonitor, IntPtr _, ref WindowsNativeMethods.NativeRect _, IntPtr _) =>
            {
                var info = new WindowsNativeMethods.MonitorInfoExW
                {
                    Size = (uint)Marshal.SizeOf<WindowsNativeMethods.MonitorInfoExW>(),
                };
                if (!WindowsNativeMethods.GetMonitorInfoW(hMonitor, ref info)) return true;

                double scale = 1.0;
                try
                {
                    if (WindowsNativeMethods.GetDpiForMonitor(hMonitor, 0, out var dpiX, out _) == 0 && dpiX > 0)
                    {
                        scale = Math.Round(dpiX / 96.0, 2);
                    }
                }
                catch
                {
                    scale = 1.0;
                }

                var isPrimary = (info.Flags & WindowsNativeMethods.MonitorInfoPrimary) != 0;
                results.Add(new WindowsDisplayInfo(
                    Id: info.DeviceName,
                    Name: isPrimary ? $"{info.DeviceName} (Primary)" : info.DeviceName,
                    Width: info.Monitor.Width,
                    Height: info.Monitor.Height,
                    Scale: scale,
                    IsPrimary: isPrimary));
                return true;
            },
            IntPtr.Zero);

        return Task.FromResult<IReadOnlyList<WindowsDisplayInfo>>(results);
    }

    public Task<IReadOnlyList<WindowsWindowInfo>> ListWindowsAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Win32 window enumeration requires Windows 10/11.");
        }

        var results = new List<WindowsWindowInfo>();
        WindowsNativeMethods.EnumWindows(
            (hWnd, _) =>
            {
                if (!WindowsNativeMethods.IsWindowVisible(hWnd)) return true;
                var len = WindowsNativeMethods.GetWindowTextLengthW(hWnd);
                if (len <= 0) return true;

                var sb = new StringBuilder(len + 1);
                _ = WindowsNativeMethods.GetWindowTextW(hWnd, sb, sb.Capacity);
                var title = sb.ToString().Trim();
                if (title.Length == 0) return true;

                WindowsNativeMethods.NativeRect rect;
                if (WindowsNativeMethods.DwmGetWindowAttribute(
                        hWnd,
                        WindowsNativeMethods.DwmwaExtendedFrameBounds,
                        out rect,
                        Marshal.SizeOf<WindowsNativeMethods.NativeRect>()) != 0)
                {
                    if (!WindowsNativeMethods.GetWindowRect(hWnd, out rect)) return true;
                }

                if (rect.Width < 40 || rect.Height < 40) return true;

                WindowsNativeMethods.GetWindowThreadProcessId(hWnd, out var pid);
                string procName = pid.ToString();
                try
                {
                    using var p = Process.GetProcessById((int)pid);
                    procName = p.ProcessName;
                }
                catch
                {
                    // Process exited between enumeration and inspection.
                }

                results.Add(new WindowsWindowInfo(
                    Handle: hWnd.ToInt64(),
                    ProcessName: procName,
                    Title: title,
                    X: rect.Left,
                    Y: rect.Top,
                    Width: rect.Width,
                    Height: rect.Height));
                return true;
            },
            IntPtr.Zero);

        return Task.FromResult<IReadOnlyList<WindowsWindowInfo>>(results);
    }

    public async Task<WindowsCaptureArtifact> CaptureAsync(WindowsCaptureRequest request, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Win32 screen capture requires Windows 10/11.");
        }

        if (request.CountdownSeconds > 0)
        {
            await Task.Delay(TimeSpan.FromSeconds(request.CountdownSeconds), ct);
        }

        if (request.HideDesktopIcons)
        {
            await SetDesktopIconsVisibleAsync(false, ct);
        }

        try
        {
            Directory.CreateDirectory(request.OutputDirectory);
            var stamp = DateTimeOffset.UtcNow;
            var fileName = $"FerroCapture-{stamp:yyyyMMdd-HHmmss}.bmp";
            var fullPath = Path.Combine(request.OutputDirectory, fileName);

            int x = 0;
            int y = 0;
            int width;
            int height;
            IntPtr sourceHwnd = IntPtr.Zero;

            if (request.Region is { } r)
            {
                x = r.X;
                y = r.Y;
                width = Math.Max(1, r.Width);
                height = Math.Max(1, r.Height);
            }
            else if (request.WindowHandle is { } hwndVal && hwndVal != 0)
            {
                sourceHwnd = new IntPtr(hwndVal);
                WindowsNativeMethods.NativeRect rect;
                if (WindowsNativeMethods.DwmGetWindowAttribute(
                        sourceHwnd,
                        WindowsNativeMethods.DwmwaExtendedFrameBounds,
                        out rect,
                        Marshal.SizeOf<WindowsNativeMethods.NativeRect>()) != 0)
                {
                    WindowsNativeMethods.GetWindowRect(sourceHwnd, out rect);
                }
                width = Math.Max(1, rect.Width);
                height = Math.Max(1, rect.Height);
            }
            else
            {
                width = Math.Max(1, WindowsNativeMethods.GetSystemMetrics(0));
                height = Math.Max(1, WindowsNativeMethods.GetSystemMetrics(1));
            }

            var bytes = CaptureRegionAsBmp(sourceHwnd, x, y, width, height);
            await File.WriteAllBytesAsync(fullPath, bytes, ct);

            if (request.CopyToClipboard)
            {
                _ = _clipboard.CopyImageBmpBytes(bytes);
            }

            string? extracted = null;
            if (request.Mode == WindowsCaptureMode.OcrDirect)
            {
                extracted = await ExtractTextOfflineAsync(fullPath, ct);
                if (!string.IsNullOrEmpty(extracted) && request.CopyToClipboard)
                {
                    _ = _clipboard.CopyText(extracted);
                }
            }

            return new WindowsCaptureArtifact(
                FilePath: fullPath,
                Mode: request.Mode,
                Width: width,
                Height: height,
                ByteCount: bytes.LongLength,
                CreatedAtIso: stamp.ToString("O"),
                ExtractedText: extracted);
        }
        finally
        {
            if (request.HideDesktopIcons)
            {
                await SetDesktopIconsVisibleAsync(true, CancellationToken.None);
            }
        }
    }

    private static byte[] CaptureRegionAsBmp(IntPtr sourceHwnd, int x, int y, int width, int height)
    {
        var hdcSrc = WindowsNativeMethods.GetDC(sourceHwnd);
        var hdcDest = WindowsNativeMethods.CreateCompatibleDC(hdcSrc);
        var hBitmap = WindowsNativeMethods.CreateCompatibleBitmap(hdcSrc, width, height);
        var hOld = WindowsNativeMethods.SelectObject(hdcDest, hBitmap);
        try
        {
            if (!WindowsNativeMethods.BitBlt(
                    hdcDest, 0, 0, width, height, hdcSrc, x, y,
                    WindowsNativeMethods.Srccopy | WindowsNativeMethods.CaptureBlt))
            {
                throw new InvalidOperationException("GDI BitBlt screen capture failed.");
            }

            var stride = width * 4;
            var imageSize = stride * height;
            var pixelBytes = new byte[imageSize];
            var bmi = new WindowsNativeMethods.BitmapInfo
            {
                BmiHeader = new WindowsNativeMethods.BitmapInfoHeader
                {
                    BiSize = (uint)Marshal.SizeOf<WindowsNativeMethods.BitmapInfoHeader>(),
                    BiWidth = width,
                    BiHeight = height,
                    BiPlanes = 1,
                    BiBitCount = 32,
                    BiCompression = WindowsNativeMethods.BiRgb,
                    BiSizeImage = (uint)imageSize,
                },
            };

            if (WindowsNativeMethods.GetDIBits(hdcDest, hBitmap, 0, (uint)height, pixelBytes, ref bmi, WindowsNativeMethods.DibRgbColors) == 0)
            {
                throw new InvalidOperationException("GDI GetDIBits pixel extraction failed.");
            }

            const int headerSize = 54;
            var bmp = new byte[headerSize + imageSize];
            bmp[0] = (byte)'B';
            bmp[1] = (byte)'M';
            BitConverter.TryWriteBytes(bmp.AsSpan(2, 4), bmp.Length);
            BitConverter.TryWriteBytes(bmp.AsSpan(10, 4), headerSize);
            BitConverter.TryWriteBytes(bmp.AsSpan(14, 4), 40);
            BitConverter.TryWriteBytes(bmp.AsSpan(18, 4), width);
            BitConverter.TryWriteBytes(bmp.AsSpan(22, 4), height);
            BitConverter.TryWriteBytes(bmp.AsSpan(26, 2), (ushort)1);
            BitConverter.TryWriteBytes(bmp.AsSpan(28, 2), (ushort)32);
            BitConverter.TryWriteBytes(bmp.AsSpan(34, 4), imageSize);
            Buffer.BlockCopy(pixelBytes, 0, bmp, headerSize, imageSize);
            return bmp;
        }
        finally
        {
            WindowsNativeMethods.SelectObject(hdcDest, hOld);
            WindowsNativeMethods.DeleteObject(hBitmap);
            WindowsNativeMethods.DeleteDC(hdcDest);
            WindowsNativeMethods.ReleaseDC(sourceHwnd, hdcSrc);
        }
    }

    public Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("WGC / Media Foundation recording requires Windows 10/11.");
        }
        if (_activeRecording is not null)
        {
            throw new InvalidOperationException("A recording session is already active.");
        }

        _replayBuffer.SetWindowSeconds(config.ReplayBufferSeconds);
        var outDir = WindowsAppPaths.GetDefaultCapturesDirectory();
        Directory.CreateDirectory(outDir);

        var sessionId = DateTimeOffset.UtcNow.ToString("yyyyMMdd-HHmmss");
        _activeRecordingSessionDir = Path.Combine(Path.GetTempPath(), "FerroCapture", $"rec-{sessionId}");
        Directory.CreateDirectory(_activeRecordingSessionDir);
        _activeRecordingOutputPath = Path.Combine(outDir, $"FerroCapture-{sessionId}.mp4");
        _activeRecording = config;
        _recordingPlan.Reset();

        StartNextRecordingSegment(config);
        return Task.CompletedTask;
    }

    private void StartNextRecordingSegment(WindowsRecordingConfig config)
    {
        var sessionDir = _activeRecordingSessionDir
            ?? throw new InvalidOperationException("Recording session directory is not initialized.");
        var segIndex = _recordingPlan.Segments.Count + 1;
        var segPath = Path.Combine(sessionDir, $"seg-{segIndex:D4}.ts");
        var codecName = ResolveCodecName(config);

        var psi = new ProcessStartInfo("ffmpeg")
        {
            UseShellExecute = false,
            RedirectStandardInput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
        };
        psi.ArgumentList.Add("-y");
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add("gdigrab");
        psi.ArgumentList.Add("-framerate");
        psi.ArgumentList.Add(Math.Clamp(config.FrameRate, 1, 120).ToString());
        if (config.Region is { } r)
        {
            psi.ArgumentList.Add("-offset_x");
            psi.ArgumentList.Add(r.X.ToString());
            psi.ArgumentList.Add("-offset_y");
            psi.ArgumentList.Add(r.Y.ToString());
            psi.ArgumentList.Add("-video_size");
            psi.ArgumentList.Add($"{r.Width}x{r.Height}");
        }
        psi.ArgumentList.Add("-i");
        psi.ArgumentList.Add("desktop");
        psi.ArgumentList.Add("-c:v");
        psi.ArgumentList.Add(codecName);
        psi.ArgumentList.Add("-pix_fmt");
        psi.ArgumentList.Add("yuv420p");
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add("mpegts");
        psi.ArgumentList.Add(segPath);

        _activeRecorderProcess = Process.Start(psi)
            ?? throw new InvalidOperationException("Failed to start ffmpeg recorder subprocess.");
        _recordingPlan.BeginSegment(segPath, DateTimeOffset.UtcNow);
    }

    private static string ResolveCodecName(WindowsRecordingConfig config) => (config.Codec, config.Encoder) switch
    {
        (WindowsVideoCodec.Hevc, WindowsHardwareEncoder.Nvenc) => "hevc_nvenc",
        (WindowsVideoCodec.Hevc, WindowsHardwareEncoder.IntelQsv) => "hevc_qsv",
        (WindowsVideoCodec.Hevc, WindowsHardwareEncoder.AmdAmf) => "hevc_amf",
        (WindowsVideoCodec.Hevc, _) => "libx265",
        (_, WindowsHardwareEncoder.Nvenc) => "h264_nvenc",
        (_, WindowsHardwareEncoder.IntelQsv) => "h264_qsv",
        (_, WindowsHardwareEncoder.AmdAmf) => "h264_amf",
        _ => "libx264",
    };

    /// <summary>
    /// Real pause/resume via segmented MPEG-TS capture: pausing cleanly flushes and closes the active
    /// ffmpeg segment; resuming starts a new segment merged on stop without re-encoding.
    /// </summary>
    public async Task PauseOrResumeRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var config = _activeRecording ?? throw new InvalidOperationException("No active recording session.");

        if (!_recordingPlan.IsPaused)
        {
            await StopProcessGracefullyAsync(_activeRecorderProcess, ct);
            _activeRecorderProcess = null;
            _recordingPlan.EndCurrentSegment(DateTimeOffset.UtcNow, isPause: true);
        }
        else
        {
            StartNextRecordingSegment(config);
        }
    }

    public async Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var config = _activeRecording ?? throw new InvalidOperationException("No active recording session.");
        var outPath = _activeRecordingOutputPath ?? string.Empty;
        var sessionDir = _activeRecordingSessionDir;

        if (_activeRecorderProcess is not null)
        {
            await StopProcessGracefullyAsync(_activeRecorderProcess, ct);
            _activeRecorderProcess = null;
            _recordingPlan.EndCurrentSegment(DateTimeOffset.UtcNow, isPause: false);
        }

        var segments = _recordingPlan.ExistingSegmentPaths();
        var duration = _recordingPlan.TotalActiveDurationSeconds();
        var pauseCount = _recordingPlan.PauseCount;

        if (segments.Count > 0 && !string.IsNullOrWhiteSpace(sessionDir))
        {
            await ConcatSegmentsToMp4Async(segments, sessionDir, outPath, ct);
        }

        _activeRecording = null;
        _activeRecordingOutputPath = null;
        _activeRecordingSessionDir = null;
        _recordingPlan.Reset();
        CleanupDirectoryQuietly(sessionDir);

        long bytes = File.Exists(outPath) ? new FileInfo(outPath).Length : 0;
        return new WindowsRecordingSummary(
            FilePath: outPath,
            DurationSeconds: duration,
            ByteCount: bytes,
            Codec: config.Codec,
            IncludedSystemAudio: config.SystemAudioWasapiLoopback,
            IncludedMicrophone: config.MicrophoneWasapi,
            SegmentCount: Math.Max(1, segments.Count),
            PauseCount: pauseCount);
    }

    /// <summary>
    /// Starts continuous segmented MPEG-TS ring-buffer capture for retroactive rolling replay saves.
    /// </summary>
    public Task StartRollingReplayAsync(WindowsRecordingConfig config, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Rolling replay capture requires Windows 10/11.");
        }
        if (IsRollingReplayActive) return Task.CompletedTask;

        _replayBuffer.SetWindowSeconds(config.ReplayBufferSeconds);
        _replayDir = Path.Combine(Path.GetTempPath(), "FerroCapture", "replay-ring");
        Directory.CreateDirectory(_replayDir);
        _replayBuffer.Clear();

        var pattern = Path.Combine(_replayDir, "ring-%06d.ts");
        var psi = new ProcessStartInfo("ffmpeg")
        {
            UseShellExecute = false,
            RedirectStandardInput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
        };
        psi.ArgumentList.Add("-y");
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add("gdigrab");
        psi.ArgumentList.Add("-framerate");
        psi.ArgumentList.Add(Math.Clamp(config.FrameRate, 15, 60).ToString());
        psi.ArgumentList.Add("-i");
        psi.ArgumentList.Add("desktop");
        psi.ArgumentList.Add("-c:v");
        psi.ArgumentList.Add(ResolveCodecName(config));
        psi.ArgumentList.Add("-pix_fmt");
        psi.ArgumentList.Add("yuv420p");
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add("segment");
        psi.ArgumentList.Add("-segment_time");
        psi.ArgumentList.Add(_replayBuffer.SegmentDurationSeconds.ToString());
        psi.ArgumentList.Add("-reset_timestamps");
        psi.ArgumentList.Add("1");
        psi.ArgumentList.Add(pattern);

        _replayProcess = Process.Start(psi)
            ?? throw new InvalidOperationException("Failed to start rolling replay ffmpeg process.");
        _activeReplayConfig = config;
        _replayScanTimer = new Timer(_ => RefreshAndPruneReplaySegments(), null, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(2));
        return Task.CompletedTask;
    }

    public async Task StopRollingReplayAsync(CancellationToken ct = default)
    {
        _replayScanTimer?.Dispose();
        _replayScanTimer = null;
        if (_replayProcess is not null)
        {
            await StopProcessGracefullyAsync(_replayProcess, ct);
            _replayProcess = null;
        }
        _replayBuffer.Clear();
        CleanupDirectoryQuietly(_replayDir);
        _replayDir = null;
        _activeReplayConfig = null;
    }

    /// <summary>
    /// Saves trailing segments from the rolling ring buffer into a single MP4 via ffmpeg concat demuxer.
    /// </summary>
    public async Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        RefreshAndPruneReplaySegments();
        var segments = _replayBuffer.SelectForSave();
        if (segments.Count == 0)
        {
            throw new InvalidOperationException(
                "No rolling replay segments are buffered yet. Enable Rolling Replay in Capture Hub and wait a few seconds before saving.");
        }

        Directory.CreateDirectory(outputDirectory);
        var outPath = Path.Combine(outputDirectory, $"FerroReplay-{DateTimeOffset.UtcNow:yyyyMMdd-HHmmss}.mp4");
        var workDir = _replayDir ?? Path.GetTempPath();
        var existingPaths = segments.Select(s => s.FilePath).Where(File.Exists).ToArray();
        if (existingPaths.Length == 0)
        {
            throw new InvalidOperationException("Buffered replay segment files are no longer available on disk.");
        }

        await ConcatSegmentsToMp4Async(existingPaths, workDir, outPath, ct);

        var bytes = File.Exists(outPath) ? new FileInfo(outPath).Length : 0;
        var duration = segments.Sum(s => s.DurationSeconds);
        var cfg = _activeReplayConfig;
        return new WindowsRecordingSummary(
            FilePath: outPath,
            DurationSeconds: duration,
            ByteCount: bytes,
            Codec: cfg?.Codec ?? WindowsVideoCodec.H264,
            IncludedSystemAudio: cfg?.SystemAudioWasapiLoopback ?? false,
            IncludedMicrophone: cfg?.MicrophoneWasapi ?? false,
            SegmentCount: existingPaths.Length);
    }

    private void RefreshAndPruneReplaySegments()
    {
        if (string.IsNullOrWhiteSpace(_replayDir) || !Directory.Exists(_replayDir)) return;
        var known = new HashSet<string>(_replayBuffer.Snapshot().Select(s => s.FilePath), StringComparer.OrdinalIgnoreCase);
        foreach (var file in Directory.GetFiles(_replayDir, "ring-*.ts").OrderBy(f => f, StringComparer.OrdinalIgnoreCase))
        {
            if (known.Contains(file)) continue;
            var fi = new FileInfo(file);
            if (!fi.Exists || fi.Length == 0) continue;
            _replayBuffer.AddSegment(new RollingReplaySegment(
                file,
                new DateTimeOffset(fi.LastWriteTimeUtc, TimeSpan.Zero),
                _replayBuffer.SegmentDurationSeconds,
                fi.Length));
        }
        _ = _replayBuffer.PruneExpired(DateTimeOffset.UtcNow, deleteFiles: true);
    }

    private static async Task ConcatSegmentsToMp4Async(
        IReadOnlyList<string> segmentPaths,
        string workDir,
        string outputMp4Path,
        CancellationToken ct)
    {
        var manifestPath = Path.Combine(workDir, $"concat-{Guid.NewGuid():N}.txt");
        try
        {
            var manifest = RollingReplayBuffer.BuildConcatManifest(segmentPaths);
            await File.WriteAllTextAsync(manifestPath, manifest, ct);

            var psi = new ProcessStartInfo("ffmpeg")
            {
                UseShellExecute = false,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };
            psi.ArgumentList.Add("-y");
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add("concat");
            psi.ArgumentList.Add("-safe");
            psi.ArgumentList.Add("0");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(manifestPath);
            psi.ArgumentList.Add("-c");
            psi.ArgumentList.Add("copy");
            psi.ArgumentList.Add("-movflags");
            psi.ArgumentList.Add("+faststart");
            psi.ArgumentList.Add(outputMp4Path);

            using var proc = Process.Start(psi)
                ?? throw new InvalidOperationException("ffmpeg is required to assemble recorded segments into MP4.");
            var stderr = await proc.StandardError.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);
            if (proc.ExitCode != 0)
            {
                throw new InvalidOperationException($"ffmpeg concat failed (exit {proc.ExitCode}): {stderr.Trim()}");
            }
        }
        finally
        {
            try
            {
                if (File.Exists(manifestPath)) File.Delete(manifestPath);
            }
            catch (IOException)
            {
                // Ignore temp manifest cleanup errors.
            }
        }
    }

    private static async Task StopProcessGracefullyAsync(Process? proc, CancellationToken ct)
    {
        if (proc is null) return;
        try
        {
            if (!proc.HasExited)
            {
                await proc.StandardInput.WriteLineAsync("q");
                await proc.StandardInput.FlushAsync(ct);
                using var timeoutCts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                await proc.WaitForExitAsync(timeoutCts.Token);
            }
        }
        catch
        {
            if (!proc.HasExited) proc.Kill(entireProcessTree: true);
        }
        finally
        {
            proc.Dispose();
        }
    }

    private static void CleanupDirectoryQuietly(string? dir)
    {
        if (string.IsNullOrWhiteSpace(dir)) return;
        try
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
        catch (IOException)
        {
            // Best-effort cleanup.
        }
    }

    /// <summary>
    /// Runs offline OCR via native <c>Windows.Media.Ocr</c> when compiled with Windows App SDK,
    /// falling back cleanly to <c>tesseract</c> CLI or returning a clear actionable error message.
    /// </summary>
    public async Task<string> ExtractTextOfflineAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!File.Exists(imagePath))
        {
            throw new FileNotFoundException($"Image file not found for OCR: {imagePath}", imagePath);
        }

#if WINDOWS_APP_SDK
        try
        {
            var winRtText = await ExtractTextWithWindowsMediaOcrAsync(imagePath, ct);
            if (winRtText is not null) return winRtText;
        }
        catch
        {
            // Fall through to tesseract fallback with explicit error reporting if unavailable.
        }
#endif

        try
        {
            var psi = new ProcessStartInfo("tesseract")
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };
            psi.ArgumentList.Add(imagePath);
            psi.ArgumentList.Add("stdout");
            using var proc = Process.Start(psi)
                ?? throw new InvalidOperationException(
                    "Offline OCR unavailable: install a Windows.Media.Ocr language pack or add 'tesseract' to PATH.");
            var stdout = await proc.StandardOutput.ReadToEndAsync(ct);
            var stderr = await proc.StandardError.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);
            if (proc.ExitCode != 0)
            {
                throw new InvalidOperationException($"tesseract OCR failed (exit {proc.ExitCode}): {stderr.Trim()}");
            }
            return stdout.Trim();
        }
        catch (System.ComponentModel.Win32Exception)
        {
            throw new InvalidOperationException(
                "Offline OCR unavailable: no Windows.Media.Ocr language pack detected and 'tesseract' is not installed on PATH.");
        }
    }

#if WINDOWS_APP_SDK
    private static async Task<string?> ExtractTextWithWindowsMediaOcrAsync(string imagePath, CancellationToken ct)
    {
        var engine = global::Windows.Media.Ocr.OcrEngine.TryCreateFromUserProfileLanguages();
        if (engine is null) return null;

        var storageFile = await global::Windows.Storage.StorageFile.GetFileFromPathAsync(imagePath);
        using var stream = await storageFile.OpenReadAsync();
        var decoder = await global::Windows.Graphics.Imaging.BitmapDecoder.CreateAsync(stream);
        using var bitmap = await decoder.GetSoftwareBitmapAsync();
        ct.ThrowIfCancellationRequested();
        var result = await engine.RecognizeAsync(bitmap);
        return result.Text.Trim();
    }
#endif

    public async Task<IReadOnlyList<WindowsQrResult>> DecodeQrCodesAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        try
        {
            var psi = new ProcessStartInfo("zbarimg")
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };
            psi.ArgumentList.Add("--raw");
            psi.ArgumentList.Add("-q");
            psi.ArgumentList.Add(imagePath);
            using var proc = Process.Start(psi)
                ?? throw new InvalidOperationException("zbarimg QR decoder binary not found on PATH.");
            var stdout = await proc.StandardOutput.ReadToEndAsync(ct);
            var stderr = await proc.StandardError.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);
            if (proc.ExitCode == 4) return Array.Empty<WindowsQrResult>();
            if (proc.ExitCode != 0)
            {
                throw new InvalidOperationException($"zbarimg failed (exit {proc.ExitCode}): {stderr.Trim()}");
            }
            return stdout
                .Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Select(line => new WindowsQrResult(line, "QR/Barcode"))
                .ToArray();
        }
        catch (System.ComponentModel.Win32Exception)
        {
            throw new InvalidOperationException("QR decoding requires 'zbarimg' on PATH.");
        }
    }

    public Task<bool> SetDesktopIconsVisibleAsync(bool visible, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Desktop icon toggling requires Windows 10/11.");
        }

        var progman = WindowsNativeMethods.FindWindowW("Progman", null);
        var defView = WindowsNativeMethods.FindWindowExW(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        if (defView == IntPtr.Zero)
        {
            WindowsNativeMethods.EnumWindows(
                (hWnd, _) =>
                {
                    var candidate = WindowsNativeMethods.FindWindowExW(hWnd, IntPtr.Zero, "SHELLDLL_DefView", null);
                    if (candidate != IntPtr.Zero)
                    {
                        defView = candidate;
                        return false;
                    }
                    return true;
                },
                IntPtr.Zero);
        }

        if (defView == IntPtr.Zero)
        {
            throw new InvalidOperationException("Could not locate SHELLDLL_DefView desktop window.");
        }

        var listView = WindowsNativeMethods.FindWindowExW(defView, IntPtr.Zero, "SysListView32", null);
        if (listView != IntPtr.Zero)
        {
            WindowsNativeMethods.ShowWindow(listView, visible ? WindowsNativeMethods.SwShow : WindowsNativeMethods.SwHide);
        }
        else
        {
            WindowsNativeMethods.SendMessageW(
                defView,
                WindowsNativeMethods.WmCommand,
                new IntPtr(WindowsNativeMethods.ToggleDesktopIconsCmd),
                IntPtr.Zero);
        }

        return Task.FromResult(visible);
    }
}
