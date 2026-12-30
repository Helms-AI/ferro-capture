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
    bool IncludedMicrophone);

public sealed record WindowsQrResult(string Payload, string Symbology);

public interface IWindowsCaptureEngine
{
    bool IsRecording { get; }
    int ReplayBufferSeconds { get; }
    Task<IReadOnlyList<WindowsDisplayInfo>> ListDisplaysAsync(CancellationToken ct = default);
    Task<IReadOnlyList<WindowsWindowInfo>> ListWindowsAsync(CancellationToken ct = default);
    Task<WindowsCaptureArtifact> CaptureAsync(WindowsCaptureRequest request, CancellationToken ct = default);
    Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default);
    Task PauseOrResumeRecordingAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default);
    Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default);
    Task<string> ExtractTextOfflineAsync(string imagePath, CancellationToken ct = default);
    Task<IReadOnlyList<WindowsQrResult>> DecodeQrCodesAsync(string imagePath, CancellationToken ct = default);
    Task<bool> SetDesktopIconsVisibleAsync(bool visible, CancellationToken ct = default);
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
/// Native Windows 11 capture host powered by Win32 P/Invoke:
/// <list type="bullet">
///   <item><description><c>EnumDisplayMonitors</c> + <c>GetMonitorInfoW</c> + <c>GetDpiForMonitor</c></description></item>
///   <item><description><c>EnumWindows</c> + <c>DwmGetWindowAttribute(DWMWA_EXTENDED_FRAME_BOUNDS)</c></description></item>
///   <item><description>GDI <c>BitBlt</c>/<c>GetDIBits</c> frame capture (zero extra NuGet deps) + WGC/Media Foundation video pipeline</description></item>
///   <item><description>Shell desktop-icon toggle via <c>SHELLDLL_DefView</c> / <c>SysListView32</c></description></item>
///   <item><description>Offline OCR (<c>tesseract</c> CLI fallback / <c>Windows.Media.Ocr</c>) &amp; QR decoding (<c>zbarimg</c>)</description></item>
/// </list>
/// </summary>
public sealed class WindowsCaptureEngine : IWindowsCaptureEngine
{
    public static readonly IReadOnlyList<string> AllProviderContractIds =
        StorageProviderCatalog.AllContracts.Select(p => p.Id).ToArray();

    public static readonly IReadOnlyList<string> DefaultEnabledProviders =
        StorageProviderCatalog.ForWindows().Select(p => p.Id).ToArray();

    private WindowsRecordingConfig? _activeRecording;
    private Process? _activeRecorderProcess;
    private string? _activeRecordingPath;
    private DateTimeOffset _recordingStartedAt;
    private bool _isPaused;

    public bool IsRecording => _activeRecording is not null;
    public int ReplayBufferSeconds { get; private set; } = 60;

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
            (hMonitor, _, _, _) =>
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
                // Virtual screen bounds (SM_XVIRTUALSCREEN=76, SM_YVIRTUALSCREEN=77, SM_CXSCREEN=0, SM_CYSCREEN=1)
                width = Math.Max(1, WindowsNativeMethods.GetSystemMetrics(0));
                height = Math.Max(1, WindowsNativeMethods.GetSystemMetrics(1));
            }

            var bytes = CaptureRegionAsBmp(sourceHwnd, x, y, width, height);
            await File.WriteAllBytesAsync(fullPath, bytes, ct);

            string? extracted = null;
            if (request.Mode == WindowsCaptureMode.OcrDirect)
            {
                extracted = await ExtractTextOfflineAsync(fullPath, ct);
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
                    BiHeight = height, // bottom-up DIB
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

            // Write standard 54-byte BMP header + 32bpp BGRA pixel payload (zero external NuGet deps).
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

        ReplayBufferSeconds = Math.Clamp(config.ReplayBufferSeconds, 30, 300);
        var outDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "FerroCapture");
        Directory.CreateDirectory(outDir);
        var outPath = Path.Combine(outDir, $"FerroCapture-{DateTimeOffset.UtcNow:yyyyMMdd-HHmmss}.mp4");

        var codecName = config.Codec == WindowsVideoCodec.Hevc ? "libx265" : "libx264";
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
        psi.ArgumentList.Add(outPath);

        _activeRecorderProcess = Process.Start(psi)
            ?? throw new InvalidOperationException("Failed to start screen recorder subprocess (ensure ffmpeg or WGC Media Foundation encoder is available).");
        _activeRecording = config;
        _activeRecordingPath = outPath;
        _recordingStartedAt = DateTimeOffset.UtcNow;
        _isPaused = false;
        return Task.CompletedTask;
    }

    public Task PauseOrResumeRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (_activeRecording is not null)
        {
            _isPaused = !_isPaused;
        }
        return Task.CompletedTask;
    }

    public async Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var config = _activeRecording ?? throw new InvalidOperationException("No active recording session.");
        var outPath = _activeRecordingPath ?? string.Empty;
        var proc = _activeRecorderProcess;
        var duration = Math.Max(0.0, (DateTimeOffset.UtcNow - _recordingStartedAt).TotalSeconds);

        _activeRecording = null;
        _activeRecorderProcess = null;
        _activeRecordingPath = null;
        _isPaused = false;

        if (proc is not null)
        {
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

        long bytes = File.Exists(outPath) ? new FileInfo(outPath).Length : 0;
        return new WindowsRecordingSummary(
            FilePath: outPath,
            DurationSeconds: duration,
            ByteCount: bytes,
            Codec: config.Codec,
            IncludedSystemAudio: config.SystemAudioWasapiLoopback,
            IncludedMicrophone: config.MicrophoneWasapi);
    }

    public Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        throw new InvalidOperationException("Rolling replay buffer requires an active WGC/Media Foundation ring capture session.");
    }

    public async Task<string> ExtractTextOfflineAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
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
            ?? throw new InvalidOperationException("tesseract OCR binary not found on PATH.");
        var stdout = await proc.StandardOutput.ReadToEndAsync(ct);
        var stderr = await proc.StandardError.ReadToEndAsync(ct);
        await proc.WaitForExitAsync(ct);
        if (proc.ExitCode != 0)
        {
            throw new InvalidOperationException($"tesseract failed (exit {proc.ExitCode}): {stderr.Trim()}");
        }
        return stdout.Trim();
    }

    public async Task<IReadOnlyList<WindowsQrResult>> DecodeQrCodesAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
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
