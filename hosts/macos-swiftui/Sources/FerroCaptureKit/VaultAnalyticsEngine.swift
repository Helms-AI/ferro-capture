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

    /// Groups vault entries into Smart Capture Sessions by application name.
    public static func groupSessions(entries: [VaultEntry]) -> [CaptureSessionGroup] {
        var grouped: [String: [VaultEntry]] = [:]
        for e in entries {
            grouped[e.appName, default: []].append(e)
        }
        return grouped.map { app, list in
            CaptureSessionGroup(
                id: app.lowercased().replacingOccurrences(of: " ", with: "-"),
                appName: app,
                entryIds: list.map(\.id),
                totalBytes: list.reduce(0) { $0 + $1.byteCount }
            )
        }
        .sorted { $0.entryIds.count > $1.entryIds.count }
    }
}

// MARK: - Pipeline Step Catalog & Pure CRUD Builder

public enum PipelineStepCatalog {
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
