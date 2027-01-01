using System.Runtime.InteropServices;

namespace FerroCapture.Windows;

public enum HotkeyCategory
{
    Still,
    Video,
    Tools,
    App,
}

public enum HotkeyPreset
{
    Ferro,
    MacosNative,
    CleanShot,
    ShareX,
}

/// <summary>
/// Canonical 26 global hotkey actions matching <c>@ferro/hotkeys@1</c> and macOS <c>HotkeyAction</c> 1:1.
/// </summary>
public enum HotkeyAction
{
    // Still Capture (7)
    CaptureRegion,
    CaptureWindow,
    CaptureDisplay,
    CaptureScroll,
    RepeatLastRegion,
    SelfTimerCapture,
    CaptureRegionImage,
    // Video & Replay (7)
    RecordVideo,
    RecordGif,
    SaveReplay,
    PauseResumeRecord,
    PresenterDraw,
    ToggleMic,
    RecordRegionVideo,
    // Tools, OCR & Pins (7)
    AskAiRegion,
    AskAiReplay,
    GrabTextOcr,
    DecodeQr,
    PinClipboard,
    RulerColorPicker,
    HideDesktopIcons,
    // App, Vault & Pipelines (5)
    OpenMainApp,
    OpenVault,
    QuickUploadLast,
    RunPipelineSafeShare,
    OpenSettings,
}

public sealed record HotkeyBinding(
    HotkeyAction Action,
    string ActionId,
    string Title,
    HotkeyCategory Category,
    string DisplayString,
    uint Win32Modifiers,
    uint Win32VirtualKey);

public sealed record HotkeyConflict(string Shortcut, IReadOnlyList<HotkeyAction> Actions);

public sealed record TrayMenuItem(
    string Id,
    string Title,
    string? Shortcut = null,
    string? StatusSuffix = null);

public sealed record TrayMenuSection(
    string Id,
    string Heading,
    IReadOnlyList<TrayMenuItem> Items);

public interface IGlobalHotkeyBackend
{
    bool Register(int atomId, uint win32Modifiers, uint win32VirtualKey);
    void Unregister(int atomId);
}

/// <summary>
/// Real Win32 <c>RegisterHotKey</c> / <c>UnregisterHotKey</c> backend bound to a message-loop HWND.
/// </summary>
public sealed class Win32GlobalHotkeyBackend : IGlobalHotkeyBackend
{
    private readonly IntPtr _windowHandle;

    public Win32GlobalHotkeyBackend(IntPtr windowHandle)
    {
        _windowHandle = windowHandle;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    public bool Register(int atomId, uint win32Modifiers, uint win32VirtualKey)
    {
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("Win32 RegisterHotKey requires Windows 10/11.");
        }
        return RegisterHotKey(_windowHandle, atomId, win32Modifiers, win32VirtualKey);
    }

    public void Unregister(int atomId)
    {
        if (!OperatingSystem.IsWindows()) return;
        _ = UnregisterHotKey(_windowHandle, atomId);
    }
}

/// <summary>
/// Complete <c>@ferro/hotkeys@1</c> registry (all 26 actions, 4 presets, conflict detector)
/// plus Win32 <c>RegisterHotKey</c> backend and full NotifyIcon categorized tray menu builder.
/// </summary>
public sealed class HotkeyAndTrayHost
{
    private const uint ModAlt = 0x0001;
    private const uint ModControl = 0x0002;
    private const uint ModShift = 0x0004;
    private const uint ModWin = 0x0008;
    private const uint ModNoRepeat = 0x4000;

    private readonly IGlobalHotkeyBackend? _backend;
    private readonly List<int> _registeredIds = [];

    public HotkeyPreset Preset { get; private set; }
    public List<HotkeyBinding> Bindings { get; private set; }

    public HotkeyAndTrayHost(HotkeyPreset preset = HotkeyPreset.Ferro, IGlobalHotkeyBackend? backend = null)
    {
        _backend = backend;
        Preset = preset;
        Bindings = BuildPresetBindings(preset).ToList();
    }

    public static string ActionIdFor(HotkeyAction action) => action switch
    {
        HotkeyAction.CaptureRegion => "capture_region",
        HotkeyAction.CaptureWindow => "capture_window",
        HotkeyAction.CaptureDisplay => "capture_display",
        HotkeyAction.CaptureScroll => "capture_scroll",
        HotkeyAction.RepeatLastRegion => "repeat_last_region",
        HotkeyAction.SelfTimerCapture => "self_timer_capture",
        HotkeyAction.CaptureRegionImage => "capture_region_image",
        HotkeyAction.RecordVideo => "record_video",
        HotkeyAction.RecordGif => "record_gif",
        HotkeyAction.SaveReplay => "save_replay",
        HotkeyAction.PauseResumeRecord => "pause_resume_record",
        HotkeyAction.PresenterDraw => "presenter_draw",
        HotkeyAction.ToggleMic => "toggle_mic",
        HotkeyAction.RecordRegionVideo => "record_region_video",
        HotkeyAction.AskAiRegion => "ask_ai_region",
        HotkeyAction.AskAiReplay => "ask_ai_replay",
        HotkeyAction.GrabTextOcr => "grab_text_ocr",
        HotkeyAction.DecodeQr => "decode_qr",
        HotkeyAction.PinClipboard => "pin_clipboard",
        HotkeyAction.RulerColorPicker => "ruler_color_picker",
        HotkeyAction.HideDesktopIcons => "hide_desktop_icons",
        HotkeyAction.OpenMainApp => "open_main_app",
        HotkeyAction.OpenVault => "open_vault",
        HotkeyAction.QuickUploadLast => "quick_upload_last",
        HotkeyAction.RunPipelineSafeShare => "run_pipeline_safe_share",
        HotkeyAction.OpenSettings => "open_settings",
        _ => throw new ArgumentOutOfRangeException(nameof(action), action, null),
    };

    public string ShortcutFor(HotkeyAction action)
        => Bindings.FirstOrDefault(b => b.Action == action)?.DisplayString ?? string.Empty;

    public void ApplyPreset(HotkeyPreset preset)
    {
        UnregisterAll();
        Preset = preset;
        Bindings = BuildPresetBindings(preset).ToList();
        RegisterAll();
    }

    public void UpdateBinding(HotkeyAction action, string displayString)
    {
        var trimmed = displayString.Trim();
        if (string.IsNullOrEmpty(trimmed)) return;
        var idx = Bindings.FindIndex(b => b.Action == action);
        if (idx >= 0)
        {
            var existing = Bindings[idx];
            Bindings[idx] = existing with { DisplayString = trimmed };
        }
    }

    public IReadOnlyList<HotkeyConflict> DetectConflicts()
    {
        return Bindings
            .Where(b => !string.IsNullOrWhiteSpace(b.DisplayString))
            .GroupBy(b => b.DisplayString.Trim(), StringComparer.OrdinalIgnoreCase)
            .Where(g => g.Count() > 1)
            .OrderBy(g => g.Key, StringComparer.OrdinalIgnoreCase)
            .Select(g => new HotkeyConflict(g.Key, g.Select(b => b.Action).ToArray()))
            .ToArray();
    }

    public int RegisterAll()
    {
        if (_backend is null) return 0;
        UnregisterAll();
        var count = 0;
        for (var i = 0; i < Bindings.Count; i++)
        {
            var b = Bindings[i];
            var atomId = 0x4643 + i; // "FC" base range
            if (_backend.Register(atomId, b.Win32Modifiers | ModNoRepeat, b.Win32VirtualKey))
            {
                _registeredIds.Add(atomId);
                count++;
            }
        }
        return count;
    }

    public void UnregisterAll()
    {
        if (_backend is null) return;
        foreach (var id in _registeredIds)
        {
            _backend.Unregister(id);
        }
        _registeredIds.Clear();
    }

    /// <summary>
    /// Full categorized NotifyIcon tray menu matching macOS <c>HotkeyRegistry.buildTrayMenu</c> 1:1.
    /// </summary>
    public IReadOnlyList<TrayMenuSection> BuildTrayMenu(
        string defaultProviderName,
        int replaySeconds,
        bool isRecording,
        bool hideDesktopIcons,
        int recentCount)
    {
        return
        [
            new("app", "FerroCapture",
            [
                new("open_main_app", "Open FerroCapture", ShortcutFor(HotkeyAction.OpenMainApp),
                    isRecording ? "Recording" : $"Replay {replaySeconds}s · Ready"),
            ]),
            new("still", "Capture Still",
            [
                new("capture_region", "Capture Region", ShortcutFor(HotkeyAction.CaptureRegion)),
                new("capture_region_image", "Capture Region to Image Editor", ShortcutFor(HotkeyAction.CaptureRegionImage)),
                new("capture_window", "Smart Window", ShortcutFor(HotkeyAction.CaptureWindow)),
                new("capture_display", "Fullscreen / Display", ShortcutFor(HotkeyAction.CaptureDisplay)),
                new("capture_scroll", "Scrolling 2D Capture", ShortcutFor(HotkeyAction.CaptureScroll)),
                new("repeat_last_region", "Repeat Last Region", ShortcutFor(HotkeyAction.RepeatLastRegion)),
                new("self_timer_capture", "Self-Timer Capture", "3s / 5s ▸"),
            ]),
            new("video", "Video & Motion",
            [
                new("record_video", "Record Video 4K", ShortcutFor(HotkeyAction.RecordVideo)),
                new("record_region_video", "Record Region Video", ShortcutFor(HotkeyAction.RecordRegionVideo)),
                new("record_gif", "Record GIF / WebP", ShortcutFor(HotkeyAction.RecordGif)),
                new("save_replay", $"Save Rolling Replay ({replaySeconds}s)", ShortcutFor(HotkeyAction.SaveReplay)),
                new("pause_resume_record", "Pause / Resume Recording", ShortcutFor(HotkeyAction.PauseResumeRecord)),
                new("presenter_draw", "Presenter Draw & Laser", ShortcutFor(HotkeyAction.PresenterDraw)),
            ]),
            new("tools", "Tools & Utilities",
            [
                new("ask_ai_region", "Ask AI About Region", ShortcutFor(HotkeyAction.AskAiRegion)),
                new("ask_ai_replay", "Ask AI About Last 30s", ShortcutFor(HotkeyAction.AskAiReplay)),
                new("grab_text_ocr", "Grab Text (Offline OCR)", ShortcutFor(HotkeyAction.GrabTextOcr)),
                new("decode_qr", "Decode QR / Barcode", ShortcutFor(HotkeyAction.DecodeQr)),
                new("pin_clipboard", "Pin Clipboard to Screen", ShortcutFor(HotkeyAction.PinClipboard)),
                new("ruler_color_picker", "Ruler & Color Picker", ShortcutFor(HotkeyAction.RulerColorPicker)),
                new("hide_desktop_icons", "Hide Desktop Icons", ShortcutFor(HotkeyAction.HideDesktopIcons),
                    hideDesktopIcons ? "On" : "Off"),
            ]),
            new("footer", "Destinations & App",
            [
                new("save_target", "Save Target", StatusSuffix: $"{defaultProviderName} ▸"),
                new("recent_captures", "Recent Captures", StatusSuffix: $"{recentCount} items ▸"),
                new("run_pipeline", "Run Pipeline", StatusSuffix: "▸"),
                new("open_vault", "Vault", ShortcutFor(HotkeyAction.OpenVault)),
                new("open_settings", "Settings", ShortcutFor(HotkeyAction.OpenSettings)),
                new("quit", "Quit", "Alt+F4"),
            ]),
        ];
    }

    public static IReadOnlyList<HotkeyBinding> BuildPresetBindings(HotkeyPreset preset)
    {
        var baseList = new List<HotkeyBinding>
        {
            // Still Capture (7)
            Make(HotkeyAction.CaptureRegion, "Capture Region", HotkeyCategory.Still, "Ctrl+Shift+4", ModControl | ModShift, 0x34),
            Make(HotkeyAction.CaptureWindow, "Smart Window", HotkeyCategory.Still, "Ctrl+Shift+W", ModControl | ModShift, 0x57),
            Make(HotkeyAction.CaptureDisplay, "Fullscreen / Display", HotkeyCategory.Still, "Ctrl+Shift+3", ModControl | ModShift, 0x33),
            Make(HotkeyAction.CaptureScroll, "Scrolling 2D Capture", HotkeyCategory.Still, "Ctrl+Shift+S", ModControl | ModShift, 0x53),
            Make(HotkeyAction.RepeatLastRegion, "Repeat Last Region", HotkeyCategory.Still, "Ctrl+Shift+L", ModControl | ModShift, 0x4C),
            Make(HotkeyAction.SelfTimerCapture, "Self-Timer Capture", HotkeyCategory.Still, "Ctrl+Shift+T", ModControl | ModShift, 0x54),
            Make(HotkeyAction.CaptureRegionImage, "Capture Region to Image Editor", HotkeyCategory.Still, "Alt+Win+4", ModAlt | ModWin, 0x34),
            // Video & Replay (7)
            Make(HotkeyAction.RecordVideo, "Record Video 4K", HotkeyCategory.Video, "Ctrl+Shift+5", ModControl | ModShift, 0x35),
            Make(HotkeyAction.RecordGif, "Record GIF / WebP", HotkeyCategory.Video, "Ctrl+Shift+G", ModControl | ModShift, 0x47),
            Make(HotkeyAction.SaveReplay, "Save Rolling Replay", HotkeyCategory.Video, "Ctrl+Shift+R", ModControl | ModShift, 0x52),
            Make(HotkeyAction.PauseResumeRecord, "Pause / Resume Recording", HotkeyCategory.Video, "Ctrl+Shift+Space", ModControl | ModShift, 0x20),
            Make(HotkeyAction.PresenterDraw, "Presenter Draw & Laser", HotkeyCategory.Video, "Ctrl+Shift+D", ModControl | ModShift, 0x44),
            Make(HotkeyAction.ToggleMic, "Toggle Microphone", HotkeyCategory.Video, "Ctrl+Shift+M", ModControl | ModShift, 0x4D),
            Make(HotkeyAction.RecordRegionVideo, "Record Region Video", HotkeyCategory.Video, "Alt+Win+5", ModAlt | ModWin, 0x35),
            // Tools, OCR & Pins (7)
            Make(HotkeyAction.AskAiRegion, "Ask AI About Region", HotkeyCategory.Tools, "Ctrl+Shift+A", ModControl | ModShift, 0x41),
            Make(HotkeyAction.AskAiReplay, "Ask AI About Last 30s", HotkeyCategory.Tools, "Alt+Win+A", ModAlt | ModWin, 0x41),
            Make(HotkeyAction.GrabTextOcr, "Grab Text (Offline OCR)", HotkeyCategory.Tools, "Ctrl+Shift+O", ModControl | ModShift, 0x4F),
            Make(HotkeyAction.DecodeQr, "Decode QR / Barcode", HotkeyCategory.Tools, "Ctrl+Shift+Q", ModControl | ModShift, 0x51),
            Make(HotkeyAction.PinClipboard, "Pin Clipboard to Screen", HotkeyCategory.Tools, "Ctrl+Alt+P", ModControl | ModAlt, 0x50),
            Make(HotkeyAction.RulerColorPicker, "Ruler & Color Picker", HotkeyCategory.Tools, "Ctrl+Shift+P", ModControl | ModShift, 0x50),
            Make(HotkeyAction.HideDesktopIcons, "Hide Desktop Icons", HotkeyCategory.Tools, "Ctrl+Shift+H", ModControl | ModShift, 0x48),
            // App, Vault & Pipelines (5)
            Make(HotkeyAction.OpenMainApp, "Open FerroCapture", HotkeyCategory.App, "Ctrl+Alt+F", ModControl | ModAlt, 0x46),
            Make(HotkeyAction.OpenVault, "Open Local Vault", HotkeyCategory.App, "Ctrl+Shift+V", ModControl | ModShift, 0x56),
            Make(HotkeyAction.QuickUploadLast, "Quick-Upload Last Capture", HotkeyCategory.App, "Ctrl+Shift+U", ModControl | ModShift, 0x55),
            Make(HotkeyAction.RunPipelineSafeShare, "Pipeline: Share Safe Capture", HotkeyCategory.App, "Ctrl+Shift+1", ModControl | ModShift, 0x31),
            Make(HotkeyAction.OpenSettings, "Open Preferences", HotkeyCategory.App, "Ctrl+,", ModControl, 0xBC),
        };

        return preset switch
        {
            HotkeyPreset.Ferro => baseList,
            HotkeyPreset.MacosNative => baseList.Select(b => b.Action switch
            {
                HotkeyAction.CaptureRegion => b with { DisplayString = "Ctrl+Alt+Shift+4", Win32Modifiers = ModControl | ModAlt | ModShift },
                HotkeyAction.CaptureDisplay => b with { DisplayString = "Ctrl+Alt+Shift+3", Win32Modifiers = ModControl | ModAlt | ModShift },
                HotkeyAction.RecordVideo => b with { DisplayString = "Ctrl+Alt+Shift+5", Win32Modifiers = ModControl | ModAlt | ModShift },
                _ => b,
            }).ToArray(),
            HotkeyPreset.CleanShot => baseList.Select(b => b.Action switch
            {
                HotkeyAction.CaptureRegion => b with { DisplayString = "Ctrl+Shift+2", Win32VirtualKey = 0x32 },
                HotkeyAction.CaptureScroll => b with { DisplayString = "Ctrl+Shift+6", Win32VirtualKey = 0x36 },
                HotkeyAction.GrabTextOcr => b with { DisplayString = "Ctrl+Shift+7", Win32VirtualKey = 0x37 },
                HotkeyAction.PinClipboard => b with { DisplayString = "Ctrl+Shift+8", Win32VirtualKey = 0x38 },
                _ => b,
            }).ToArray(),
            HotkeyPreset.ShareX => baseList.Select(b => b.Action switch
            {
                HotkeyAction.CaptureRegion => b with { DisplayString = "Ctrl+Print", Win32Modifiers = ModControl, Win32VirtualKey = 0x2C },
                HotkeyAction.CaptureWindow => b with { DisplayString = "Alt+Print", Win32Modifiers = ModAlt, Win32VirtualKey = 0x2C },
                HotkeyAction.CaptureDisplay => b with { DisplayString = "Print", Win32Modifiers = 0, Win32VirtualKey = 0x2C },
                HotkeyAction.RecordVideo => b with { DisplayString = "Shift+Print", Win32Modifiers = ModShift, Win32VirtualKey = 0x2C },
                _ => b,
            }).ToArray(),
            _ => baseList,
        };
    }

    private static HotkeyBinding Make(
        HotkeyAction action,
        string title,
        HotkeyCategory category,
        string displayString,
        uint win32Modifiers,
        uint win32VirtualKey)
        => new(action, ActionIdFor(action), title, category, displayString, win32Modifiers, win32VirtualKey);
}
