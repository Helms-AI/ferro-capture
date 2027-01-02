using System.Text;
using System.Text.Json;
using Xunit;

namespace FerroCapture.Windows.Tests;

public sealed class WindowsHostTests : IDisposable
{
    private readonly string _tempDir;

    public WindowsHostTests()
    {
        _tempDir = Path.Combine(Path.GetTempPath(), $"ferro-win-tests-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_tempDir);
    }

    public void Dispose()
    {
        try
        {
            if (Directory.Exists(_tempDir)) Directory.Delete(_tempDir, recursive: true);
        }
        catch (IOException)
        {
            // Ignore temp cleanup failure.
        }
    }

    [Fact]
    public void HotkeyRegistry_Contains25ActionsAndNoConflictsAcrossPresets()
    {
        var expectedActions = new[]
        {
            "capture_region", "capture_window", "capture_display", "capture_scroll",
            "repeat_last_region", "self_timer_capture", "capture_region_image",
            "record_video", "record_gif", "save_replay", "pause_resume_record",
            "presenter_draw", "toggle_mic", "record_region_video",
            "ask_ai_region", "grab_text_ocr", "decode_qr", "pin_clipboard",
            "ruler_color_picker", "hide_desktop_icons",
            "open_main_app", "open_vault", "quick_upload_last", "run_pipeline_safe_share",
            "open_settings", "ask_ai_replay",
        };

        foreach (var preset in Enum.GetValues<HotkeyPreset>())
        {
            var host = new HotkeyAndTrayHost(preset);
            Assert.Equal(26, host.Bindings.Count);
            Assert.Empty(host.DetectConflicts());
            foreach (var actionId in expectedActions)
            {
                Assert.Contains(host.Bindings, b => b.ActionId == actionId);
            }
        }

        var defaultHost = new HotkeyAndTrayHost(HotkeyPreset.Ferro);
        Assert.Equal("Alt+Win+4", defaultHost.ShortcutFor(HotkeyAction.CaptureRegionImage));
        Assert.Equal("Alt+Win+5", defaultHost.ShortcutFor(HotkeyAction.RecordRegionVideo));
        Assert.Equal("Alt+Win+A", defaultHost.ShortcutFor(HotkeyAction.AskAiReplay));
    }

    [Fact]
    public void SettingsStore_RoundTripsSplitEditorQuickShelfAndLivePrivacy()
    {
        var store = new WindowsSettingsStore(_tempDir);
        var initial = store.Load();
        Assert.True(initial.OpenInEditorAfterCapture);
        Assert.True(initial.OpenVideoInEditorAfterRecording);
        Assert.False(initial.IncludeCursorInStillCapture);
        Assert.False(initial.PlayCaptureSound);
        Assert.True(initial.ShowQuickShelfAfterCapture);
        Assert.Equal(6, initial.QuickShelfAutoDismissSeconds);
        Assert.False(initial.AutoUploadAfterCapture);
        Assert.True(initial.ShowCursorInVideo);
        Assert.Equal(3, initial.LivePrivacyRules.Count);
        Assert.Equal(new[] { 3, 5, 6, 10, 15, 30, 0 }, QuickShelfPolicy.AllowedAutoDismissSeconds);

        Assert.NotNull(LivePrivacyEngine.ShouldMaskWindow(".env - Visual Studio Code", "Code", initial.LivePrivacyRules));
        Assert.NotNull(LivePrivacyEngine.ShouldMaskWindow("DM", "Slack", initial.LivePrivacyRules));
        Assert.Null(LivePrivacyEngine.ShouldMaskWindow("README.md", "Notepad", initial.LivePrivacyRules));

        var updatedRules = initial.LivePrivacyRules
            .Select(r => r.Id == "env-secrets" ? r with { Enabled = false } : r)
            .ToArray();
        store.Save(initial with
        {
            OpenInEditorAfterCapture = false,
            OpenVideoInEditorAfterRecording = true,
            IncludeCursorInStillCapture = true,
            PlayCaptureSound = true,
            ShowQuickShelfAfterCapture = false,
            QuickShelfAutoDismissSeconds = 12,
            AutoUploadAfterCapture = true,
            ShowCursorInVideo = false,
            LivePrivacyRules = updatedRules,
        });

        var reloaded = store.Load();
        Assert.False(reloaded.OpenInEditorAfterCapture);
        Assert.True(reloaded.OpenVideoInEditorAfterRecording);
        Assert.True(reloaded.IncludeCursorInStillCapture);
        Assert.True(reloaded.PlayCaptureSound);
        Assert.False(reloaded.ShowQuickShelfAfterCapture);
        Assert.Equal(12, reloaded.QuickShelfAutoDismissSeconds);
        Assert.True(reloaded.AutoUploadAfterCapture);
        Assert.False(reloaded.ShowCursorInVideo);
        Assert.Null(LivePrivacyEngine.ShouldMaskWindow(".env", "Code", reloaded.LivePrivacyRules));
    }

    [Fact]
    public async Task CliAndMcp_ExposesExact37VerbsAndPersistsSettingsAndHotkeys()
    {
        var expectedCommands = new[]
        {
            "status", "permissions", "list-displays", "list-windows",
            "capture-region", "capture-window", "capture-display",
            "record-start", "record-stop", "record-status", "replay-save",
            "scroll-stitch", "studio-export", "video-silence-trim", "video-reframe",
            "vault-sessions", "vault-diff", "ai-build-pipeline",
            "ocr-extract", "qr-decode", "redact-scan-pii",
            "vault-search", "vault-get", "vault-tag", "vault-delete",
            "storage-list-providers", "storage-upload", "storage-queue-status", "storage-retry-dlq",
            "pipeline-list", "pipeline-run",
            "hotkeys-list", "hotkeys-set", "hotkeys-preset", "ai-analyze",
            "settings-get", "settings-set",
            "capture-wait-for-change", "capture-assert-visual", "capture-annotate",
            "vault-semantic-search", "vault-dedupe", "vault-retention",
            "replay-ask-ai", "sop-generate",
        };

        Assert.Equal(45, expectedCommands.Length);
        Assert.Equal(45, WindowsAiNativeHelp.CommandSpecs.Count);
        foreach (var cmd in expectedCommands)
        {
            Assert.Contains(WindowsAiNativeHelp.CommandSpecs, s => s.Command == cmd);
        }

        var dispatcher = new WindowsCliDispatcher(_tempDir);
        var server = new WindowsMcpServer(dispatcher);
        var listResp = await server.HandleLineAsync("{\"jsonrpc\":\"2.0\",\"id\":10,\"method\":\"tools/list\"}");
        Assert.NotNull(listResp);
        using var listDoc = JsonDocument.Parse(listResp!);
        Assert.Equal(45, listDoc.RootElement.GetProperty("result").GetProperty("tools").GetArrayLength());

        var setRes = await dispatcher.DispatchAsync("settings-set", new Dictionary<string, string>
        {
            ["key"] = "quickShelfAutoDismissSeconds",
            ["value"] = "15",
        });
        Assert.True(setRes.Ok);

        var getRes = await dispatcher.DispatchAsync("settings-get", new Dictionary<string, string>
        {
            ["key"] = "quickShelfAutoDismissSeconds",
        });
        Assert.True(getRes.Ok);
        Assert.Equal(15, getRes.Data!.Value.GetProperty("value").GetInt32());

        var hkSet = await dispatcher.DispatchAsync("hotkeys-set", new Dictionary<string, string>
        {
            ["action"] = "capture_region_image",
            ["shortcut"] = "Ctrl+Alt+Shift+4",
        });
        Assert.True(hkSet.Ok);

        var hkPreset = await dispatcher.DispatchAsync("hotkeys-preset", new Dictionary<string, string>
        {
            ["preset"] = "cleanshot",
        });
        Assert.True(hkPreset.Ok);

        var reframe = await dispatcher.DispatchAsync("video-reframe", new Dictionary<string, string>
        {
            ["width"] = "3840",
            ["height"] = "2160",
            ["aspect"] = "9:16",
        });
        Assert.True(reframe.Ok);
        Assert.Equal(1215, reframe.Data!.Value.GetProperty("width").GetInt32());
        Assert.Equal(2160, reframe.Data!.Value.GetProperty("height").GetInt32());

        var built = await dispatcher.DispatchAsync("ai-build-pipeline", new Dictionary<string, string>
        {
            ["prompt"] = "capture window redact secrets ocr upload google drive",
        });
        Assert.True(built.Ok);
        Assert.Contains("Auto-Redact Secrets", built.ToJsonString());

        var perms = await dispatcher.DispatchAsync("permissions", new Dictionary<string, string>());
        Assert.True(perms.Ok);

        var qStatus = await dispatcher.DispatchAsync("storage-queue-status", new Dictionary<string, string>());
        Assert.True(qStatus.Ok);

        var aiAnalyze = await dispatcher.DispatchAsync("ai-analyze", new Dictionary<string, string>
        {
            ["mode"] = "stacktrace-pack",
            ["text"] = "token=sk-live-1234567890abcdef fatal crash",
        });
        Assert.True(aiAnalyze.Ok);
        Assert.DoesNotContain("sk-live-1234567890abcdef", aiAnalyze.ToJsonString());
    }

    [Fact]
    public void V040Engines_DHashPixelDiffRetentionTableAndEventBusWork()
    {
        // WGC/MF probe works cleanly on non-Windows hosts
        var probe = WgcMediaFoundationProbe.Probe();
        Assert.NotEmpty(probe.SelectedBackend);

        // BMP + dHash + near-duplicate clustering
        var pixelsA = new byte[16 * 16 * 4];
        var pixelsB = new byte[16 * 16 * 4];
        for (var i = 0; i < 16 * 16; i++)
        {
            var lum = (byte)((i % 16) * 16);
            pixelsA[i * 4] = lum;
            pixelsA[(i * 4) + 1] = lum;
            pixelsA[(i * 4) + 2] = lum;
            pixelsA[(i * 4) + 3] = 255;
            pixelsB[i * 4] = lum;
            pixelsB[(i * 4) + 1] = lum;
            pixelsB[(i * 4) + 2] = lum;
            pixelsB[(i * 4) + 3] = 255;
        }
        var bmpA = BmpPixelCodec.Encode32BppBmp(16, 16, pixelsA);
        var bmpB = BmpPixelCodec.DrawAnnotationRect(bmpA, 2, 2, 4, 4, 255, 0, 0);
        var grayA = BmpPixelCodec.DecodeToGray(bmpA);
        var grayB = BmpPixelCodec.DecodeToGray(bmpB);
        var hashA = PerceptualHash.ComputeDHash(grayA);
        var hashB = PerceptualHash.ComputeDHash(grayB);
        Assert.Equal(0, PerceptualHash.HammingDistance(hashA, hashA));
        Assert.NotEmpty(PerceptualHash.FindNearDuplicates([("a", hashA), ("b", hashB)], maxDistance: 16));

        // Pixel diff assertion
        var same = VisualDiffEngine.Compare(grayA, grayA);
        Assert.True(same.Passed);
        Assert.Equal(0.0, same.DiffPercent);
        var changed = VisualDiffEngine.Compare(grayA, grayB, pixelThreshold: 5, maxDiffPercent: 0.1);
        Assert.False(changed.Passed);

        // Retention planner protects tagged entries
        var now = DateTimeOffset.UtcNow;
        var entries = new[]
        {
            new VaultEntry { Id = "old-untagged", FileName = "a.bmp", FilePath = "a.bmp", Kind = "image", CreatedAtIso = now.AddDays(-120).ToString("O"), ByteCount = 100 },
            new VaultEntry { Id = "old-tagged", FileName = "b.bmp", FilePath = "b.bmp", Kind = "image", CreatedAtIso = now.AddDays(-120).ToString("O"), ByteCount = 200, Tags = ["keep"] },
        };
        var plan = RetentionPlanner.Plan(entries, new HashSet<string>(), now, new RetentionPolicy(90, ProtectPinnedAndTagged: true));
        Assert.Single(plan.Remove);
        Assert.Equal("old-untagged", plan.Remove[0].Id);
        Assert.Equal(100, plan.ReclaimBytes);

        // Table detection & CSV/Markdown formatting
        var rows = SmartClipboardFormatter.DetectTable(
        [
            new("Name", 0.0, 0.0, 0.1, 0.02),
            new("Value", 0.2, 0.0, 0.1, 0.02),
            new("Plan", 0.0, 0.1, 0.1, 0.02),
            new("Pro, Plus", 0.2, 0.1, 0.1, 0.02),
        ]);
        Assert.Contains("| Name | Value |", SmartClipboardFormatter.ToMarkdownTable(rows));
        Assert.Contains("\"Pro, Plus\"", SmartClipboardFormatter.ToCsv(rows));

        // Auto-pipeline routing & PII-scrubbed event bus + SOP generation
        var matched = AutoPipelineRouter.Match(
            new CaptureContext("Code", "app.env", "region"),
            [new("r1", "Redact Env", "Code", ".env", "safe-share")]);
        Assert.Single(matched);

        var bus = new CaptureEventBus(_tempDir);
        bus.Publish("capture.created", "user@example.com");
        var evs = bus.ReadRecent(5);
        Assert.Single(evs);
        Assert.Equal(1, evs[0].SchemaVersion);
        Assert.DoesNotContain("user@example.com", evs[0].Target);

        var sop = WorkflowDocumentGenerator.Generate("sop-guide", "FerroCapture", "token=sk-live-1234567890abcdef done");
        Assert.True(sop.ScrubbedPii);
        Assert.DoesNotContain("sk-live-1234567890abcdef", sop.Markdown);
    }

    [Fact]
    public void SettingsStore_RoundTripsPersistenceAndClampsBounds()
    {
        var store = new WindowsSettingsStore(_tempDir);
        var initial = store.Load();
        Assert.True(initial.AutoCopyToClipboard);
        Assert.True(initial.OpenInEditorAfterCapture);
        Assert.True(initial.OpenVideoInEditorAfterRecording);
        Assert.False(initial.AutoCopyVideoToClipboard);
        Assert.Equal("ferro", initial.ThemeId);

        store.Save(initial with
        {
            OpenInEditorAfterCapture = true,
            AutoCopyToClipboard = false,
            AutoCopyVideoToClipboard = true,
            ThemeId = "obsidian",
            ReplaySeconds = 999,
            CountdownSeconds = -3,
            VideoCursorSmoothing = 2.5,
        });

        var reloaded = store.Load();
        Assert.True(reloaded.OpenInEditorAfterCapture);
        Assert.False(reloaded.AutoCopyToClipboard);
        Assert.True(reloaded.AutoCopyVideoToClipboard);
        Assert.Equal("obsidian", reloaded.ThemeId);
        Assert.Equal(300, reloaded.ReplaySeconds);
        Assert.Equal(0, reloaded.CountdownSeconds);
        Assert.Equal(1.0, reloaded.VideoCursorSmoothing);

        var reset = store.Reset();
        Assert.Equal("ferro", reset.ThemeId);
        Assert.Equal(60, reset.ReplaySeconds);
    }

    [Fact]
    public void StorageProviderAvailability_GoogleActiveOthersComingSoonUnlessConfigured()
    {
        var emptyEnv = new Dictionary<string, string>();
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("local", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("google-drive", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("google-photos", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("nextcloud", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("s3", environment: emptyEnv));

        Assert.Equal(StorageProviderAvailability.ComingSoon, OAuthAppConfig.Availability("onedrive", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.ComingSoon, OAuthAppConfig.Availability("dropbox", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.ComingSoon, OAuthAppConfig.Availability("box", environment: emptyEnv));

        var configuredEnv = new Dictionary<string, string>
        {
            ["FERRO_OAUTH_ONEDRIVE_CLIENT_ID"] = "custom-ms-id",
        };
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("onedrive", environment: configuredEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("dropbox", customClientId: "custom-db-id", environment: emptyEnv));
        Assert.Equal(StorageProviderAvailability.Available, OAuthAppConfig.Availability("box", environment: emptyEnv, isConnected: true));

        // Zero committed fake placeholder client IDs on any contract descriptor.
        foreach (var provider in StorageProviderCatalog.AllContracts)
        {
            Assert.Null(provider.DefaultClientId);
        }
        Assert.DoesNotContain(StorageProviderCatalog.ForWindows(), p => p.Id == "icloud");
    }

    [Fact]
    public void McpPolicyStore_DefaultsFailClosedAndEnforcesPolicy()
    {
        var policyStore = new McpPolicyStore(_tempDir);
        var defaultPolicy = policyStore.Load();
        Assert.True(defaultPolicy.AutoRedactPii);
        Assert.False(defaultPolicy.AllowUpload);
        Assert.False(defaultPolicy.AllowAv);

        var audit = new AuditLogStore(_tempDir);
        var guard = new McpPolicyGuard(defaultPolicy, audit);

        var uploadDenied = guard.Check("storage-upload", new Dictionary<string, string>());
        Assert.NotNull(uploadDenied);
        Assert.Equal("POLICY_UPLOAD_DISABLED", uploadDenied!.Code);

        var avDenied = guard.Check("record-start", new Dictionary<string, string> { ["mic"] = "true" });
        Assert.NotNull(avDenied);
        Assert.Equal("POLICY_AV_DISABLED", avDenied!.Code);

        var videoOnlyAllowed = guard.Check("record-start", new Dictionary<string, string> { ["fps"] = "60" });
        Assert.Null(videoOnlyAllowed);

        policyStore.Save(defaultPolicy with { AllowUpload = true, AllowAv = true });
        var updated = policyStore.Load();
        Assert.True(updated.AllowUpload);
        Assert.True(updated.AllowAv);
    }

    [Fact]
    public void RollingReplayBuffer_PrunesExpiredAndBuildsConcatManifest()
    {
        var buffer = new RollingReplayBuffer(maxWindowSeconds: 30, segmentDurationSeconds: 5);
        var now = DateTimeOffset.UtcNow;

        for (var i = 0; i < 10; i++)
        {
            buffer.AddSegment(new RollingReplaySegment(
                $@"C:\Temp\ring-{i:D6}.ts",
                now.AddSeconds(-45 + (i * 5)),
                5.0,
                1024));
        }

        var pruned = buffer.PruneExpired(now, deleteFiles: false);
        Assert.True(pruned.Count >= 3);

        var remaining = buffer.Snapshot();
        Assert.All(remaining, s => Assert.True(s.CreatedAtUtc >= now.AddSeconds(-30)));

        var selected = buffer.SelectForSave(lastSeconds: 10);
        Assert.Equal(2, selected.Count);

        var manifest = RollingReplayBuffer.BuildConcatManifest(
            [@"C:\Captures\it's-1.ts", @"C:\Captures\ring-2.ts"]);
        Assert.Contains("file 'C:/Captures/it'\\''s-1.ts'", manifest);
        Assert.Contains("file 'C:/Captures/ring-2.ts'", manifest);
    }

    [Fact]
    public void SegmentedRecordingPlan_ExcludesPausedIntervalsFromDuration()
    {
        var plan = new SegmentedRecordingPlan();
        var t0 = DateTimeOffset.UtcNow;

        plan.BeginSegment(@"C:\tmp\seg-0001.ts", t0);
        plan.EndCurrentSegment(t0.AddSeconds(10), isPause: true);
        Assert.True(plan.IsPaused);
        Assert.Equal(1, plan.PauseCount);

        // 20s pause gap excluded.
        plan.BeginSegment(@"C:\tmp\seg-0002.ts", t0.AddSeconds(30));
        plan.EndCurrentSegment(t0.AddSeconds(45), isPause: false);

        Assert.False(plan.IsPaused);
        Assert.Equal(2, plan.Segments.Count);
        Assert.Equal(25.0, plan.TotalActiveDurationSeconds(t0.AddSeconds(45)), precision: 3);
    }

    [Fact]
    public void ClipboardHelper_BuildsValidDibAndDropFilesPayloads()
    {
        var bmp = new byte[54 + 16];
        bmp[0] = (byte)'B';
        bmp[1] = (byte)'M';
        bmp[14] = 40;
        var dib = WindowsClipboardHelper.BuildDibFromBmp(bmp);
        Assert.Equal(bmp.Length - 14, dib.Length);
        Assert.Equal(40, dib[0]);
        Assert.Throws<ArgumentException>(() => WindowsClipboardHelper.BuildDibFromBmp([0, 1, 2]));

        var drop = WindowsClipboardHelper.BuildDropFilesPayload([@"C:\a.png", @"C:\b.mp4"]);
        Assert.Equal(20, BitConverter.ToInt32(drop, 0)); // pFiles offset
        Assert.Equal(1, BitConverter.ToInt32(drop, 16)); // fWide = TRUE
        var paths = Encoding.Unicode.GetString(drop, 20, drop.Length - 20);
        Assert.Equal("C:\\a.png\0C:\\b.mp4\0\0", paths);
    }

    [Fact]
    public void FileActivationRouter_MapsImagesAndVideosCorrectly()
    {
        foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp" })
        {
            Assert.Equal("studio_image", FileActivationRouter.ResolveTargetScreen($@"C:\dir\file{ext}"));
        }
        Assert.Equal("studio_video", FileActivationRouter.ResolveTargetScreen(@"C:\dir\clip.mp4"));
        Assert.Equal("studio_video", FileActivationRouter.ResolveTargetScreen(@"C:\dir\clip.MOV"));
        Assert.Null(FileActivationRouter.ResolveTargetScreen(@"C:\dir\notes.txt"));
    }

    [Fact]
    public void DefaultEditorRegistrar_CoversAllSupportedImageExtensions()
    {
        var entries = WindowsDefaultEditorRegistrar.BuildRegistrationEntries(@"C:\Apps\ferro-capture.exe");
        foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp" })
        {
            Assert.Contains(entries, e =>
                e.HiveAndSubKey.EndsWith(@"Capabilities\FileAssociations", StringComparison.Ordinal)
                && e.ValueName == ext
                && e.ValueData == WindowsDefaultEditorRegistrar.ProgId);
        }
    }

    [Fact]
    public async Task CliAndMcp_HelpSchemaAndPolicyEnforcement()
    {
        using var doc = JsonDocument.Parse(WindowsAiNativeHelp.RootHelpJson());
        Assert.Equal(1, doc.RootElement.GetProperty("schema_version").GetInt32());
        Assert.Equal("windows-x86_64", doc.RootElement.GetProperty("platform").GetString());
        Assert.True(doc.RootElement.GetProperty("commands").GetArrayLength() >= 10);

        var dispatcher = new WindowsCliDispatcher(_tempDir);
        var server = new WindowsMcpServer(dispatcher);

        var initResp = await server.HandleLineAsync("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{}}");
        Assert.NotNull(initResp);
        using var initDoc = JsonDocument.Parse(initResp!);
        Assert.Equal("ferro-capture", initDoc.RootElement.GetProperty("result").GetProperty("serverInfo").GetProperty("name").GetString());

        var listResp = await server.HandleLineAsync("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}");
        Assert.NotNull(listResp);
        using var listDoc = JsonDocument.Parse(listResp!);
        Assert.True(listDoc.RootElement.GetProperty("result").GetProperty("tools").GetArrayLength() >= 10);

        var denyResp = await server.HandleLineAsync("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"storage_upload\",\"arguments\":{\"provider\":\"google-drive\",\"id\":\"x\"}}}");
        Assert.NotNull(denyResp);
        using var denyDoc = JsonDocument.Parse(denyResp!);
        Assert.True(denyDoc.RootElement.GetProperty("result").GetProperty("isError").GetBoolean());
        Assert.Contains("POLICY_UPLOAD_DISABLED", denyResp);

        var statusResp = await server.HandleLineAsync("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"capture_status\",\"arguments\":{}}}");
        Assert.NotNull(statusResp);
        using var statusDoc = JsonDocument.Parse(statusResp!);
        Assert.False(statusDoc.RootElement.GetProperty("result").GetProperty("isError").GetBoolean());

        var piiResult = PiiScanner.Scan("token=sk-live-1234567890abcdef email=user@example.com");
        Assert.DoesNotContain("sk-live-1234567890abcdef", piiResult.RedactedText);
        Assert.DoesNotContain("user@example.com", piiResult.RedactedText);
        Assert.Equal(2, piiResult.Findings.Count);
    }

    private sealed class RecordingEngine : IWindowsCaptureEngine
    {
        public WindowsCaptureRequest? LastCapture { get; private set; }
        public bool RecordingStarted { get; private set; }
        public bool IsRecording => RecordingStarted;
        public bool IsRecordingPaused => false;
        public bool IsRollingReplayActive => false;
        public int ReplayBufferSeconds => 60;

        public Task<IReadOnlyList<WindowsDisplayInfo>> ListDisplaysAsync(CancellationToken ct = default) => throw new NotSupportedException();
        public Task<IReadOnlyList<WindowsWindowInfo>> ListWindowsAsync(CancellationToken ct = default) => throw new NotSupportedException();
        public Task<WindowsCaptureArtifact> CaptureAsync(WindowsCaptureRequest request, CancellationToken ct = default)
        {
            LastCapture = request;
            throw new NotSupportedException("test engine");
        }
        public Task StartRecordingAsync(WindowsRecordingConfig config, CancellationToken ct = default)
        {
            RecordingStarted = true;
            return Task.CompletedTask;
        }
        public Task PauseOrResumeRecordingAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<WindowsRecordingSummary> StopRecordingAsync(CancellationToken ct = default) => throw new NotSupportedException();
        public Task StartRollingReplayAsync(WindowsRecordingConfig config, CancellationToken ct = default) => Task.CompletedTask;
        public Task StopRollingReplayAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<WindowsRecordingSummary> SaveRollingReplayAsync(string outputDirectory, CancellationToken ct = default) => throw new NotSupportedException();
        public Task<string> ExtractTextOfflineAsync(string imagePath, CancellationToken ct = default) => throw new NotSupportedException();
        public Task<IReadOnlyList<WindowsQrResult>> DecodeQrCodesAsync(string imagePath, CancellationToken ct = default) => throw new NotSupportedException();
        public Task<bool> SetDesktopIconsVisibleAsync(bool visible, CancellationToken ct = default) => Task.FromResult(true);
    }

    private static byte[] OnePixelBmp()
    {
        var bmp = new byte[58];
        bmp[0] = (byte)'B'; bmp[1] = (byte)'M'; bmp[2] = 58; bmp[10] = 54; bmp[14] = 40; bmp[18] = 1; bmp[22] = 1; bmp[26] = 1; bmp[28] = 24;
        return bmp;
    }

    private static Dictionary<string, string> Args(params (string Key, string Value)[] pairs)
        => pairs.ToDictionary(p => p.Key, p => p.Value, StringComparer.Ordinal);

    [Fact]
    public async Task Commands_RefuseWhatWindowsCannotDoInsteadOfIgnoringIt()
    {
        var engine = new RecordingEngine();
        var dispatcher = new WindowsCliDispatcher(_tempDir, engine);

        foreach (var ignored in new[] { "region", "window_id", "camera", "duration" })
        {
            var refused = await dispatcher.DispatchAsync("record-start", Args((ignored, "true")), "MCP", allowAvOverride: true);
            Assert.Equal("UNSUPPORTED_ARGUMENT", refused.Error?.Code);
        }
        Assert.False(engine.RecordingStarted);

        // A typed command ends at once, so it cannot hold a recording open.
        var typed = await dispatcher.DispatchAsync("record-start", Args(), "CLI");
        Assert.Equal("RECORDING_NEEDS_SESSION", typed.Error?.Code);
        Assert.False(engine.RecordingStarted);
        Assert.True((await dispatcher.DispatchAsync("record-start", Args(("mic", "false"), ("camera", "false")), "MCP")).Ok);

        // Comparing two images works. Watching the screen does not.
        Assert.Equal("NOT_SUPPORTED", (await dispatcher.DispatchAsync("capture-wait-for-change", Args())).Error?.Code);
        var image = Path.Combine(_tempDir, "same.bmp");
        await File.WriteAllBytesAsync(image, OnePixelBmp());
        var compared = await dispatcher.DispatchAsync("capture-wait-for-change", Args(("left", image), ("right", image), ("threshold", "1")));
        Assert.False(compared.Data?.GetProperty("passed").GetBoolean());
        var pipeline = new PipelineDefinition { Id = "p1", Name = "Share", Trigger = "manual", Steps = ["capture"] };
        new PipelineStore(_tempDir).Save([pipeline]);
        Assert.Equal("NOT_SUPPORTED", (await dispatcher.DispatchAsync("pipeline-run", Args(("id", pipeline.Id)))).Error?.Code);
    }

    [Fact]
    public async Task CaptureRegion_UsesTheRegionAndNeverFallsBackToTheWholeScreen()
    {
        var engine = new RecordingEngine();
        var dispatcher = new WindowsCliDispatcher(_tempDir, engine);
        await dispatcher.DispatchAsync("capture-region", Args(("region", "10,20,300,200"), ("out", _tempDir)));
        Assert.Equal(new WindowsCaptureRect(10, 20, 300, 200), engine.LastCapture?.Region);

        var fresh = new RecordingEngine();
        dispatcher = new WindowsCliDispatcher(_tempDir, fresh);
        foreach (var bad in new[] { "", "1,2,3", "1,2,0,5", "a,b,c,d" })
        {
            Assert.Equal("INVALID_ARGUMENT", (await dispatcher.DispatchAsync("capture-region", Args(("region", bad)))).Error?.Code);
        }
        Assert.Equal("MISSING_ARG", (await dispatcher.DispatchAsync("capture-region", Args())).Error?.Code);
        Assert.Equal("MISSING_ARG", (await dispatcher.DispatchAsync("capture-window", Args())).Error?.Code);
        Assert.Null(fresh.LastCapture);
    }

    [Fact]
    public async Task VaultRetention_DeletesOnlyWhenApplyIsTrue()
    {
        var dispatcher = new WindowsCliDispatcher(_tempDir);
        foreach (var (args, dryRun) in new[] { (Args(), true), (Args(("apply", "false")), true), (Args(("apply", "true")), false) })
        {
            var reply = await dispatcher.DispatchAsync("vault-retention", args);
            Assert.Equal(dryRun, reply.Data?.GetProperty("dryRun").GetBoolean());
        }
        Assert.Equal("UNSUPPORTED_ARGUMENT", (await dispatcher.DispatchAsync("vault-retention", Args(("use_trash", "true"), ("apply", "true")))).Error?.Code);

        // Windows does not record uploads, so an old capture stays unless the caller says it need not be uploaded.
        var store = new VaultIndexStore(_tempDir);
        store.Upsert(new VaultEntry { Id = "old", FileName = "a.bmp", FilePath = "a.bmp", Kind = "image", CreatedAtIso = "2020-01-01T00:00:00Z", ByteCount = 1, ProviderId = "box" });
        await dispatcher.DispatchAsync("vault-retention", Args(("apply", "true")));
        Assert.Single(store.Load());
        await dispatcher.DispatchAsync("vault-retention", Args(("apply", "true"), ("uploaded_only", "false")));
        Assert.Empty(store.Load());
    }

    [Fact]
    public async Task CheckedInput_RunsCallsPrintsRepliesAndAuditsRefusals()
    {
        var server = new WindowsMcpServer(new WindowsCliDispatcher(_tempDir));
        Assert.Equal("{\"id\":1}", await server.HandleCheckedLineAsync("={\"id\":1}"));
        var ran = await server.HandleCheckedLineAsync("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"hotkeys_list\",\"arguments\":{}}}");
        Assert.Contains("\"isError\":false", ran);
        Assert.Equal("{\"id\":3}", await server.HandleCheckedLineAsync("!storage-upload\tbox\t{\"id\":3}"));
        var entry = new AuditLogStore(_tempDir).ReadRecent(1)[0];
        Assert.Equal(("storage-upload", "box", "denied"), (entry.Tool, entry.Target, entry.Status));
        Assert.Contains("-32603", await server.HandleCheckedLineAsync("!broken"));
        // Policy is checked again here, so a faulty front end cannot turn on the microphone.
        Assert.Contains("POLICY_AV_DISABLED", await server.HandleCheckedLineAsync("{\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"record_start\",\"arguments\":{\"mic\":\"true\"}}}"));
    }

    [Fact]
    public async Task CheckedCommand_RunsEnforcesPolicyAndFailsClosed()
    {
        var folder = JsonSerializer.Serialize(_tempDir);
        Task<CheckedCommand.Outcome> Run(string json) => CheckedCommand.RunAsync(json, "/unused", null);

        var ran = await Run($"{{\"state_dir\":{folder},\"command\":\"hotkeys-list\",\"arguments\":{{}}}}");
        Assert.Equal(0, ran.ExitCode);
        Assert.Equal(new CheckedCommand.Outcome("a\nb", 0), await Run("{\"reply\":\"a\\nb\",\"exit_code\":0}"));
        Assert.Contains("windows-x86_64", (await Run("{\"command\":\"help\",\"arguments\":{}}")).Reply);

        var refused = await Run($"{{\"reply\":\"no\",\"exit_code\":1,\"state_dir\":{folder},\"refused_command\":\"storage-upload\",\"refused_target\":\"box\"}}");
        Assert.Equal(new CheckedCommand.Outcome("no", 1), refused);
        Assert.Equal("CLI", new AuditLogStore(_tempDir).ReadRecent(1)[0].Harness);

        var mic = await Run($"{{\"state_dir\":{folder},\"command\":\"record-start\",\"arguments\":{{\"mic\":\"true\"}}}}");
        Assert.Equal(1, mic.ExitCode);
        Assert.Contains("POLICY_AV_DISABLED", mic.Reply);
        foreach (var broken in new[] { "", "{}", "garbage", "null", "{\"command\":\"status\",\"arguments\":{\"a\":1}}" })
        {
            var outcome = await Run(broken);
            Assert.Equal(1, outcome.ExitCode);
            Assert.Contains("INVALID_CHECKED_COMMAND", outcome.Reply);
        }
    }

    [Fact]
    public async Task Host_RunsNothingWithoutTheSharedProgram()
    {
        using var output = new StringWriter();
        var code = await WindowsCliMcpHost.RunAsync(["status"], output, _tempDir, sharedProgram: Path.Combine(_tempDir, "missing.exe"));
        Assert.Equal(1, code);
        Assert.Contains("RUNTIME_MISSING", output.ToString());
    }

}
