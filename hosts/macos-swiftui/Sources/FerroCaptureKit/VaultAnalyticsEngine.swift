import CoreGraphics
import Foundation

public struct VaultDiffResult: Codable, Sendable, Equatable {
    public let leftId: String
    public let rightId: String
    public let addedLines: [String]
    public let removedLines: [String]
    public let sizeDeltaBytes: Int
    public let dimensionsChanged: Bool
}

public struct CaptureSessionGroup: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let appName: String
    public let entryIds: [String]
    public let totalBytes: Int
    public let sessionName: String?
}

public enum VaultAnalyticsEngine {
    /// Computes structured line-level OCR + metadata diff between two captures.
    public static func diff(left: VaultEntry, right: VaultEntry) -> VaultDiffResult {
        let lLines = Set(left.ocrText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let rLines = Set(right.ocrText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        return VaultDiffResult(
            leftId: left.id,
            rightId: right.id,
            addedLines: Array(rLines.subtracting(lLines)).sorted(),
            removedLines: Array(lLines.subtracting(rLines)).sorted(),
            sizeDeltaBytes: right.byteCount - left.byteCount,
            dimensionsChanged: (left.width != right.width) || (left.height != right.height)
        )
    }

    /// Explicit names span apps. Otherwise, each app starts a new session
    /// after inactivity. Sessions are recent first, with items in capture order.
    public static func groupSessions(entries: [VaultEntry], gapSeconds: TimeInterval = 900) -> [CaptureSessionGroup] {
        struct Burst {
            let id: String
            let last: Date
        }
        struct TimedEntry {
            let entry: VaultEntry
            let date: Date?
        }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let ordered = entries.reversed().map { entry in
            let date = (try? Date(entry.createdAtISO, strategy: .iso8601))
                ?? (try? Date(entry.createdAtISO, strategy: fractional))
            return TimedEntry(entry: entry, date: date)
        }.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        var groups: [String: [VaultEntry]] = [:]
        var lastIndex: [String: Int] = [:]
        var active: [String: Burst] = [:]
        for (index, item) in ordered.enumerated() {
            let entry = item.entry
            let key: String
            if let name = entry.sessionName, !name.isEmpty {
                key = "named:" + name
            } else {
                if let date = item.date, let burst = active[entry.appName],
                   date.timeIntervalSince(burst.last) <= gapSeconds {
                    key = burst.id
                } else {
                    key = "burst:" + entry.id
                }
                if let date = item.date { active[entry.appName] = Burst(id: key, last: date) }
            }
            groups[key, default: []].append(entry)
            lastIndex[key] = index
        }
        return lastIndex.sorted { $0.value > $1.value }.compactMap { key, _ in
            guard let list = groups[key], let first = list.first else { return nil }
            let app = list.allSatisfy { $0.appName == first.appName } ? first.appName : "Multiple apps"
            return CaptureSessionGroup(id: key, appName: app, entryIds: list.map(\.id),
                                       totalBytes: list.reduce(0) { $0 + $1.byteCount }, sessionName: first.sessionName)
        }
    }
}

// MARK: - Pipeline Step Catalog & Pure CRUD Builder

public enum PipelineStepCatalog {
    public enum Kind: Sendable { case capture, readText, redact, frame, save, upload, copyText, copyLink }
    /// What a step does, or nil when FerroCapture does not know it.
    public static func kind(of step: String) -> Kind? {
        let name = step.lowercased()
        if name.contains("capture") { return .capture }
        if name.contains("ocr") { return .readText }
        if name.contains("redact") { return .redact }
        if name.contains("frame") || name.contains("beautify") { return .frame }
        if name.contains("save") || name.contains("vault") { return .save }
        if name.contains("copy text") { return .copyText }
        if name.contains("upload") { return .upload }
        if name.contains("copy share") || name.contains("copy link") { return .copyLink }
        return nil
    }

    /// The words on screen. The stored name stays the same, because commands and older files use it.
    public static func plainName(_ step: String) -> String {
        switch kind(of: step) {
        case .capture:
            let name = step.lowercased()
            return name.contains("window") ? "Capture a window" : name.contains("display") ? "Capture the screen" : "Capture an area"
        case .readText: return "Read the text"
        case .redact: return "Cover secrets"
        case .frame: return "Add a frame"
        case .save: return "Save in the vault"
        case .copyText: return "Copy the text"
        case .copyLink: return "Copy the link"
        case .upload, nil: return step == "Upload to Provider" ? "Upload" : step
        }
    }

    public static let availableSteps: [String] = [
        "Capture Region",
        "Capture Window",
        "Capture Display",
        "Offline Vision OCR",
        "Auto-Redact Secrets",
        "Dark Frame 40px",
        "Save Local Vault",
        "Upload to Provider",
        "Copy Text",
        "Copy Share Link",
    ]

    public static func uploadStepLabel(for providerDisplayName: String) -> String {
        "Upload to \(providerDisplayName)"
    }

    public static func resolveDestinationProvider(
        for pipeline: PipelineDefinition,
        defaultProvider: StorageProviderId
    ) -> StorageProviderId {
        if let raw = pipeline.destinationProviderId, let explicit = StorageProviderId(rawValue: raw) {
            return explicit
        }
        let lower = pipeline.steps.map { $0.lowercased() }.joined(separator: " ")
        if lower.contains("onedrive") { return .oneDrive }
        if lower.contains("google photos") || lower.contains("photos") { return .googlePhotos }
        if lower.contains("google drive") || lower.contains("gdrive") || lower.contains("drive") { return .googleDrive }
        if lower.contains("dropbox") { return .dropbox }
        if lower.contains("box") { return .box }
        if lower.contains("nextcloud") { return .nextcloud }
        if lower.contains("s3") { return .s3 }
        if lower.contains("icloud") { return .icloud }
        return defaultProvider
    }
}

public enum PipelineStore {
    public static func fileURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent("pipelines.json")
    }

    public static func load(from stateDirectory: URL) -> [PipelineDefinition] {
        let url = fileURL(in: stateDirectory)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([PipelineDefinition].self, from: data) else {
            return PipelineDefinition.defaultPipelines
        }
        return decoded
    }

    public static func save(_ pipelines: [PipelineDefinition], to stateDirectory: URL) throws {
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pipelines)
        try data.write(to: fileURL(in: stateDirectory), options: .atomic)
    }

    public static func rename(_ pipelines: [PipelineDefinition], id: String, name: String) -> [PipelineDefinition] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return pipelines }
        return update(pipelines, id: id) { old in
            PipelineDefinition(
                id: old.id,
                name: trimmed,
                enabled: old.enabled,
                steps: old.steps,
                shortcut: old.shortcut,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    public static func toggleEnabled(_ pipelines: [PipelineDefinition], id: String) -> [PipelineDefinition] {
        update(pipelines, id: id) { old in
            PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: !old.enabled,
                steps: old.steps,
                shortcut: old.shortcut,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    public static func setDestination(
        _ pipelines: [PipelineDefinition],
        id: String,
        providerId: StorageProviderId,
        providerDisplayName: String
    ) -> [PipelineDefinition] {
        let newLabel = PipelineStepCatalog.uploadStepLabel(for: providerDisplayName)
        return update(pipelines, id: id) { old in
            let updatedSteps = old.steps.map { step in
                step.lowercased().contains("upload") ? newLabel : step
            }
            return PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: old.enabled,
                steps: updatedSteps,
                shortcut: old.shortcut,
                destinationProviderId: providerId.rawValue
            )
        }
    }

    public static func delete(_ pipelines: [PipelineDefinition], id: String) -> [PipelineDefinition] {
        pipelines.filter { $0.id != id }
    }

    public static func updateShortcut(
        _ pipelines: [PipelineDefinition],
        id: String,
        shortcut: String
    ) -> [PipelineDefinition] {
        let trimmed = shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        return update(pipelines, id: id) { old in
            PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: old.enabled,
                steps: old.steps,
                shortcut: trimmed,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    public static func nextAvailableShortcut(
        pipelines: [PipelineDefinition],
        registry: HotkeyRegistry
    ) -> String {
        var used = Set<String>()
        for binding in registry.bindings {
            if let key = HotkeyRegistry.canonicalShortcut(binding.displayString) {
                used.insert(key)
            }
        }
        for pipe in pipelines {
            if let key = HotkeyRegistry.canonicalShortcut(pipe.shortcut) {
                used.insert(key)
            }
        }
        let candidates = [
            "⇧⌘2", "⇧⌘3", "⇧⌘6", "⇧⌘7", "⇧⌘8", "⇧⌘9",
            "⌥⌘1", "⌥⌘2", "⌥⌘3", "⌥⌘4", "⌥⌘5", "⌥⌘6", "⌥⌘7", "⌥⌘8", "⌥⌘9",
        ]
        for candidate in candidates {
            if let key = HotkeyRegistry.canonicalShortcut(candidate), !used.contains(key) {
                return candidate
            }
        }
        return ""
    }

    public static func addStep(
        _ pipelines: [PipelineDefinition],
        pipelineId: String,
        step: String
    ) -> [PipelineDefinition] {
        let trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return pipelines }
        return update(pipelines, id: pipelineId) { old in
            var steps = old.steps
            steps.append(trimmed)
            return PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: old.enabled,
                steps: steps,
                shortcut: old.shortcut,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    public static func removeStep(
        _ pipelines: [PipelineDefinition],
        pipelineId: String,
        index: Int
    ) -> [PipelineDefinition] {
        update(pipelines, id: pipelineId) { old in
            guard old.steps.indices.contains(index) else { return old }
            var steps = old.steps
            steps.remove(at: index)
            return PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: old.enabled,
                steps: steps,
                shortcut: old.shortcut,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    public static func moveStep(
        _ pipelines: [PipelineDefinition],
        pipelineId: String,
        from: Int,
        to: Int
    ) -> [PipelineDefinition] {
        update(pipelines, id: pipelineId) { old in
            guard old.steps.indices.contains(from),
                  old.steps.indices.contains(to),
                  from != to else {
                return old
            }
            var steps = old.steps
            let item = steps.remove(at: from)
            steps.insert(item, at: to)
            return PipelineDefinition(
                id: old.id,
                name: old.name,
                enabled: old.enabled,
                steps: steps,
                shortcut: old.shortcut,
                destinationProviderId: old.destinationProviderId
            )
        }
    }

    private static func update(
        _ pipelines: [PipelineDefinition],
        id: String,
        transform: (PipelineDefinition) -> PipelineDefinition
    ) -> [PipelineDefinition] {
        pipelines.map { $0.id == id ? transform($0) : $0 }
    }
}

// MARK: - Honest Audit Log Reader

public enum AuditLogReader {
    public static func load(from stateDirectory: URL, limit: Int = 50) -> [AuditLogEntry] {
        let url = stateDirectory.appendingPathComponent("audit.jsonl")
        guard let data = try? Data(contentsOf: url), !data.isEmpty, limit > 0 else {
            return []
        }
        let decoder = JSONDecoder()
        let lines = data.split(separator: 0x0A)
        var parsed: [AuditLogEntry] = []
        parsed.reserveCapacity(min(limit, lines.count))
        for rawLine in lines.reversed() {
            if parsed.count >= limit { break }
            let trimmed = rawLine.trimmingPrefix { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }
            guard !trimmed.isEmpty else { continue }
            if let entry = try? decoder.decode(AuditLogEntry.self, from: Data(trimmed)) {
                parsed.append(entry)
            }
        }
        return parsed
    }
}

// MARK: - Visual Pixel-Diff & Heatmap Engine

public enum VisualDiffMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case sideBySide = "side_by_side"
    case curtainSplit = "curtain_split"
    case heatmapOverlay = "heatmap_overlay"

    public var id: String { rawValue }
}

public struct VisualDiffRegion: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let changedPixels: Int

    public init(x: Double, y: Double, width: Double, height: Double, changedPixels: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.changedPixels = changedPixels
    }
}

public struct VisualDiffResult: Sendable {
    public let diffPercent: Double
    public let changedPixelCount: Int
    public let totalPixelCount: Int
    public let changedRegions: [VisualDiffRegion]
    public let heatmap: CGImage?

    public init(
        diffPercent: Double,
        changedPixelCount: Int,
        totalPixelCount: Int,
        changedRegions: [VisualDiffRegion],
        heatmap: CGImage?
    ) {
        self.diffPercent = diffPercent
        self.changedPixelCount = changedPixelCount
        self.totalPixelCount = totalPixelCount
        self.changedRegions = changedRegions
        self.heatmap = heatmap
    }
}

public enum VisualDiffEngine {
    public static func compare(
        left: CGImage,
        right: CGImage,
        pixelThreshold: Int = 12
    ) -> VisualDiffResult {
        let w = max(left.width, right.width)
        let h = max(left.height, right.height)
        guard w > 0, h > 0,
              let lBuf = rgbaBuffer(for: left, width: w, height: h),
              let rBuf = rgbaBuffer(for: right, width: w, height: h) else {
            return VisualDiffResult(diffPercent: 0, changedPixelCount: 0, totalPixelCount: 0, changedRegions: [], heatmap: nil)
        }

        let thresh = max(0, pixelThreshold)
        var heat = [UInt8](repeating: 0, count: w * h * 4)
        var changed = 0
        let gridCols = 8
        let gridRows = 8
        var cellCounts = [Int](repeating: 0, count: gridCols * gridRows)

        for y in 0..<h {
            let gy = min(gridRows - 1, (y * gridRows) / max(1, h))
            for x in 0..<w {
                let o = (y * w + x) * 4
                let dr = abs(Int(lBuf[o]) - Int(rBuf[o]))
                let dg = abs(Int(lBuf[o + 1]) - Int(rBuf[o + 1]))
                let db = abs(Int(lBuf[o + 2]) - Int(rBuf[o + 2]))
                let da = abs(Int(lBuf[o + 3]) - Int(rBuf[o + 3]))
                let maxDelta = max(dr, dg, db, da)
                if maxDelta > thresh {
                    changed += 1
                    let gx = min(gridCols - 1, (x * gridCols) / max(1, w))
                    cellCounts[gy * gridCols + gx] += 1
                    let intensity = min(255, 110 + maxDelta / 2)
                    heat[o] = UInt8(intensity)
                    heat[o + 1] = UInt8(max(0, 70 - maxDelta / 4))
                    heat[o + 2] = 32
                    heat[o + 3] = 220
                } else {
                    heat[o] = UInt8(Int(rBuf[o]) / 3)
                    heat[o + 1] = UInt8(Int(rBuf[o + 1]) / 3)
                    heat[o + 2] = UInt8(Int(rBuf[o + 2]) / 3)
                    heat[o + 3] = 255
                }
            }
        }

        let total = w * h
        let pct = total > 0 ? (Double(changed) / Double(total)) * 100.0 : 0.0
        var regions: [VisualDiffRegion] = []
        for gy in 0..<gridRows {
            for gx in 0..<gridCols {
                let cnt = cellCounts[gy * gridCols + gx]
                guard cnt > 0 else { continue }
                regions.append(VisualDiffRegion(
                    x: Double(gx) / Double(gridCols),
                    y: Double(gy) / Double(gridRows),
                    width: 1.0 / Double(gridCols),
                    height: 1.0 / Double(gridRows),
                    changedPixels: cnt
                ))
            }
        }

        let heatmapCG = cgImage(from: &heat, width: w, height: h)
        return VisualDiffResult(
            diffPercent: pct,
            changedPixelCount: changed,
            totalPixelCount: total,
            changedRegions: regions,
            heatmap: heatmapCG
        )
    }

    public static func renderComparisonCard(
        left: CGImage,
        right: CGImage,
        mode: VisualDiffMode,
        splitFraction: Double = 0.5
    ) -> CGImage? {
        let w = max(left.width, right.width)
        let h = max(left.height, right.height)
        guard w > 0, h > 0,
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        switch mode {
        case .sideBySide:
            let gap = 8
            let outW = w * 2 + gap
            guard let ctx = CGContext(data: nil, width: outW, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            ctx.setFillColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: outW, height: h))
            ctx.draw(left, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(right, in: CGRect(x: w + gap, y: 0, width: w, height: h))
            return ctx.makeImage()

        case .curtainSplit:
            let clamped = min(1.0, max(0.0, splitFraction))
            let splitX = CGFloat(Double(w) * clamped)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            ctx.draw(right, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: splitX, height: CGFloat(h)))
            ctx.draw(left, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
            ctx.setFillColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1.0)
            ctx.fill(CGRect(x: splitX - 1, y: 0, width: 2, height: CGFloat(h)))
            return ctx.makeImage()

        case .heatmapOverlay:
            let diff = compare(left: left, right: right)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            ctx.draw(right, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let heatmap = diff.heatmap {
                ctx.setAlpha(0.75)
                ctx.draw(heatmap, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return ctx.makeImage()
        }
    }

    private static func rgbaBuffer(for image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buf
    }

    private static func cgImage(from buf: inout [UInt8], width: Int, height: Int) -> CGImage? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        return ctx.makeImage()
    }
}
