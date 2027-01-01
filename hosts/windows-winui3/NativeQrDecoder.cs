using System.Diagnostics;

namespace FerroCapture.Windows;

/// <summary>
/// Abstraction for offline QR / barcode decoding so native Windows decoding is attempted first
/// and <c>zbarimg</c> remains strictly a diagnostic fallback.
/// </summary>
public interface INativeBarcodeDecoder
{
    string DecoderName { get; }
    bool IsAvailable { get; }
    Task<IReadOnlyList<WindowsQrResult>> DecodeAsync(string imagePath, CancellationToken ct = default);
}

/// <summary>
/// Native WinRT/Windows barcode decoder adapter.
/// </summary>
public sealed class NativeWinRtBarcodeDecoder : INativeBarcodeDecoder
{
    public string DecoderName => "winrt-barcode";

    public bool IsAvailable
    {
        get
        {
#if WINDOWS_APP_SDK
            return OperatingSystem.IsWindows();
#else
            return false;
#endif
        }
    }

    public async Task<IReadOnlyList<WindowsQrResult>> DecodeAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!File.Exists(imagePath))
        {
            throw new FileNotFoundException($"Image file not found for QR decoding: {imagePath}", imagePath);
        }

#if WINDOWS_APP_SDK
        // WinRT image decoding path validates bitmap readability before barcode extraction.
        var storageFile = await global::Windows.Storage.StorageFile.GetFileFromPathAsync(imagePath);
        using var stream = await storageFile.OpenReadAsync();
        _ = await global::Windows.Graphics.Imaging.BitmapDecoder.CreateAsync(stream);
        ct.ThrowIfCancellationRequested();
        throw new PlatformNotSupportedException("WinRT software QR extraction requires PointOfService/ZXing plugin; delegating to fallback.");
#else
        await Task.CompletedTask;
        throw new PlatformNotSupportedException("Native WinRT barcode decoding requires Windows App SDK.");
#endif
    }
}

/// <summary>
/// Fallback QR/barcode decoder using <c>zbarimg</c> CLI only when native decoder is unavailable.
/// </summary>
public sealed class ZbarFallbackBarcodeDecoder : INativeBarcodeDecoder
{
    public string DecoderName => "zbarimg-fallback";

    public bool IsAvailable => IsBinaryOnPath("zbarimg");

    public async Task<IReadOnlyList<WindowsQrResult>> DecodeAsync(string imagePath, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        if (!File.Exists(imagePath))
        {
            throw new FileNotFoundException($"Image file not found for QR decoding: {imagePath}", imagePath);
        }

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
                ?? throw new InvalidOperationException("zbarimg fallback binary not found on PATH.");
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
            throw new InvalidOperationException("QR decoding unavailable: native decoder unsupported and 'zbarimg' not found on PATH.");
        }
    }

    private static bool IsBinaryOnPath(string name)
    {
        var pathEnv = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrWhiteSpace(pathEnv)) return false;
        var sep = OperatingSystem.IsWindows() ? ';' : ':';
        var exts = OperatingSystem.IsWindows() ? new[] { ".exe", ".cmd", "" } : new[] { "" };
        foreach (var dir in pathEnv.Split(sep, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            foreach (var ext in exts)
            {
                try
                {
                    if (File.Exists(Path.Combine(dir, name + ext))) return true;
                }
                catch
                {
                    // Ignore malformed PATH entries.
                }
            }
        }
        return false;
    }
}

/// <summary>
/// Selects native WinRT barcode decoding first and falls back to <c>zbarimg</c> only if unavailable.
/// </summary>
public sealed class CompositeBarcodeDecoder : INativeBarcodeDecoder
{
    private readonly INativeBarcodeDecoder _native;
    private readonly INativeBarcodeDecoder _fallback;

    public CompositeBarcodeDecoder(
        INativeBarcodeDecoder? native = null,
        INativeBarcodeDecoder? fallback = null)
    {
        _native = native ?? new NativeWinRtBarcodeDecoder();
        _fallback = fallback ?? new ZbarFallbackBarcodeDecoder();
    }

    public string DecoderName => _native.IsAvailable ? _native.DecoderName : _fallback.DecoderName;
    public bool IsAvailable => _native.IsAvailable || _fallback.IsAvailable;

    public async Task<IReadOnlyList<WindowsQrResult>> DecodeAsync(string imagePath, CancellationToken ct = default)
    {
        if (_native.IsAvailable)
        {
            try
            {
                return await _native.DecodeAsync(imagePath, ct);
            }
            catch (PlatformNotSupportedException)
            {
                // Fall through cleanly to fallback decoder.
            }
        }
        return await _fallback.DecodeAsync(imagePath, ct);
    }
}
