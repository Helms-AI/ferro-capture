import Foundation

public struct VaultChapter: Identifiable, Sendable, Equatable {
    public var id: Double { startSec }
    public let startSec: Double
    public let title: String
    public fileprivate(set) var cues: [VaultTranscriptCue]
}

/// Boundaries are determined by pauses or elapsed time. Titles quote the first
/// cue so a chapter remains useful offline and easy to verify against the clip.
public struct VaultRecordingTimeline: Sendable, Equatable {
    public let chapters: [VaultChapter]
    public let durationSec: Double?

    public init(cues: [VaultTranscriptCue], durationSec: Double?) {
        let duration = durationSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.durationSec = duration
        let ordered = cues.filter {
            $0.startSec.isFinite && $0.endSec.isFinite &&
                $0.startSec >= 0 && $0.startSec < (duration ?? .infinity) &&
                $0.endSec >= $0.startSec && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.sorted { $0.startSec < $1.startSec }
        var groups: [VaultChapter] = []
        var previousEnd = 0.0
        for cue in ordered {
            if let chapter = groups.last, cue.startSec - previousEnd < 8, cue.startSec - chapter.startSec < 60 {
                groups[groups.count - 1].cues.append(cue)
            } else {
                groups.append(VaultChapter(startSec: cue.startSec, title: cue.text, cues: [cue]))
            }
            previousEnd = max(cue.endSec, previousEnd)
        }
        self.chapters = groups
    }

    public func seekTarget(second: Double?) -> Double {
        guard let second, second.isFinite else { return 0 }
        return max(0, min(second, durationSec ?? .infinity))
    }

    public func chapterIndex(at second: Double) -> Int? {
        chapters.lastIndex { $0.startSec <= second }
    }
}

public enum VaultCaptionError: LocalizedError, Sendable {
    case noSpeech

    public var errorDescription: String? {
        "No speech was recognized. Check this recording’s audio and on-device speech support."
    }
}

extension LocalVaultStore {
    @discardableResult
    public func saveVaultCaptions(_ cues: [CaptionCue], for entry: VaultEntry, durationSec: Double?) throws -> VaultEntry {
        let transcript = cues.map {
            VaultTranscriptCue(startSec: $0.startSec, endSec: $0.endSec, text: PiiScanner.scan(text: $0.text).redactedText)
        }
        let timeline = VaultRecordingTimeline(cues: transcript, durationSec: durationSec ?? entry.durationSec)
        let ordered = timeline.chapters.flatMap(\.cues)
        guard !ordered.isEmpty else { throw VaultCaptionError.noSpeech }
        return try updateDetails(id: entry.id, expectedRevision: entry.revision,
                                 transcript: ordered, durationSec: timeline.durationSec)
    }
}
