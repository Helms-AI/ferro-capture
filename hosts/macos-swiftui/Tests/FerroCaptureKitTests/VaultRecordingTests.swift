import CoreGraphics
import XCTest
@testable import FerroCaptureKit

final class VaultRecordingTests: XCTestCase {
    func testReplayNeverRemovesAnExistingDestination() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let requested = root.appendingPathComponent("replay.mp4")
        let original = Data("original capture".utf8)
        try original.write(to: requested)
        let ring = RollingReplayBuffer(window: .sec30, maxBytes: 1024 * 1024, maxFrames: 5)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 160, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        for index in 0...2 {
            XCTAssertTrue(ring.push(image: image, timestampSec: Double(index), isAnomaly: false, note: ""))
        }
        let result = try await ring.saveRetroactiveReplay(lastSeconds: 3, to: requested, fps: 10,
                                                          width: 160, height: 120, codec: .h264)
        XCTAssertEqual(try Data(contentsOf: requested), original)
        XCTAssertEqual(result.fileURL.lastPathComponent, "replay-2.mp4")
        XCTAssertGreaterThan(result.byteCount, 0)
        async let first = ring.saveRetroactiveReplay(lastSeconds: 3, to: requested, fps: 10,
                                                    width: 160, height: 120, codec: .h264)
        async let second = ring.saveRetroactiveReplay(lastSeconds: 3, to: requested, fps: 10,
                                                     width: 160, height: 120, codec: .h264)
        let additional = try await [first, second]
        XCTAssertEqual(Set(additional.map(\.fileURL.lastPathComponent)), ["replay-3.mp4", "replay-4.mp4"])
        XCTAssertEqual(try Data(contentsOf: requested), original)
    }

    func testSeekToSpokenMatchUsesOriginalTimeAndStaysInsideClip() {
        let moment = VaultTranscriptCue(startSec: 18.437, endSec: 21.4, text: "tap Retry")
        let clip = VaultRecordingTimeline(cues: [moment], durationSec: 22)
        XCTAssertEqual(clip.seekTarget(second: moment.startSec), 18.437)
        XCTAssertEqual(clip.seekTarget(second: .infinity), 0)
        XCTAssertEqual(clip.seekTarget(second: -5), 0)
        XCTAssertEqual(clip.seekTarget(second: nil), 0)
        XCTAssertEqual(clip.seekTarget(second: 40), 22)
        XCTAssertEqual(clip.chapters.first?.startSec, 18.437)
    }

    func testChaptersOrderCuesAndSplitOnLongPausesOrOneMinute() {
        let timeline = VaultRecordingTimeline(cues: [
            .init(startSec: 80, endSec: 81, text: "Done"),
            .init(startSec: 1, endSec: 3, text: "Open Settings"),
            .init(startSec: 3, endSec: 5, text: "Choose a folder"),
            .init(startSec: 20, endSec: 79, text: "Record a clip"),
            .init(startSec: 82, endSec: 93, text: " "),
            .init(startSec: 112, endSec: 115, text: "Outside clip")
        ], durationSec: 100)
        XCTAssertEqual(timeline.chapters.map(\.startSec), [1, 20, 80])
        XCTAssertEqual(timeline.chapters.first?.cues.map(\.text), ["Open Settings", "Choose a folder"])
        XCTAssertEqual(timeline.chapters[1].title, "Record a clip")
        XCTAssertEqual(timeline.chapterIndex(at: 4), 0)
        XCTAssertEqual(timeline.chapterIndex(at: 21), 1)
        XCTAssertEqual(timeline.chapterIndex(at: 82), 2)
        XCTAssertTrue(VaultRecordingTimeline(cues: [], durationSec: nil).chapters.isEmpty)
    }

    func testIndexedSpeechIsRedactedAndNeverBoundToAChangedRecording() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LocalVaultStore(rootDirectory: root)
        let entry = try store.recordEntry(fileName: "test.mov", mediaType: .video, width: 1, height: 1,
                                          byteCount: 1, appName: "Safari", ocrText: "")
        let cue = CaptionCue(index: 1, startSec: 18, endSec: 20, text: "Retry person@example.org")
        let updated = try store.saveVaultCaptions([cue], for: entry, durationSec: 42)
        XCTAssertFalse(try XCTUnwrap(updated.transcript.first).text.contains("person@example.org"))
        XCTAssertEqual(updated.durationSec, 42)
        XCTAssertEqual(store.search(query: "Retry", mediaType: nil, providerId: nil), [updated])
        XCTAssertThrowsError(try store.saveVaultCaptions([cue], for: entry, durationSec: 42))
        XCTAssertThrowsError(try store.saveVaultCaptions([], for: updated, durationSec: 42))
        XCTAssertEqual(store.entry(withId: entry.id), updated)
    }
}
