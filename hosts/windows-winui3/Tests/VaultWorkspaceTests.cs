using System.Text.Json;
using Xunit;

namespace FerroCapture.Windows.Tests;

public sealed class VaultWorkspaceTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), Path.GetRandomFileName());

    private static VaultEntry Capture(string id, string time, string text) => new()
    {
        Id = id, FileName = $"{id}.png", FilePath = $"local-only/{id}.png", Kind = "image",
        CreatedAtIso = time, ByteCount = 7, SourceApp = "Browser", OcrText = text,
    };

    public void Dispose()
    {
        if (Directory.Exists(_dir)) Directory.Delete(_dir, true);
    }

    [Fact]
    public async Task MultipleWritersKeepAllEntriesAndStaleUpdatesFail()
    {
        await Task.WhenAll(Enumerable.Range(0, 12).Select(i => Task.Run(() =>
            new VaultIndexStore(_dir).Upsert(Capture(i.ToString(), "2026-01-01T10:00:00Z", "test")))));
        var store = new VaultIndexStore(_dir);
        Assert.Equal(12, store.Load().Count);
        var first = store.Load()[0];
        store.Upsert(first with { Tags = ["first"] });
        Assert.Throws<InvalidOperationException>(() => store.Upsert(first with { Tags = ["stale"] }));
        Assert.Single(store.Search("first"));
    }

    [Fact]
    public async Task McpVaultDefaultsToNoAccessAndRefusesMutations()
    {
        var store = new VaultIndexStore(_dir);
        store.Upsert(Capture("a","2026-01-01T10:00:00Z","payment timeout"));
        var cli = new WindowsCliDispatcher(_dir);
        var args = new Dictionary<string,string> { ["id"] = "a" };
        Assert.False((await cli.DispatchAsync("vault_search",args,"MCP")).Ok);
        Assert.False((await cli.DispatchAsync("vault_delete",args,"MCP")).Ok);
        Assert.Single(store.Load());
        Assert.True((await cli.DispatchAsync("vault_get",args)).Ok);
    }

    [Fact]
    public async Task SessionsSplitAfterAGap()
    {
        var store = new VaultIndexStore(_dir);
        store.Upsert(Capture("a","2026-01-01T10:00:00Z","one"));
        store.Upsert(Capture("b","2026-01-01T10:02:00Z","two"));
        store.Upsert(Capture("c","2026-01-01T11:00:00Z","three"));
        var result = await new WindowsCliDispatcher(_dir).DispatchAsync("vault_sessions",new Dictionary<string,string>());
        Assert.Equal(2,result.Data!.Value.GetProperty("sessionCount").GetInt32());
    }

    [Fact]
    public async Task SelectionGrantChecksRevisionsAndRevocation()
    {
        var store = new VaultIndexStore(_dir);
        var one = Capture("a","2026-01-01T10:00:00Z","payment timeout");
        store.Upsert(one);
        store.Upsert(Capture("b","2026-01-01T10:02:00Z","unrelated"));
        var cli = new WindowsCliDispatcher(_dir);
        var args = new Dictionary<string,string> { ["sources"] = """[{"id":"a","revision":1}]""" };
        store.Grant([one], DateTimeOffset.UtcNow.AddHours(-1));
        Assert.Empty(store.Granted());
        store.Grant([one], DateTimeOffset.UtcNow);
        var brief = await cli.DispatchAsync("vault_get", args, "MCP");
        Assert.True(brief.Ok);
        Assert.Contains("payment timeout", brief.Data!.Value.GetProperty("markdown").GetString());
        Assert.DoesNotContain("local-only", brief.ToJsonString());
        Assert.DoesNotContain("unrelated", brief.ToJsonString());
        Assert.True((await cli.DispatchAsync("ai_analyze",args,"MCP")).Ok);
        Assert.False((await cli.DispatchAsync("vault_get",new Dictionary<string,string>{{"id","b"}},"MCP")).Ok);
        Assert.Throws<InvalidOperationException>(() => store.Grant([one,one], DateTimeOffset.UtcNow));
        store.Revoke();
        Assert.False((await cli.DispatchAsync("vault_get",args,"MCP")).Ok);
        store.Grant([one], DateTimeOffset.UtcNow);
        store.Upsert(one with { Notes = "after review" });
        Assert.Empty(store.Granted());
    }

    [Fact]
    public void SearchEvidenceAndBriefStayBounded()
    {
        var store = new VaultIndexStore(_dir);
        var one = Capture("a","2026-01-01T10:00:00Z","message timeout") with { SessionName = "Checkout", IsKept = true };
        store.Upsert(one);
        Assert.Single(store.Search("checkout", "kept"));
        Assert.Contains("timeout", VaultWorkspace.Match(one, "timeout"));
        var text = "buyer" + "@" + "example.org";
        var brief = VaultWorkspace.Brief([one with { OcrText = text + " " + new string('x', 20000) }]);
        Assert.DoesNotContain(text, brief.Markdown);
        Assert.True(brief.IsTruncated);
        Assert.Throws<InvalidOperationException>(() => VaultWorkspace.Brief([]));
        Assert.Equal(2, VaultWorkspace.Sessions([one, one with { Id="b", SourceApp="Terminal"}]).Single().Count);
    }

    [Fact]
    public void CaptureRegistrationMatchesStudioAndCli()
    {
        var store = new VaultIndexStore(_dir);
        var artifact = new WindowsCaptureArtifact("shot.png", WindowsCaptureMode.Display, 1920, 1080, 8000, "2026-01-01T10:00:00Z","timeout");
        VaultEntry capture = store.Register(artifact);
        var recording = new WindowsRecordingSummary("walkthrough.mp4", 37.6, 50000, WindowsVideoCodec.H264, false, false);
        VaultEntry video = store.Register(recording);
        Assert.Equal(capture.Id, store.Search("timeout").Single().Id);
        Assert.Equal(37.6,store.Search("","video").Single().DurationSeconds);
        Assert.Equal("local", video.ProviderId);
        Assert.NotEqual(capture.Id,video.Id);
    }

    [Fact]
    public void CaptureNamesDoNotCollideWhenTheClockIsFrozen()
    {
        var now = DateTimeOffset.UtcNow;
        var names = Enumerable.Range(0,10).Select(_ => WindowsCaptureEngine.NewOutputStamp(now));
        Assert.Equal(10, names.Distinct().Count());
    }

    [Fact]
    public void RecreatedIdDoesNotReviveOldAccess()
    {
        var store = new VaultIndexStore(_dir);
        var old = store.Upsert(Capture("a","2026-01-01T10:00:00Z","one"));
        store.Grant([old], DateTimeOffset.UtcNow);
        Assert.True(store.Delete(old.Id));
        store.Upsert(old with { OcrText="replacement" });
        Assert.Empty(store.Granted());
    }

    [Fact]
    public void OrderedScreenTextComparisonIgnoresBlankOrUnchangedLines()
    {
        var earlier = Capture("a","2026-01-01T10:00:00Z","Checkout\nPending\n");
        var later = Capture("b","2026-01-01T10:01:00Z","Checkout\r\nPaid\n ");
        var change = VaultWorkspace.Compare(earlier, later);
        Assert.Equal("Paid", Assert.Single(change.Added));
        Assert.Equal("Pending", Assert.Single(change.Removed));
    }
}
