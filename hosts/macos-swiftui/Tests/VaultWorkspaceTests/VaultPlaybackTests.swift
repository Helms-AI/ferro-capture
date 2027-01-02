import AVFoundation
import XCTest
@testable import FerroCapture

@MainActor
final class VaultPlaybackTests: XCTestCase {
    func testUnavailableRecordingUsesFallback() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let absent = await VaultPlaybackSource.load(url: url)
        XCTAssertNil(absent)
        try Data("broken media".utf8).write(to: url)
        let corrupt = await VaultPlaybackSource.load(url: url)
        XCTAssertNil(corrupt)
    }

    func testAudioOnlyRecordingUsesCompactControlsAndReportsActualDuration() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000))
            buffer.frameLength = buffer.frameCapacity
            try XCTUnwrap(buffer.floatChannelData)[0].update(repeating: 0, count: Int(buffer.frameLength))
            try file.write(from: buffer)
        }
        let source = await VaultPlaybackSource.load(url: url)
        let playable = try XCTUnwrap(source)
        XCTAssertTrue(playable.hasAudio)
        XCTAssertFalse(playable.hasVideo)
        XCTAssertEqual(try XCTUnwrap(playable.durationSec), 1, accuracy: 0.01)
    }
}
