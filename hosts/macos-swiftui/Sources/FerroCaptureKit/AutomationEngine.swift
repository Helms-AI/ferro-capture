import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import os

// MARK: - #11 Context-Aware Auto-Pipelines

public struct CaptureContext: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleId: String?
    public let windowTitle: String
    public let displayId: UInt32?
    public let mode: CaptureMode?
    public let detectedPii: Bool

    public init(
        appName: String,
        bundleId: String? = nil,
        windowTitle: String = "",
        displayId: UInt32? = nil,
        mode: CaptureMode? = nil,
        detectedPii: Bool = false
    ) {
        self.appName = appName
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.displayId = displayId
        self.mode = mode
        self.detectedPii = detectedPii
    }
}

public struct PipelineTriggerRule: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var enabled: Bool
    public var priority: Int
    public var appBundleIds: [String]
    public var appNameContains: String?
    public var windowTitlePattern: String?
    /// Plain text, for rules that someone writes in the app. `windowTitlePattern` is a regular expression.
    public var windowTitleContains: String?
    public var displayIds: [UInt32]
    public var modes: [CaptureMode]
    public var requirePiiDetected: Bool
    public var pipelineId: String

    public init(
        id: String,
        name: String,
        enabled: Bool = true,
        priority: Int = 0,
        appBundleIds: [String] = [],
        appNameContains: String? = nil,
        windowTitlePattern: String? = nil,
        windowTitleContains: String? = nil,
        displayIds: [UInt32] = [],
        modes: [CaptureMode] = [],
        requirePiiDetected: Bool = false,
        pipelineId: String
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.priority = priority
        self.appBundleIds = appBundleIds
        self.appNameContains = appNameContains
        self.windowTitlePattern = windowTitlePattern
        self.windowTitleContains = windowTitleContains
        self.displayIds = displayIds
        self.modes = modes
        self.requirePiiDetected = requirePiiDetected
        self.pipelineId = pipelineId
    }

    public var specificity: Int {
        var score = 0
        if !appBundleIds.isEmpty { score += 1 }
        if let sub = appNameContains, !sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 1 }
        if let text = windowTitleContains, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 1 }
        if let pat = windowTitlePattern, !pat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 1 }
        if !displayIds.isEmpty { score += 1 }
        if !modes.isEmpty { score += 1 }
        if requirePiiDetected { score += 1 }
        return score
    }
}

public enum AutoPipelineRouter {
    public static func rulesFileURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent("pipeline-rules.json")
    }

    /// Rules in this file were saved before any rule ran. Nobody has seen them work, so they start turned off.
    private static func oldRulesFileURL(in stateDirectory: URL) -> URL {
        stateDirectory.appendingPathComponent("auto-pipelines.json")
    }

    public static func match(context: CaptureContext, rules: [PipelineTriggerRule]) -> [PipelineTriggerRule] {
        rules
            .filter { matches(context: context, rule: $0) }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                if lhs.specificity != rhs.specificity { return lhs.specificity > rhs.specificity }
                return lhs.id < rhs.id
            }
    }

    public static func bestMatch(context: CaptureContext, rules: [PipelineTriggerRule]) -> PipelineTriggerRule? {
        match(context: context, rules: rules).first
    }

    /// The pipeline that should run for this capture, or nil.
    public static func pipeline(
        for context: CaptureContext, rules: [PipelineTriggerRule], in pipelines: [PipelineDefinition]
    ) -> PipelineDefinition? {
        let usable = pipelines.filter { $0.enabled && !$0.steps.isEmpty }
        return match(context: context, rules: rules).lazy.compactMap { rule in usable.first { $0.id == rule.pipelineId } }.first
    }

    public static func loadRules(from stateDirectory: URL) -> [PipelineTriggerRule] {
        func read(_ url: URL) -> [PipelineTriggerRule]? {
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([PipelineTriggerRule].self, from: $0) }
        }
        if let rules = read(rulesFileURL(in: stateDirectory)) { return rules }
        return (read(oldRulesFileURL(in: stateDirectory)) ?? []).map { old in
            var rule = old
            rule.enabled = false
            return rule
        }
    }

    public static func saveRules(_ rules: [PipelineTriggerRule], to stateDirectory: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: stateDirectory.path) {
            try fm.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(rules)
        try data.write(to: rulesFileURL(in: stateDirectory), options: .atomic)
    }

    private static func matches(context: CaptureContext, rule: PipelineTriggerRule) -> Bool {
        // A rule without a condition would run on every capture.
        guard rule.enabled, rule.specificity > 0 else { return false }

        if rule.requirePiiDetected && !context.detectedPii {
            return false
        }
        if !rule.appBundleIds.isEmpty {
            guard let bundleId = context.bundleId,
                  rule.appBundleIds.contains(where: { $0.caseInsensitiveCompare(bundleId) == .orderedSame }) else {
                return false
            }
        }
        if let needle = rule.appNameContains?.trimmingCharacters(in: .whitespacesAndNewlines), !needle.isEmpty {
            guard context.appName.localizedCaseInsensitiveContains(needle) else {
                return false
            }
        }
        if let text = rule.windowTitleContains?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard context.windowTitle.localizedCaseInsensitiveContains(text) else { return false }
        }
        if let pattern = rule.windowTitlePattern?.trimmingCharacters(in: .whitespacesAndNewlines), !pattern.isEmpty {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return false
            }
            let range = NSRange(context.windowTitle.startIndex..<context.windowTitle.endIndex, in: context.windowTitle)
            guard regex.firstMatch(in: context.windowTitle, range: range) != nil else {
                return false
            }
        }
        if !rule.displayIds.isEmpty {
            guard let did = context.displayId, rule.displayIds.contains(did) else {
                return false
            }
        }
        if !rule.modes.isEmpty {
            guard let mode = context.mode, rule.modes.contains(mode) else {
                return false
            }
        }
        return true
    }
}

// MARK: - #12 Smart Clipboard & OCR Table Formatter

public enum ClipboardFormatPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case rawImage = "raw_image"
    case markdownImage = "markdown_image"
    case markdownTable = "markdown_table"
    case csvTable = "csv_table"
    case plainOcr = "plain_ocr"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rawImage: return "Picture"
        case .markdownImage: return "Markdown link to the file"
        case .markdownTable: return "Table as Markdown"
        case .csvTable: return "Table as CSV"
        case .plainOcr: return "Text in the picture"
        }
    }
}

public struct OcrTextBlock: Codable, Sendable, Equatable {
    public let text: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var centerY: Double { y + height * 0.5 }
}

public struct DetectedOcrTable: Codable, Sendable, Equatable {
    public let headers: [String]
    public let rows: [[String]]

    public var columnCount: Int { headers.count }

    public init(headers: [String], rows: [[String]]) {
        self.headers = headers
        self.rows = rows
    }

    public func toMarkdown() -> String {
        func escapeCell(_ value: String) -> String {
            value
                .replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let headerLine = "| " + headers.map(escapeCell).joined(separator: " | ") + " |"
        let dividerLine = "| " + Array(repeating: "---", count: max(1, headers.count)).joined(separator: " | ") + " |"
        let bodyLines = rows.map { row in
            let padded = (0..<headers.count).map { idx in
                idx < row.count ? escapeCell(row[idx]) : ""
            }
            return "| " + padded.joined(separator: " | ") + " |"
        }
        return ([headerLine, dividerLine] + bodyLines).joined(separator: "\n")
    }

    public func toCSV() -> String {
        func rfc4180Escape(_ value: String) -> String {
            let needsQuoting = value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r")
            guard needsQuoting else { return value }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let headerLine = headers.map(rfc4180Escape).joined(separator: ",")
        let bodyLines = rows.map { row in
            (0..<headers.count).map { idx in
                idx < row.count ? rfc4180Escape(row[idx]) : ""
            }.joined(separator: ",")
        }
        return ([headerLine] + bodyLines).joined(separator: "\n")
    }
}

public enum OcrTableDetector {
    /// Clusters OCR blocks into rows and columns to recover structured Markdown / CSV tables.
    public static func detectTable(blocks: [OcrTextBlock]) -> DetectedOcrTable? {
        let nonEmpty = blocks.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard nonEmpty.count >= 4 else { return nil }

        let sortedByY = nonEmpty.sorted { $0.centerY < $1.centerY }
        let medianHeight = sortedByY[sortedByY.count / 2].height
        let rowTolerance = max(0.012, medianHeight * 0.65)

        var groupedRows: [[OcrTextBlock]] = []
        for block in sortedByY {
            if let lastRow = groupedRows.last,
               let anchor = lastRow.first,
               abs(block.centerY - anchor.centerY) <= rowTolerance {
                groupedRows[groupedRows.count - 1].append(block)
            } else {
                groupedRows.append([block])
            }
        }

        guard groupedRows.count >= 2 else { return nil }
        for idx in groupedRows.indices {
            groupedRows[idx].sort { $0.x < $1.x }
        }

        let colTolerance = max(0.04, medianHeight * 1.6)
        var columnAnchors: [Double] = []
        for row in groupedRows {
            for block in row {
                if let matchIdx = columnAnchors.firstIndex(where: { abs($0 - block.x) <= colTolerance }) {
                    columnAnchors[matchIdx] = (columnAnchors[matchIdx] + block.x) * 0.5
                } else {
                    columnAnchors.append(block.x)
                }
            }
        }
        columnAnchors.sort()
        guard columnAnchors.count >= 2 else { return nil }

        let matrix: [[String]] = groupedRows.map { row in
            var cells = Array(repeating: "", count: columnAnchors.count)
            for block in row {
                let colIdx = columnAnchors.enumerated()
                    .min(by: { abs($0.element - block.x) < abs($1.element - block.x) })?.offset ?? 0
                let cleaned = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if cells[colIdx].isEmpty {
                    cells[colIdx] = cleaned
                } else {
                    cells[colIdx] += " " + cleaned
                }
            }
            return cells
        }

        let populatedRows = matrix.filter { row in row.contains { !$0.isEmpty } }
        guard populatedRows.count >= 2 else { return nil }

        return DetectedOcrTable(
            headers: populatedRows[0],
            rows: Array(populatedRows.dropFirst())
        )
    }
}

public struct SmartClipboardPayload: Sendable, Equatable {
    public let preset: ClipboardFormatPreset
    public let text: String?
    public let imageURL: URL?

    public init(preset: ClipboardFormatPreset, text: String?, imageURL: URL?) {
        self.preset = preset
        self.text = text
        self.imageURL = imageURL
    }
}

public enum SmartClipboardFormatter {
    public static func format(
        preset: ClipboardFormatPreset,
        imageURL: URL?,
        ocrText: String,
        blocks: [OcrTextBlock] = [],
        altText: String = "Capture"
    ) -> SmartClipboardPayload {
        switch preset {
        case .rawImage:
            return SmartClipboardPayload(preset: preset, text: nil, imageURL: imageURL)
        case .markdownImage:
            let path = imageURL?.path ?? ""
            return SmartClipboardPayload(preset: preset, text: "![\(altText)](\(path.contains(" ") ? "<\(path)>" : path))", imageURL: imageURL)
        case .markdownTable:
            if let table = OcrTableDetector.detectTable(blocks: blocks) {
                return SmartClipboardPayload(preset: preset, text: table.toMarkdown(), imageURL: nil)
            }
            return SmartClipboardPayload(preset: preset, text: ocrText, imageURL: nil)
        case .csvTable:
            if let table = OcrTableDetector.detectTable(blocks: blocks) {
                return SmartClipboardPayload(preset: preset, text: table.toCSV(), imageURL: nil)
            }
            return SmartClipboardPayload(preset: preset, text: ocrText, imageURL: nil)
        case .plainOcr:
            return SmartClipboardPayload(preset: preset, text: ocrText, imageURL: nil)
        }
    }
}

// MARK: - #15 Bidirectional Event Bus & Allowlisted Hooks

public enum CaptureEventKind: String, Codable, Sendable, CaseIterable {
    case captureCreated = "capture.created"
    case recordingFinished = "recording.finished"
    case uploadCompleted = "upload.completed"
    case watchIngested = "watch.ingested"
}

public struct CaptureLifecycleEvent: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let eventId: String
    public let correlationId: String
    public let kind: CaptureEventKind
    public let entryId: String?
    public let filePath: String?
    public let providerId: String?
    public let summary: String
    public let metadata: [String: String]
    public let timestampISO: String

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case eventId = "event_id"
        case correlationId = "correlation_id"
        case kind
        case entryId = "entry_id"
        case filePath = "file_path"
        case providerId = "provider_id"
        case summary
        case metadata
        case timestampISO = "timestamp_iso"
    }

    public init(
        schemaVersion: Int = 1,
        eventId: String = UUID().uuidString,
        correlationId: String = UUID().uuidString,
        kind: CaptureEventKind,
        entryId: String? = nil,
        filePath: String? = nil,
        providerId: String? = nil,
        summary: String,
        metadata: [String: String] = [:],
        timestampISO: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.schemaVersion = schemaVersion
        self.eventId = eventId
        self.correlationId = correlationId
        self.kind = kind
        self.entryId = entryId
        self.filePath = filePath
        self.providerId = providerId
        self.summary = summary
        self.metadata = metadata
        self.timestampISO = timestampISO
    }

    /// Returns a copy with all free-form text scrubbed through `PiiScanner`.
    public func redacted() -> CaptureLifecycleEvent {
        var cleanMeta: [String: String] = [:]
        cleanMeta.reserveCapacity(metadata.count)
        for (key, value) in metadata {
            cleanMeta[key] = PiiScanner.scan(text: value).redactedText
        }
        return CaptureLifecycleEvent(
            schemaVersion: schemaVersion,
            eventId: eventId,
            correlationId: correlationId,
            kind: kind,
            entryId: entryId,
            filePath: filePath,
            providerId: providerId,
            summary: PiiScanner.scan(text: summary).redactedText,
            metadata: cleanMeta,
            timestampISO: timestampISO
        )
    }
}

public struct EventHookConfig: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var enabled: Bool
    public var executablePath: String
    public var eventKinds: [CaptureEventKind]
    public var extraArguments: [String]

    public static let deniedShellExecutables: Set<String> = [
        "/bin/sh",
        "/bin/bash",
        "/bin/zsh",
        "/bin/dash",
        "/bin/ksh",
        "/usr/bin/env",
        "/usr/bin/osascript",
        "/usr/bin/python",
        "/usr/bin/python3",
        "/usr/bin/ruby",
        "/usr/bin/perl",
    ]

    public init(
        id: String,
        enabled: Bool = true,
        executablePath: String,
        eventKinds: [CaptureEventKind],
        extraArguments: [String] = []
    ) {
        self.id = id
        self.enabled = enabled
        self.executablePath = executablePath
        self.eventKinds = eventKinds
        self.extraArguments = extraArguments
    }
}

public struct EventHookDispatchResult: Sendable, Equatable {
    public let hookId: String
    public let executed: Bool
    public let exitCode: Int32?
    public let rejectedReason: String?

    public init(hookId: String, executed: Bool, exitCode: Int32? = nil, rejectedReason: String? = nil) {
        self.hookId = hookId
        self.executed = executed
        self.exitCode = exitCode
        self.rejectedReason = rejectedReason
    }
}

public final class CaptureEventBus: @unchecked Sendable {
    public let stateDirectory: URL
    public let eventsFileURL: URL
    private let allowedHookExecutables: Set<String>
    private let lock = OSAllocatedUnfairLock()

    public init(
        stateDirectory: URL,
        allowedHookExecutables: Set<String> = []
    ) {
        self.stateDirectory = stateDirectory
        self.eventsFileURL = stateDirectory.appendingPathComponent("events.jsonl")
        self.allowedHookExecutables = Set(allowedHookExecutables.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    public func validateHook(_ hook: EventHookConfig) -> String? {
        let trimmed = hook.executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            return "Hook executable must be an absolute path."
        }
        guard !trimmed.contains("..") else {
            return "Hook executable must not contain parent traversal segments."
        }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        if EventHookConfig.deniedShellExecutables.contains(standardized) {
            return "Shell and interpreter hooks are disallowed for security."
        }
        guard allowedHookExecutables.contains(standardized) else {
            return "Hook executable is not in the configured allowlist."
        }
        guard FileManager.default.isExecutableFile(atPath: standardized) else {
            return "Hook executable does not exist or is not executable."
        }
        return nil
    }

    @discardableResult
    public func emit(
        _ event: CaptureLifecycleEvent,
        hooks: [EventHookConfig] = []
    ) -> [EventHookDispatchResult] {
        let safeEvent = event.redacted()
        appendJsonLine(safeEvent)

        var results: [EventHookDispatchResult] = []
        for hook in hooks where hook.enabled && hook.eventKinds.contains(safeEvent.kind) {
            if let rejection = validateHook(hook) {
                results.append(EventHookDispatchResult(hookId: hook.id, executed: false, rejectedReason: rejection))
                continue
            }
            let execPath = URL(fileURLWithPath: hook.executablePath).standardizedFileURL.path
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: execPath)
            proc.arguments = hook.extraArguments
            proc.environment = Self.sanitizedHookEnvironment(for: safeEvent)
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                results.append(
                    EventHookDispatchResult(
                        hookId: hook.id,
                        executed: true,
                        exitCode: proc.terminationStatus
                    )
                )
            } catch {
                results.append(
                    EventHookDispatchResult(
                        hookId: hook.id,
                        executed: false,
                        rejectedReason: error.localizedDescription
                    )
                )
            }
        }
        return results
    }

    public func readEvents(limit: Int? = nil) -> [CaptureLifecycleEvent] {
        lock.withLock {
            guard let raw = try? Data(contentsOf: eventsFileURL),
                  let text = String(data: raw, encoding: .utf8) else {
                return []
            }
            let decoder = JSONDecoder()
            let parsed = text
                .split(whereSeparator: \.isNewline)
                .compactMap { line -> CaptureLifecycleEvent? in
                    guard let data = line.data(using: .utf8) else { return nil }
                    return try? decoder.decode(CaptureLifecycleEvent.self, from: data)
                }
            if let limit, limit > 0, parsed.count > limit {
                return Array(parsed.suffix(limit))
            }
            return parsed
        }
    }

    private func appendJsonLine(_ event: CaptureLifecycleEvent) {
        lock.withLock {
            let fm = FileManager.default
            if !fm.fileExists(atPath: stateDirectory.path) {
                try? fm.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard var lineData = try? encoder.encode(event) else { return }
            lineData.append(0x0A) // '\n'

            let fd = open(eventsFileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            lineData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var written = 0
                let total = rawBuf.count
                while written < total {
                    let rc = write(fd, base.advanced(by: written), total - written)
                    if rc <= 0 { break }
                    written += rc
                }
            }
        }
    }

    private static func sanitizedHookEnvironment(for event: CaptureLifecycleEvent) -> [String: String] {
        var env: [String: String] = [
            "PATH": "/usr/bin:/bin",
            "FERRO_CAPTURE_SCHEMA_VERSION": String(event.schemaVersion),
            "FERRO_CAPTURE_EVENT_ID": event.eventId,
            "FERRO_CAPTURE_CORRELATION_ID": event.correlationId,
            "FERRO_CAPTURE_EVENT_KIND": event.kind.rawValue,
        ]
        if let entryId = event.entryId {
            env["FERRO_CAPTURE_ENTRY_ID"] = entryId
        }
        if let filePath = event.filePath {
            env["FERRO_CAPTURE_FILE_PATH"] = filePath
        }
        if let providerId = event.providerId {
            env["FERRO_CAPTURE_PROVIDER_ID"] = providerId
        }
        return env
    }
}

// MARK: - #13 Watch-Folder Auto-Ingest

public struct WatchFolderConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var folderPath: String
    public var autoOcr: Bool
    public var autoRedactPii: Bool
    public var allowedExtensions: [String]

    public static let defaultExtensions: [String] = [
        "png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif",
    ]

    public init(
        enabled: Bool = false,
        folderPath: String,
        autoOcr: Bool = true,
        autoRedactPii: Bool = true,
        allowedExtensions: [String] = defaultExtensions
    ) {
        self.enabled = enabled
        self.folderPath = folderPath
        self.autoOcr = autoOcr
        self.autoRedactPii = autoRedactPii
        self.allowedExtensions = allowedExtensions.map { $0.lowercased() }
    }
}

public struct WatchIngestReport: Sendable, Equatable {
    public let ingestedEntryIds: [String]
    public let skippedDuplicateCount: Int
    public let piiFindingCount: Int
    public let failedFiles: [String]
    public let waitingCount: Int

    public init(
        ingestedEntryIds: [String],
        skippedDuplicateCount: Int,
        piiFindingCount: Int,
        failedFiles: [String],
        waitingCount: Int = 0
    ) {
        self.ingestedEntryIds = ingestedEntryIds
        self.skippedDuplicateCount = skippedDuplicateCount
        self.piiFindingCount = piiFindingCount
        self.failedFiles = failedFiles
        self.waitingCount = waitingCount
    }
}

public final class WatchFolderIngestor: @unchecked Sendable {
    public let config: WatchFolderConfig
    private let vault: LocalVaultStore
    private let eventBus: CaptureEventBus?
    private let hooks: [EventHookConfig]
    private let seenHashesURL: URL
    private let ocrProvider: @Sendable (URL) throws -> String
    private let lock = OSAllocatedUnfairLock()
    private var seenHashes: Set<String> = []

    public init(
        config: WatchFolderConfig,
        vault: LocalVaultStore,
        eventBus: CaptureEventBus? = nil,
        hooks: [EventHookConfig] = [],
        stateDirectory: URL,
        ocrProvider: (@Sendable (URL) throws -> String)? = nil
    ) {
        self.config = config
        self.vault = vault
        self.eventBus = eventBus
        self.hooks = hooks
        self.seenHashesURL = stateDirectory.appendingPathComponent("watch-ingested-hashes.json")
        self.ocrProvider = ocrProvider ?? { url in
            try CaptureEngine.extractText(fromImageURL: url)
        }
        loadSeenHashesLocked()
    }

    @discardableResult
    /// - Parameter settledFor: Files that changed less than this many seconds ago wait, because a program may still write them.
    public func scanOnce(settledFor: TimeInterval = 0) -> WatchIngestReport {
        var waiting = 0
        let folderURL = URL(fileURLWithPath: config.folderPath, isDirectory: true)
        let allowed = Set(config.allowedExtensions.map { $0.lowercased() })
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return WatchIngestReport(ingestedEntryIds: [], skippedDuplicateCount: 0, piiFindingCount: 0, failedFiles: [])
        }

        var ingestedIds: [String] = []
        var skippedDupes = 0
        var totalPiiFindings = 0
        var failed: [String] = []
        // The vault knows its own pictures, so a lost list of hashes adds nothing twice.
        let linked = Dictionary(
            vault.allEntries().filter(\.isLinked).map { ($0.filePath, $0.byteCount) }, uniquingKeysWith: { first, _ in first })

        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = url.pathExtension.lowercased()
            guard allowed.contains(ext) else { continue }
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  vals.isRegularFile == true else { continue }
            if settledFor > 0, let changed = vals.contentModificationDate, (0..<settledFor).contains(Date().timeIntervalSince(changed)) {
                waiting += 1
                continue
            }

            guard let data = try? Data(contentsOf: url) else {
                failed.append(url.lastPathComponent)
                continue
            }
            let sha = CaptureEngine.sha256Hex(of: data)
            let alreadySeen = lock.withLock { seenHashes.contains(sha) } || linked[url.path].map { Int($0) == data.count } == true
            if alreadySeen {
                skippedDupes += 1
                continue
            }

            var ocrText = ""
            var tags: [String] = ["watch-folder"]
            if config.autoOcr, let extracted = try? ocrProvider(url) {
                if config.autoRedactPii {
                    let scan = PiiScanner.scan(text: extracted)
                    ocrText = scan.redactedText
                    if !scan.findings.isEmpty {
                        totalPiiFindings += scan.findings.count
                        tags.append("pii-detected")
                    }
                } else {
                    ocrText = extracted
                }
            }

            let dims = CaptureEngine.imageDimensions(at: url) ?? (width: 0, height: 0)
            do {
                let entry = try vault.recordEntry(
                    fileName: url.lastPathComponent,
                    filePath: url.path,
                    mediaType: ext == "gif" ? .gif : .image,
                    width: dims.width,
                    height: dims.height,
                    byteCount: data.count,
                    appName: "Watch Folder",
                    ocrText: ocrText,
                    providerId: .local,
                    tags: tags,
                    windowTitle: folderURL.lastPathComponent,
                    isLinked: true
                )
                lock.withLock {
                    seenHashes.insert(sha)
                    persistSeenHashesLocked()
                }
                ingestedIds.append(entry.id)
                eventBus?.emit(
                    CaptureLifecycleEvent(
                        kind: .watchIngested,
                        entryId: entry.id,
                        filePath: url.path,
                        providerId: entry.providerId.rawValue,
                        summary: "Ingested \(url.lastPathComponent) from watch folder",
                        metadata: ["sha256": sha]
                    ),
                    hooks: hooks
                )
            } catch {
                failed.append(url.lastPathComponent)
            }
        }

        return WatchIngestReport(
            ingestedEntryIds: ingestedIds,
            skippedDuplicateCount: skippedDupes,
            piiFindingCount: totalPiiFindings,
            failedFiles: failed,
            waitingCount: waiting
        )
    }

    private func loadSeenHashesLocked() {
        guard let data = try? Data(contentsOf: seenHashesURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return
        }
        seenHashes = Set(decoded)
    }

    private func persistSeenHashesLocked() {
        let dir = seenHashesURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if let data = try? JSONEncoder().encode(Array(seenHashes).sorted()) {
            try? data.write(to: seenHashesURL, options: .atomic)
        }
    }
}

// MARK: - #14 Vault Retention Policy & Planner

public struct RetentionPolicy: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var maxAgeDays: Int?
    public var maxTotalBytes: Int64?
    public var uploadedOnly: Bool
    public var protectPinnedAndTagged: Bool
    public var useTrash: Bool

    public init(
        enabled: Bool = false,
        maxAgeDays: Int? = 30,
        maxTotalBytes: Int64? = nil,
        uploadedOnly: Bool = true,
        protectPinnedAndTagged: Bool = true,
        useTrash: Bool = true
    ) {
        self.enabled = enabled
        self.maxAgeDays = maxAgeDays
        self.maxTotalBytes = maxTotalBytes
        self.uploadedOnly = uploadedOnly
        self.protectPinnedAndTagged = protectPinnedAndTagged
        self.useTrash = useTrash
    }
}

public struct RetentionCandidate: Codable, Sendable, Equatable {
    public let entryId: String
    public let fileName: String
    public let byteCount: Int
    public let reason: String
    public let revision: Int?

    public init(entryId: String, fileName: String, byteCount: Int, reason: String, revision: Int? = nil) {
        self.entryId = entryId
        self.fileName = fileName
        self.byteCount = byteCount
        self.reason = reason
        self.revision = revision
    }
}

public struct RetentionPlan: Codable, Sendable, Equatable {
    public let candidates: [RetentionCandidate]
    public let protectedCount: Int
    public let reclaimableBytes: Int64
    public let useTrash: Bool

    public init(
        candidates: [RetentionCandidate],
        protectedCount: Int,
        reclaimableBytes: Int64,
        useTrash: Bool = true
    ) {
        self.candidates = candidates
        self.protectedCount = protectedCount
        self.reclaimableBytes = reclaimableBytes
        self.useTrash = useTrash
    }
}

public struct RetentionExecutionResult: Sendable, Equatable {
    public let dryRun: Bool
    public let deletedEntryIds: [String]
    public let reclaimedBytes: Int64

    public init(dryRun: Bool, deletedEntryIds: [String], reclaimedBytes: Int64) {
        self.dryRun = dryRun
        self.deletedEntryIds = deletedEntryIds
        self.reclaimedBytes = reclaimedBytes
    }
}

public enum RetentionPlanner {
    public static func plan(
        entries: [VaultEntry],
        uploadedEntryIds: Set<String> = [],
        now: Date = Date(),
        policy: RetentionPolicy
    ) -> RetentionPlan {
        guard policy.enabled else {
            return RetentionPlan(candidates: [], protectedCount: 0, reclaimableBytes: 0, useTrash: policy.useTrash)
        }

        var protectedCount = 0
        var eligible: [(entry: VaultEntry, date: Date)] = []

        for entry in entries {
            let isProtected = entry.isLinked || entry.isKept || (policy.protectPinnedAndTagged && !entry.tags.isEmpty)
            if isProtected {
                protectedCount += 1
                continue
            }
            if policy.uploadedOnly {
                let isUploaded = uploadedEntryIds.contains(entry.id) || entry.hasVerifiedUpload
                if !isUploaded { continue }
            }
            eligible.append((entry, parseIsoDate(entry.createdAtISO)))
        }

        var selectedIds = Set<String>()
        var candidates: [RetentionCandidate] = []

        if let maxAgeDays = policy.maxAgeDays, maxAgeDays >= 0 {
            let cutoff = now.addingTimeInterval(-Double(maxAgeDays) * 86_400)
            for item in eligible where item.date < cutoff {
                selectedIds.insert(item.entry.id)
                candidates.append(
                    RetentionCandidate(
                        entryId: item.entry.id,
                        fileName: item.entry.fileName,
                        byteCount: item.entry.byteCount,
                        reason: "Older than \(maxAgeDays) days",
                        revision: item.entry.revision
                    )
                )
            }
        }

        if let maxBytes = policy.maxTotalBytes, maxBytes >= 0 {
            var remainingBytes = entries.reduce(Int64(0)) { acc, entry in
                entry.isLinked || selectedIds.contains(entry.id) ? acc : acc + Int64(max(0, entry.byteCount))
            }
            if remainingBytes > maxBytes {
                let oldestFirst = eligible
                    .filter { !selectedIds.contains($0.entry.id) }
                    .sorted { $0.date < $1.date }
                for item in oldestFirst {
                    guard remainingBytes > maxBytes else { break }
                    selectedIds.insert(item.entry.id)
                    remainingBytes -= Int64(max(0, item.entry.byteCount))
                    candidates.append(
                        RetentionCandidate(
                            entryId: item.entry.id,
                            fileName: item.entry.fileName,
                            byteCount: item.entry.byteCount,
                            reason: "Exceeds vault size cap",
                            revision: item.entry.revision
                        )
                    )
                }
            }
        }

        let reclaimable = candidates.reduce(Int64(0)) { $0 + Int64(max(0, $1.byteCount)) }
        return RetentionPlan(
            candidates: candidates,
            protectedCount: protectedCount,
            reclaimableBytes: reclaimable,
            useTrash: policy.useTrash
        )
    }

    public static func execute(
        plan: RetentionPlan,
        dryRun: Bool = true,
        fileManager: FileManager = .default,
        vault: LocalVaultStore
    ) throws -> RetentionExecutionResult {
        _ = fileManager
        if dryRun {
            return RetentionExecutionResult(
                dryRun: true,
                deletedEntryIds: plan.candidates.map(\.entryId),
                reclaimedBytes: plan.reclaimableBytes
            )
        }
        var deleted: [String] = []
        var reclaimed: Int64 = 0
        // Reject a stale review before modifying even the first candidate. Each
        // deletion also checks the revision in its own writer transaction.
        for candidate in plan.candidates {
            guard let entry = vault.entry(withId: candidate.entryId),
                  entry.revision == candidate.revision, !entry.isKept, !entry.isLinked else {
                throw VaultCatalogError.staleRevision
            }
        }
        for candidate in plan.candidates {
            if try vault.removeEntry(withId: candidate.entryId, deleteFile: true, permanent: !plan.useTrash,
                                     expectedRevision: candidate.revision) {
                deleted.append(candidate.entryId)
                reclaimed += Int64(max(0, candidate.byteCount))
            }
        }
        return RetentionExecutionResult(dryRun: false, deletedEntryIds: deleted, reclaimedBytes: reclaimed)
    }

    private static func parseIsoDate(_ raw: String) -> Date {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw) ?? .distantFuture
    }
}
