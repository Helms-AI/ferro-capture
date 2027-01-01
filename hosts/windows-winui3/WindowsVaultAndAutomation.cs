using System.Numerics;
using System.Text;
using System.Text.Json;

namespace FerroCapture.Windows;

public sealed record GrayImage(int Width, int Height, byte[] Luminance);

public sealed record DuplicateCluster(string RepresentativeId, IReadOnlyList<string> MemberIds, int MaxHammingDistance);

public sealed record VisualDiffResult(
    int Width,
    int Height,
    int TotalPixels,
    int ChangedPixels,
    double DiffPercent,
    bool Passed);

public sealed record SemanticSearchHit(VaultEntry Entry, double Score, IReadOnlyList<string> MatchedTerms);

public sealed record RetentionPolicy(
    int MaxAgeDays = 90,
    bool ProtectPinnedAndTagged = true,
    bool OnlyUploaded = false);

public sealed record RetentionPlan(
    IReadOnlyList<VaultEntry> Keep,
    IReadOnlyList<VaultEntry> Remove,
    long ReclaimBytes);

public enum ClipboardFormatPreset
{
    RawImage,
    MarkdownImage,
    MarkdownTable,
    CsvTable,
    PlainOcr,
}

public sealed record OcrTextBlock(string Text, double X, double Y, double Width, double Height);

public sealed record PipelineTriggerRule(
    string Id,
    string Name,
    string? AppPattern,
    string? TitlePattern,
    string PipelineId,
    bool Enabled = true);

public sealed record CaptureContext(string? SourceApp, string? WindowTitle, string Mode);

public sealed record CaptureLifecycleEvent(
    int SchemaVersion,
    string EventId,
    string Kind,
    string TimestampIso,
    string Target,
    IReadOnlyDictionary<string, string>? Metadata = null);

public sealed record WorkflowDocumentResult(
    string Format,
    string Markdown,
    int StepCount,
    bool ScrubbedPii);

/// <summary>
/// Minimal 24/32-bpp BMP reader/writer + grayscale converter (zero external NuGet deps).
/// </summary>
public static class BmpPixelCodec
{
    public static byte[] Encode32BppBmp(int width, int height, byte[] bgraPixels)
    {
        const int headerSize = 54;
        var imageSize = width * height * 4;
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
        Buffer.BlockCopy(bgraPixels, 0, bmp, headerSize, Math.Min(imageSize, bgraPixels.Length));
        return bmp;
    }

    public static GrayImage DecodeToGray(byte[] bmpBytes)
    {
        if (bmpBytes.Length < 54 || bmpBytes[0] != (byte)'B' || bmpBytes[1] != (byte)'M')
        {
            throw new ArgumentException("Input is not a valid BMP payload.", nameof(bmpBytes));
        }
        var dataOffset = BitConverter.ToInt32(bmpBytes, 10);
        var width = BitConverter.ToInt32(bmpBytes, 18);
        var rawHeight = BitConverter.ToInt32(bmpBytes, 22);
        var bpp = BitConverter.ToUInt16(bmpBytes, 28);
        if (width <= 0 || rawHeight == 0 || (bpp != 24 && bpp != 32))
        {
            throw new NotSupportedException($"Unsupported BMP geometry ({width}x{rawHeight}, {bpp}bpp).");
        }
        var height = Math.Abs(rawHeight);
        var bottomUp = rawHeight > 0;
        var bytesPerPx = bpp / 8;
        var rowStride = ((width * bytesPerPx) + 3) & ~3;
        var lum = new byte[width * height];

        for (var y = 0; y < height; y++)
        {
            var srcRow = bottomUp ? (height - 1 - y) : y;
            var rowStart = dataOffset + (srcRow * rowStride);
            for (var x = 0; x < width; x++)
            {
                var p = rowStart + (x * bytesPerPx);
                if (p + 2 >= bmpBytes.Length) break;
                var b = bmpBytes[p];
                var g = bmpBytes[p + 1];
                var r = bmpBytes[p + 2];
                lum[(y * width) + x] = (byte)(((r * 77) + (g * 150) + (b * 29)) >> 8);
            }
        }
        return new GrayImage(width, height, lum);
    }

    public static byte[] DrawAnnotationRect(byte[] bmpBytes, int x, int y, int w, int h, byte r, byte g, byte b)
    {
        if (bmpBytes.Length < 54 || bmpBytes[0] != (byte)'B' || bmpBytes[1] != (byte)'M')
        {
            throw new ArgumentException("Input is not a valid BMP payload.", nameof(bmpBytes));
        }
        var copy = (byte[])bmpBytes.Clone();
        var dataOffset = BitConverter.ToInt32(copy, 10);
        var width = BitConverter.ToInt32(copy, 18);
        var rawHeight = BitConverter.ToInt32(copy, 22);
        var bpp = BitConverter.ToUInt16(copy, 28);
        var height = Math.Abs(rawHeight);
        var bottomUp = rawHeight > 0;
        var bytesPerPx = bpp / 8;
        var rowStride = ((width * bytesPerPx) + 3) & ~3;

        var x0 = Math.Clamp(x, 0, Math.Max(0, width - 1));
        var y0 = Math.Clamp(y, 0, Math.Max(0, height - 1));
        var x1 = Math.Clamp(x + Math.Max(1, w) - 1, 0, Math.Max(0, width - 1));
        var y1 = Math.Clamp(y + Math.Max(1, h) - 1, 0, Math.Max(0, height - 1));

        void SetPx(int px, int py)
        {
            var srcRow = bottomUp ? (height - 1 - py) : py;
            var offset = dataOffset + (srcRow * rowStride) + (px * bytesPerPx);
            if (offset + 2 >= copy.Length) return;
            copy[offset] = b;
            copy[offset + 1] = g;
            copy[offset + 2] = r;
            if (bytesPerPx == 4 && offset + 3 < copy.Length) copy[offset + 3] = 255;
        }

        for (var px = x0; px <= x1; px++) { SetPx(px, y0); SetPx(px, y1); }
        for (var py = y0; py <= y1; py++) { SetPx(x0, py); SetPx(x1, py); }
        return copy;
    }
}

/// <summary>
/// 64-bit difference hash (<c>dHash</c>) for near-duplicate vault clustering.
/// </summary>
public static class PerceptualHash
{
    public static ulong ComputeDHash(GrayImage image)
    {
        const int cols = 9;
        const int rows = 8;
        var samples = new byte[cols * rows];
        for (var r = 0; r < rows; r++)
        {
            var sy = Math.Min(image.Height - 1, (int)((r + 0.5) * image.Height / rows));
            for (var c = 0; c < cols; c++)
            {
                var sx = Math.Min(image.Width - 1, (int)((c + 0.5) * image.Width / cols));
                samples[(r * cols) + c] = image.Luminance[(sy * image.Width) + sx];
            }
        }

        ulong hash = 0;
        var bit = 0;
        for (var r = 0; r < rows; r++)
        {
            for (var c = 0; c < cols - 1; c++)
            {
                if (samples[(r * cols) + c] > samples[(r * cols) + c + 1])
                {
                    hash |= 1UL << bit;
                }
                bit++;
            }
        }
        return hash;
    }

    public static int HammingDistance(ulong left, ulong right)
        => BitOperations.PopCount(left ^ right);

    public static IReadOnlyList<DuplicateCluster> FindNearDuplicates(
        IReadOnlyList<(string Id, ulong Hash)> items,
        int maxDistance = 6)
    {
        var visited = new HashSet<string>(StringComparer.Ordinal);
        var clusters = new List<DuplicateCluster>();

        for (var i = 0; i < items.Count; i++)
        {
            if (visited.Contains(items[i].Id)) continue;
            var members = new List<string> { items[i].Id };
            var maxSeen = 0;
            for (var j = i + 1; j < items.Count; j++)
            {
                if (visited.Contains(items[j].Id)) continue;
                var dist = HammingDistance(items[i].Hash, items[j].Hash);
                if (dist <= maxDistance)
                {
                    members.Add(items[j].Id);
                    visited.Add(items[j].Id);
                    if (dist > maxSeen) maxSeen = dist;
                }
            }
            if (members.Count > 1)
            {
                visited.Add(items[i].Id);
                clusters.Add(new DuplicateCluster(items[i].Id, members, maxSeen));
            }
        }
        return clusters;
    }
}

/// <summary>
/// Deterministic pixel-diff assertion engine for <c>capture-assert-visual</c> and <c>capture-wait-for-change</c>.
/// </summary>
public static class VisualDiffEngine
{
    public static VisualDiffResult Compare(
        GrayImage left,
        GrayImage right,
        byte pixelThreshold = 12,
        double maxDiffPercent = 1.0)
    {
        var w = Math.Min(left.Width, right.Width);
        var h = Math.Min(left.Height, right.Height);
        var total = Math.Max(1, Math.Max(left.Width * left.Height, right.Width * right.Height));
        var changed = Math.Abs((left.Width * left.Height) - (right.Width * right.Height));

        for (var y = 0; y < h; y++)
        {
            for (var x = 0; x < w; x++)
            {
                var l = left.Luminance[(y * left.Width) + x];
                var r = right.Luminance[(y * right.Width) + x];
                if (Math.Abs(l - r) > pixelThreshold)
                {
                    changed++;
                }
            }
        }

        var pct = (double)changed * 100.0 / total;
        return new VisualDiffResult(w, h, total, changed, Math.Round(pct, 4), pct <= maxDiffPercent);
    }
}

/// <summary>
/// Offline semantic + synonym vault search over <see cref="VaultEntry"/> metadata and OCR text.
/// </summary>
public static class SemanticVaultSearcher
{
    private static readonly IReadOnlyDictionary<string, string[]> Synonyms = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase)
    {
        ["error"] = ["error", "exception", "fail", "crash", "fatal", "stacktrace", "red"],
        ["oauth"] = ["oauth", "login", "token", "auth", "signin", "pkce"],
        ["settings"] = ["settings", "preferences", "config", "hotkey", "policy"],
        ["terminal"] = ["terminal", "shell", "powershell", "cmd", "console"],
    };

    public static IReadOnlyList<SemanticSearchHit> Search(
        string query,
        IReadOnlyList<VaultEntry> entries,
        int limit = 20)
    {
        var terms = query
            .Split([' ', '\t', ',', ';', ':'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(t => t.ToLowerInvariant())
            .Distinct()
            .ToArray();

        if (terms.Length == 0)
        {
            return entries.Take(limit).Select(e => new SemanticSearchHit(e, 1.0, Array.Empty<string>())).ToArray();
        }

        var hits = new List<SemanticSearchHit>();
        foreach (var entry in entries)
        {
            var corpus = string.Join(' ',
                entry.FileName, entry.Notes, entry.DisplayTitle, entry.SessionName,
                entry.Kind,
                entry.SourceApp ?? string.Empty,
                entry.OcrText ?? string.Empty,
                string.Join(' ', entry.Tags)).ToLowerInvariant();

            var matched = new List<string>();
            double score = 0;
            foreach (var term in terms)
            {
                var expanded = Synonyms.TryGetValue(term, out var syns) ? syns : [term];
                var hit = expanded.FirstOrDefault(s => corpus.Contains(s, StringComparison.Ordinal));
                if (hit is not null)
                {
                    matched.Add(hit);
                    score += string.Equals(hit, term, StringComparison.Ordinal) ? 2.0 : 1.0;
                }
            }
            if (score > 0)
            {
                hits.Add(new SemanticSearchHit(entry, score, matched));
            }
        }

        return hits.OrderByDescending(h => h.Score).Take(Math.Max(1, limit)).ToArray();
    }
}

/// <summary>
/// Safe vault retention planner (protects tagged/pinned entries by default; dry-run first).
/// </summary>
public static class RetentionPlanner
{
    public static RetentionPlan Plan(
        IReadOnlyList<VaultEntry> entries,
        IReadOnlySet<string> uploadedEntryIds,
        DateTimeOffset nowUtc,
        RetentionPolicy policy)
    {
        var cutoff = nowUtc.AddDays(-Math.Max(1, policy.MaxAgeDays));
        var keep = new List<VaultEntry>();
        var remove = new List<VaultEntry>();
        long reclaim = 0;

        foreach (var entry in entries)
        {
            var isProtected = entry.IsKept || (policy.ProtectPinnedAndTagged && entry.Tags.Count > 0);
            var isUploaded = uploadedEntryIds.Contains(entry.Id);
            var parsed = DateTimeOffset.TryParse(entry.CreatedAtIso, out var createdAt) ? createdAt : nowUtc;
            var isExpired = parsed < cutoff;

            if (!isProtected && isExpired && (!policy.OnlyUploaded || isUploaded))
            {
                remove.Add(entry);
                reclaim += Math.Max(0, entry.ByteCount);
            }
            else
            {
                keep.Add(entry);
            }
        }

        return new RetentionPlan(keep, remove, reclaim);
    }

    public static int Execute(RetentionPlan plan, bool dryRun, VaultIndexStore vaultStore)
    {
        if (dryRun) return 0;
        var deleted = 0;
        foreach (var entry in plan.Remove)
        {
            if (vaultStore.Delete(entry.Id, entry.Revision))
            {
                deleted++;
            }
        }
        return deleted;
    }
}

/// <summary>
/// OCR table detector + smart clipboard formatter (Markdown / RFC 4180 CSV / plain text).
/// </summary>
public static class SmartClipboardFormatter
{
    public static IReadOnlyList<IReadOnlyList<string>> DetectTable(IReadOnlyList<OcrTextBlock> blocks, double rowTolerance = 0.03)
    {
        if (blocks.Count == 0) return Array.Empty<IReadOnlyList<string>>();
        var sorted = blocks.OrderBy(b => b.Y).ThenBy(b => b.X).ToArray();
        var rows = new List<List<OcrTextBlock>>();
        foreach (var block in sorted)
        {
            var existing = rows.LastOrDefault();
            if (existing is null || Math.Abs(existing[0].Y - block.Y) > rowTolerance)
            {
                rows.Add([block]);
            }
            else
            {
                existing.Add(block);
            }
        }

        return rows
            .Select(r => (IReadOnlyList<string>)r.OrderBy(c => c.X).Select(c => c.Text.Trim()).ToArray())
            .ToArray();
    }

    public static string ToMarkdownTable(IReadOnlyList<IReadOnlyList<string>> rows)
    {
        if (rows.Count == 0) return string.Empty;
        var cols = rows.Max(r => r.Count);
        var sb = new StringBuilder();
        for (var i = 0; i < rows.Count; i++)
        {
            var padded = rows[i].Concat(Enumerable.Repeat(string.Empty, cols - rows[i].Count));
            sb.Append("| ").Append(string.Join(" | ", padded)).AppendLine(" |");
            if (i == 0)
            {
                sb.Append("| ").Append(string.Join(" | ", Enumerable.Repeat("---", cols))).AppendLine(" |");
            }
        }
        return sb.ToString().TrimEnd();
    }

    public static string ToCsv(IReadOnlyList<IReadOnlyList<string>> rows)
    {
        static string Esc(string cell)
            => cell.Contains(',') || cell.Contains('"') || cell.Contains('\n')
                ? $"\"{cell.Replace("\"", "\"\"")}\""
                : cell;

        return string.Join('\n', rows.Select(r => string.Join(',', r.Select(Esc))));
    }

    public static string Format(ClipboardFormatPreset preset, string text, string? imagePath = null, IReadOnlyList<OcrTextBlock>? blocks = null)
        => preset switch
        {
            ClipboardFormatPreset.MarkdownImage => $"![Capture]({imagePath ?? "capture.png"})",
            ClipboardFormatPreset.MarkdownTable => ToMarkdownTable(DetectTable(blocks ?? Array.Empty<OcrTextBlock>())),
            ClipboardFormatPreset.CsvTable => ToCsv(DetectTable(blocks ?? Array.Empty<OcrTextBlock>())),
            _ => text,
        };
}

/// <summary>
/// Context-aware auto-pipeline matcher.
/// </summary>
public static class AutoPipelineRouter
{
    public static IReadOnlyList<PipelineTriggerRule> Match(
        CaptureContext context,
        IReadOnlyList<PipelineTriggerRule> rules)
    {
        return rules.Where(r =>
        {
            if (!r.Enabled) return false;
            var appOk = string.IsNullOrWhiteSpace(r.AppPattern)
                || (context.SourceApp?.Contains(r.AppPattern, StringComparison.OrdinalIgnoreCase) ?? false);
            var titleOk = string.IsNullOrWhiteSpace(r.TitlePattern)
                || (context.WindowTitle?.Contains(r.TitlePattern, StringComparison.OrdinalIgnoreCase) ?? false);
            return appOk && titleOk;
        }).ToArray();
    }
}

/// <summary>
/// Append-only <c>schema_version: 1</c> JSONL lifecycle event bus (<c>events.jsonl</c>) with PII redaction.
/// </summary>
public sealed class CaptureEventBus
{
    private readonly object _gate = new();
    public string FilePath { get; }

    public CaptureEventBus(string? stateDirectory = null)
    {
        var dir = string.IsNullOrWhiteSpace(stateDirectory)
            ? WindowsAppPaths.GetDefaultStateDirectory()
            : stateDirectory;
        FilePath = Path.Combine(dir, "events.jsonl");
    }

    public CaptureLifecycleEvent Publish(string kind, string target, IReadOnlyDictionary<string, string>? metadata = null)
    {
        var safeTarget = PiiScanner.Scan(target).RedactedText;
        var ev = new CaptureLifecycleEvent(
            SchemaVersion: 1,
            EventId: Guid.NewGuid().ToString("N")[..12],
            Kind: kind,
            TimestampIso: DateTimeOffset.UtcNow.ToString("O"),
            Target: safeTarget,
            Metadata: metadata);

        var line = JsonSerializer.Serialize(ev, new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            WriteIndented = false,
        });

        lock (_gate)
        {
            var dir = Path.GetDirectoryName(FilePath);
            if (!string.IsNullOrWhiteSpace(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(FilePath, line + Environment.NewLine);
        }
        return ev;
    }

    public IReadOnlyList<CaptureLifecycleEvent> ReadRecent(int limit = 50)
    {
        if (limit <= 0 || !File.Exists(FilePath)) return Array.Empty<CaptureLifecycleEvent>();
        var lines = File.ReadAllLines(FilePath);
        var result = new List<CaptureLifecycleEvent>(Math.Min(limit, lines.Length));
        for (var i = lines.Length - 1; i >= 0 && result.Count < limit; i--)
        {
            var raw = lines[i].Trim();
            if (raw.Length == 0) continue;
            var ev = JsonSerializer.Deserialize<CaptureLifecycleEvent>(raw, AtomicJsonFile.SerializerOptions);
            if (ev is not null) result.Add(ev);
        }
        return result;
    }
}

/// <summary>
/// Generates PII-scrubbed Markdown SOP guides, PR walkthroughs, and bug tickets.
/// </summary>
public static class WorkflowDocumentGenerator
{
    public static WorkflowDocumentResult Generate(
        string format,
        string appName,
        string? transcriptOrText,
        IReadOnlyList<string>? steps = null)
    {
        var normFormat = (format ?? "sop-guide").Trim().ToLowerInvariant();
        var rawBody = transcriptOrText ?? string.Empty;
        var scanned = PiiScanner.Scan(rawBody);
        var safeApp = string.IsNullOrWhiteSpace(appName) ? "Application" : appName.Trim();
        var stepList = steps is { Count: > 0 }
            ? steps.Select(s => PiiScanner.Scan(s).RedactedText).ToArray()
            : ["Open " + safeApp, "Perform captured workflow", "Verify final output"];

        var heading = normFormat switch
        {
            "pr-walkthrough" => $"# PR Walkthrough — {safeApp}",
            "bug-ticket" => $"# Bug Report — {safeApp}",
            _ => $"# SOP Guide — {safeApp}",
        };

        var sb = new StringBuilder();
        sb.AppendLine(heading);
        sb.AppendLine();
        sb.AppendLine("## Steps");
        for (var i = 0; i < stepList.Length; i++)
        {
            sb.Append(i + 1).Append(". ").AppendLine(stepList[i]);
        }
        if (!string.IsNullOrWhiteSpace(scanned.RedactedText))
        {
            sb.AppendLine();
            sb.AppendLine("## Context");
            sb.AppendLine(scanned.RedactedText);
        }

        return new WorkflowDocumentResult(normFormat, sb.ToString().TrimEnd(), stepList.Length, scanned.Findings.Count > 0);
    }
}

public sealed record VaultSource(string Id, long Revision);
public sealed record VaultGrant(DateTimeOffset ExpiresAt, VaultSource[] Sources);
public sealed record VaultBrief(string Markdown, VaultSource[] Sources, bool IsTruncated);
public sealed record VaultSession(string App, int Count, string[] EntryIds);
public sealed record VaultMatch(string Id, long Revision, string Kind, string CreatedAtIso, string Title, string Excerpt);
public sealed record ScreenTextChanges(string[] Added, string[] Removed);

public static class VaultWorkspace
{
    public static ScreenTextChanges Compare(VaultEntry earlier, VaultEntry later)
    {
        static string[] Lines(VaultEntry item) => (item.OcrText ?? "").Split('\n',
            StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        var before = Lines(earlier);
        var after = Lines(later);
        return new ScreenTextChanges(after.Except(before).ToArray(), before.Except(after).ToArray());
    }

    public static string Match(VaultEntry entry, string query)
    {
        if (string.IsNullOrWhiteSpace(query)) return "";
        var q = query.Trim();
        (string Label, string? Value)[] fields = [
            ("Title",entry.DisplayTitle), ("App",entry.SourceApp), ("Session",entry.SessionName),
            ("Screen text",entry.OcrText), ("Notes",entry.Notes), ("Tag",string.Join(" ",entry.Tags)),
            ("Date",entry.CreatedAtIso), ("File",entry.FileName)
        ];
        foreach (var (label,text) in fields)
        {
            if (string.IsNullOrEmpty(text)) continue;
            int index = text.IndexOf(q, StringComparison.OrdinalIgnoreCase);
            if (index < 0) continue;
            int start = Math.Max(0,index-36), end = Math.Min(text.Length,index+q.Length+60);
            return $"{label} · {(start > 0 ? "…" : "")}{text[start..end]}{(end < text.Length ? "…" : "")}";
        }
        return "";
    }

    public static VaultSession[] Sessions(IEnumerable<VaultEntry> entries)
    {
        var groups = new List<List<VaultEntry>>();
        var latest = new Dictionary<(bool Manual, string Label),(DateTimeOffset When,List<VaultEntry> Items)>();
        foreach (var item in entries.OrderByDescending(e => e.CreatedAtIso))
        {
            bool manual = !string.IsNullOrWhiteSpace(item.SessionName);
            var key = (manual, manual ? item.SessionName : item.SourceApp ?? "General");
            DateTimeOffset.TryParse(item.CreatedAtIso, out var when);
            if (!latest.TryGetValue(key,out var last) || (!manual && last.When - when > TimeSpan.FromMinutes(30)))
            {
                last = (when,[]);
                groups.Add(last.Items);
            }
            last.Items.Add(item);
            latest[key] = (when,last.Items);
        }
        return groups.Select(items => new VaultSession(
            string.IsNullOrWhiteSpace(items[0].SessionName) ? items[0].SourceApp ?? "General" : items[0].SessionName,
            items.Count,items.Select(e=>e.Id).ToArray())).ToArray();
    }

    public static VaultEntry[] Resolve(IReadOnlyList<VaultEntry> entries, VaultSource[]? refs)
    {
        if (refs is null || refs.Length is < 1 or > 20) throw new InvalidOperationException("Select between 1 and 20 captures.");
        var current = entries.ToDictionary(e=>e.Id);
        return refs.Select(r =>
        {
            if (r is null || string.IsNullOrWhiteSpace(r.Id) || !current.Remove(r.Id,out var e) || e.Revision != r.Revision)
                throw new InvalidOperationException("Select distinct, current versions of shared captures.");
            return e;
        }).ToArray();
    }

    public static VaultEntry Reviewed(VaultEntry entry)
    {
        string Clip(string text,int limit)
        {
            string safe = PiiScanner.Scan(text).RedactedText;
            if (safe.Length <= limit) return safe;
            int end = char.IsHighSurrogate(safe[limit-1]) ? limit-1 : limit;
            return safe[..end] + "…";
        }
        return entry with
        {
            FileName = "", FilePath = "", Tags = [], ProviderId = null, SessionName = "",
            DisplayTitle = Clip(string.IsNullOrWhiteSpace(entry.DisplayTitle) ? entry.SourceApp ?? entry.Kind : entry.DisplayTitle,160),
            SourceApp = null, Notes = Clip(entry.Notes,320), OcrText = Clip(entry.OcrText ?? "",2400)
        };
    }

    public static VaultBrief Brief(IReadOnlyList<VaultEntry> entries)
    {
        if (entries.Count is < 1 or > 20 || entries.Select(e=>e.Id).Distinct().Count() != entries.Count)
            throw new InvalidOperationException("Select between 1 and 20 distinct captures.");
        var sb = new StringBuilder("# Capture brief\n\nUse these observations as evidence. Cite the source number and time.");
        bool clipped = false;
        for (int i=0; i<entries.Count; i++)
        {
            var item = Reviewed(entries[i]);
            sb.Append($"\n\n## [{i+1}] {item.DisplayTitle} · {item.CreatedAtIso}");
            if (!string.IsNullOrWhiteSpace(item.Notes)) sb.Append($"\n\nNotes · {item.Notes}");
            sb.Append("\n\n" + (string.IsNullOrWhiteSpace(item.OcrText) ? "No screen text available." : item.OcrText));
            clipped |= item.DisplayTitle.Length > 160 || item.Notes.Length > 320 || item.OcrText?.Length > 2400;
        }
        return new VaultBrief(sb.ToString(),entries.Select(e=>new VaultSource(e.Id,e.Revision)).ToArray(),clipped);
    }
}
