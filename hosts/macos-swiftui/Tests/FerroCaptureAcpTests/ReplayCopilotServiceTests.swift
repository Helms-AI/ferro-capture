import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureAcp
@testable import FerroCaptureKit

final class ReplayCopilotServiceTests: XCTestCase {

    func testDetectsErrorAndStacktraceLines() {
        let ocr = """
        Build started at 12:01
        fatal error: unexpectedly found nil while unwrapping an Optional value
        HTTP 502 Bad Gateway from upstream
        at AuthController.swift:88
        All buttons aligned properly
        Traceback (most recent call last):
        """
        let errors = ReplayCopilotService.detectErrorLines(in: ocr)
        XCTAssertGreaterThanOrEqual(errors.count, 4)
        XCTAssertFalse(errors.contains("All buttons aligned properly"))
        XCTAssertFalse(errors.contains("Build started at 12:01"))
    }

    func testSelectsUpToSixEvenAndHighDeltaIndices() {
        let scores: [Double] = [0.0, 0.02, 0.95, 0.01, 0.03, 0.88, 0.02, 0.01, 0.75, 0.04, 0.01, 0.02]
        let selected = ReplayCopilotService.selectHighDeltaIndices(scores: scores, maxCount: 6)
        XCTAssertLessThanOrEqual(selected.count, 6)
        XCTAssertEqual(selected, selected.sorted())
        XCTAssertTrue(selected.contains(2), "Highest visual delta frame must be included")
        XCTAssertTrue(selected.contains(5), "Second highest visual delta frame must be included")
    }

    func testAnalyzeReplayRunsOfflineRespectsMaxKeyframesAndScrubsPii() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-replay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let videoURL = tmpDir.appendingPathComponent("replay.mp4")
        try await TestVideoFixture.writeSyntheticMP4(to: videoURL, frameCount: 16, fps: 4, changeAtFrame: 8)

        let sentinel = tmpDir.appendingPathComponent("cli-ran")
        let fakeBin = tmpDir.appendingPathComponent("fake-claude")
        let script = "#!/bin/sh\necho ran > \"\(sentinel.path)\"\necho '{\"type\":\"result\",\"result\":\"BAD\"}'\n"
        try script.write(to: fakeBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)

        let cliProvider = AcpProbedProvider(
            descriptor: AcpProviderDescriptor(id: "fake-claude", displayName: "Claude", transport: .streamingCli, binary: "claude"),
            isAvailable: true,
            resolvedPath: fakeBin.path
        )

        let result = await ReplayCopilotService.analyzeReplay(
            videoURL: videoURL,
            lastSeconds: 30,
            prompt: "What failed with token=sk-live-1234567890abcdef?",
            provider: cliProvider,
            offlineOnly: true
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path), "offlineOnly must block external CLI")
        XCTAssertTrue(result.usedOfflineFallback)
        XCTAssertGreaterThan(result.keyframesAnalyzed, 0)
        XCTAssertLessThanOrEqual(result.keyframesAnalyzed, 6)
        XCTAssertFalse(result.summary.contains("sk-live-1234567890abcdef"))
        XCTAssertGreaterThan(result.keyframes.compactMap { $0.deltaScore > 0.2 ? $0 : nil }.count, 0,
                             "Color flip mid-video should produce a high visual delta score")
    }
}
