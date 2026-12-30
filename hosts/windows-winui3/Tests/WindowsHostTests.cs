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
    public void SettingsStore_RoundTripsPersistenceAndClampsBounds()
    {
        var store = new WindowsSettingsStore(_tempDir);
        var initial = store.Load();
        Assert.True(initial.AutoCopyToClipboard);
        Assert.False(initial.OpenInEditorAfterCapture);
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
    public async Task CliAndMcp_HelpSchemaLlmsSizeAndPolicyEnforcement()
    {
        var llms = WindowsAiNativeHelp.LlmsCheatSheet();
        var llmsBytes = Encoding.UTF8.GetByteCount(llms);
        Assert.InRange(llmsBytes, 1, 2047);

        using var outWriter = new StringWriter();
        var code = await WindowsCliMcpHost.RunAsync(["help", "--json"], TextReader.Null, outWriter, _tempDir);
        Assert.Equal(0, code);
        using var doc = JsonDocument.Parse(outWriter.ToString());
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
}
