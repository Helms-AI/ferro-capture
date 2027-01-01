using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace FerroCapture.Windows.Views;

public sealed record ProviderRowViewModel(string Id, string DisplayName, string Note, string StatusLabel);

public sealed partial class SettingsView : UserControl
{
    private readonly WindowsSettingsStore _settingsStore;
    private readonly McpPolicyStore _policyStore;
    private readonly AuditLogStore _auditStore;
    private readonly StorageProviderClient _storageClient;
    private readonly HotkeyAndTrayHost _hotkeyHost;
    private readonly Func<WindowsAppSettings> _getSettings;
    private readonly Action<WindowsAppSettings> _onSettingsChanged;
    private bool _isLoading;

    public SettingsView(
        WindowsSettingsStore settingsStore,
        McpPolicyStore policyStore,
        AuditLogStore auditStore,
        StorageProviderClient storageClient,
        HotkeyAndTrayHost hotkeyHost,
        Func<WindowsAppSettings> getSettings,
        Action<WindowsAppSettings> onSettingsChanged)
    {
        InitializeComponent();
        _settingsStore = settingsStore;
        _policyStore = policyStore;
        _auditStore = auditStore;
        _storageClient = storageClient;
        _hotkeyHost = hotkeyHost;
        _getSettings = getSettings;
        _onSettingsChanged = onSettingsChanged;
        Refresh();
    }

    public void Refresh()
    {
        _isLoading = true;
        try
        {
            var settings = _getSettings();
            OpenInEditorToggle.IsOn = settings.OpenInEditorAfterCapture;
            OpenVideoInEditorToggle.IsOn = settings.OpenVideoInEditorAfterRecording;
            IncludeCursorStillToggle.IsOn = settings.IncludeCursorInStillCapture;
            PlayCaptureSoundToggle.IsOn = settings.PlayCaptureSound;
            AutoCopyImageToggle.IsOn = settings.AutoCopyToClipboard;
            AutoCopyVideoToggle.IsOn = settings.AutoCopyVideoToClipboard;
            AutoUploadToggle.IsOn = settings.AutoUploadAfterCapture;
            ShowQuickShelfToggle.IsOn = settings.ShowQuickShelfAfterCapture;
            foreach (var item in QuickShelfDurationCombo.Items.OfType<ComboBoxItem>())
            {
                if (int.TryParse(item.Tag?.ToString(), out var secs) && secs == settings.QuickShelfAutoDismissSeconds)
                {
                    QuickShelfDurationCombo.SelectedItem = item;
                    break;
                }
            }
            IncludeShadowToggle.IsOn = settings.IncludeWindowShadow;
            HideIconsToggle.IsOn = settings.HideDesktopIcons;
            SeparateTracksToggle.IsOn = settings.SeparateAudioTracks;
            ShowCursorVideoToggle.IsOn = settings.ShowCursorInVideo;
            SystemAudioToggle.IsOn = settings.SystemAudioOn;
            MicAudioToggle.IsOn = settings.MicOn;
            ReplaySecondsSlider.Value = settings.ReplaySeconds;
            PrivacyEnvToggle.IsOn = settings.LivePrivacyRules.FirstOrDefault(r => r.Id == "env-secrets")?.Enabled ?? true;
            PrivacySlackToggle.IsOn = settings.LivePrivacyRules.FirstOrDefault(r => r.Id == "slack-dms")?.Enabled ?? true;
            PrivacyToastToggle.IsOn = settings.LivePrivacyRules.FirstOrDefault(r => r.Id == "os-toasts")?.Enabled ?? true;

            foreach (var item in ThemeCombo.Items.OfType<ComboBoxItem>())
            {
                if (string.Equals(item.Tag?.ToString(), settings.ThemeId, StringComparison.Ordinal))
                {
                    ThemeCombo.SelectedItem = item;
                    break;
                }
            }

            foreach (var item in HotkeyPresetCombo.Items.OfType<ComboBoxItem>())
            {
                if (string.Equals(item.Tag?.ToString(), _hotkeyHost.Preset.ToString(), StringComparison.Ordinal))
                {
                    HotkeyPresetCombo.SelectedItem = item;
                    break;
                }
            }
            HotkeysList.ItemsSource = _hotkeyHost.Bindings;
            var conflicts = _hotkeyHost.DetectConflicts();
            HotkeyConflictText.Text = conflicts.Count == 0
                ? "No shortcut conflicts."
                : $"{conflicts.Count} conflict(s) detected.";

            var providerRows = StorageProviderCatalog.ForWindows().Select(p =>
            {
                var status = _storageClient.HasStoredToken(p.Id)
                    ? "Connected"
                    : _storageClient.Availability(p.Id) == StorageProviderAvailability.ComingSoon
                        ? "Coming Soon"
                        : "Available";
                return new ProviderRowViewModel(p.Id, p.DisplayName, p.Note, status);
            }).ToArray();
            ProvidersList.ItemsSource = providerRows;

            var policy = _policyStore.Load();
            AutoRedactPiiToggle.IsOn = policy.AutoRedactPii;
            AllowUploadToggle.IsOn = policy.AllowUpload;
            AllowAvToggle.IsOn = policy.AllowAv;
            PulseTrayToggle.IsOn = policy.PulseTrayOnActivity;

            var audit = _auditStore.ReadRecent(30);
            if (audit.Count == 0)
            {
                AuditEmptyText.Visibility = Visibility.Visible;
                AuditList.Visibility = Visibility.Collapsed;
            }
            else
            {
                AuditEmptyText.Visibility = Visibility.Collapsed;
                AuditList.Visibility = Visibility.Visible;
                AuditList.ItemsSource = audit;
            }
        }
        finally
        {
            _isLoading = false;
        }
    }

    private void OnCaptureSettingChanged(object sender, RoutedEventArgs e)
    {
        if (_isLoading) return;
        EmitSettings();
    }

    private void OnReplaySecondsChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_isLoading) return;
        EmitSettings();
    }

    private void OnThemeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_isLoading) return;
        EmitSettings();
    }

    private void OnHotkeyPresetChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_isLoading) return;
        var tag = (HotkeyPresetCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString();
        if (Enum.TryParse<HotkeyPreset>(tag, out var preset))
        {
            _hotkeyHost.ApplyPreset(preset);
            HotkeysList.ItemsSource = _hotkeyHost.Bindings.ToArray();
            var conflicts = _hotkeyHost.DetectConflicts();
            HotkeyConflictText.Text = conflicts.Count == 0
                ? "No shortcut conflicts."
                : $"{conflicts.Count} conflict(s) detected.";
        }
    }

    private void OnSetDefaultEditorClick(object sender, RoutedEventArgs e)
    {
        var exe = Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "ferro-capture.exe");
        _ = WindowsDefaultEditorRegistrar.RegisterForCurrentUser(exe, out var msg);
        DefaultEditorStatus.Text = msg;
    }

    private void OnPolicyChanged(object sender, RoutedEventArgs e)
    {
        if (_isLoading) return;
        _policyStore.Save(new McpPolicyConfig
        {
            AutoRedactPii = AutoRedactPiiToggle.IsOn,
            AllowUpload = AllowUploadToggle.IsOn,
            AllowAv = AllowAvToggle.IsOn,
            PulseTrayOnActivity = PulseTrayToggle.IsOn,
        });
    }

    private void EmitSettings()
    {
        var themeId = (ThemeCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "ferro";
        var dismissSecs = int.TryParse((QuickShelfDurationCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString(), out var s)
            ? s
            : QuickShelfPolicy.DefaultAutoDismissSeconds;
        var current = _getSettings();
        var updatedRules = LivePrivacyEngine.DefaultRules.Select(r => r.Id switch
        {
            "env-secrets" => r with { Enabled = PrivacyEnvToggle.IsOn },
            "slack-dms" => r with { Enabled = PrivacySlackToggle.IsOn },
            "os-toasts" => r with { Enabled = PrivacyToastToggle.IsOn },
            _ => r,
        }).ToArray();

        var updated = current with
        {
            OpenInEditorAfterCapture = OpenInEditorToggle.IsOn,
            OpenVideoInEditorAfterRecording = OpenVideoInEditorToggle.IsOn,
            IncludeCursorInStillCapture = IncludeCursorStillToggle.IsOn,
            PlayCaptureSound = PlayCaptureSoundToggle.IsOn,
            AutoCopyToClipboard = AutoCopyImageToggle.IsOn,
            AutoCopyVideoToClipboard = AutoCopyVideoToggle.IsOn,
            AutoUploadAfterCapture = AutoUploadToggle.IsOn,
            ShowQuickShelfAfterCapture = ShowQuickShelfToggle.IsOn,
            QuickShelfAutoDismissSeconds = dismissSecs,
            IncludeWindowShadow = IncludeShadowToggle.IsOn,
            HideDesktopIcons = HideIconsToggle.IsOn,
            SeparateAudioTracks = SeparateTracksToggle.IsOn,
            ShowCursorInVideo = ShowCursorVideoToggle.IsOn,
            SystemAudioOn = SystemAudioToggle.IsOn,
            MicOn = MicAudioToggle.IsOn,
            ReplaySeconds = (int)ReplaySecondsSlider.Value,
            ThemeId = themeId,
            LivePrivacyRules = updatedRules,
        };
        _settingsStore.Save(updated);
        _onSettingsChanged(updated);
    }
}
