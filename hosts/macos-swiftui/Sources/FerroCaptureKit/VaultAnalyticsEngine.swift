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
