import XCTest
@testable import FerroCaptureKit

@MainActor
final class ReplayKeeperTests: XCTestCase {
    private final class FakeSource: ReplaySource, @unchecked Sendable {
        var kept: [RollingReplayWindow] = []
        var stops = 0
        var forgets = 0
        var failure: (any Error)?
        func startKeeping(_ window: RollingReplayWindow, showCursor: Bool) async throws {
            if let failure { throw failure }
            kept.append(window)
        }
        func stopKeeping() async { stops += 1 }
        func forget() { forgets += 1 }
    }

    func testReplayIsOffUntilSomeoneTurnsItOn() async throws {
        let source = FakeSource()
        let keeper = ReplayKeeper(source: source, window: .sec120)
        XCTAssertFalse(keeper.isOn)
        XCTAssertEqual(keeper.seconds, 0)
        try await keeper.turnOn(.sec30, showCursor: true)
        XCTAssertEqual(source.kept, [.sec30])
        XCTAssertEqual(keeper.seconds, 30)
    }

    func testReplayStaysOffWhenTheScreenCannotBeRead() async {
        let source = FakeSource()
        source.failure = RecorderError.permissionDenied
        let keeper = ReplayKeeper(source: source)
        do { try await keeper.turnOn(.sec60, showCursor: true); XCTFail("must throw") } catch {}
        XCTAssertFalse(keeper.isOn)
    }

    func testTurningReplayOffForgetsWhatWasKept() async throws {
        let source = FakeSource()
        let keeper = ReplayKeeper(source: source)
        try await keeper.turnOn(.sec60, showCursor: true)
        await keeper.turnOff()
        XCTAssertEqual(source.stops, 1)
        XCTAssertEqual(source.forgets, 1)
        XCTAssertEqual(keeper.seconds, 0)
    }

    func testReplayContinuesAfterARecording() async throws {
        let source = FakeSource()
        let keeper = ReplayKeeper(source: source)
        await keeper.recordingEnded(showCursor: true)
        XCTAssertEqual(source.kept, [], "A recording must not turn replay on")
        try await keeper.turnOn(.sec120, showCursor: true)
        await keeper.recordingEnded(showCursor: true)
        XCTAssertEqual(source.kept, [.sec120, .sec120])
        XCTAssertTrue(keeper.isOn)
        source.failure = RecorderError.permissionDenied
        await keeper.recordingEnded(showCursor: true)
        XCTAssertFalse(keeper.isOn)
    }

    func testReplayIsOffWhenMacOSStopsIt() async throws {
        let keeper = ReplayKeeper(source: FakeSource())
        try await keeper.turnOn(.sec60, showCursor: true)
        keeper.sourceStopped()
        XCTAssertFalse(keeper.isOn)
    }

    func testTheMenuSaysThatReplayIsOff() {
        let items = HotkeyRegistry().buildTrayMenu(
            defaultProviderName: "OneDrive", replaySeconds: 0, isRecording: false, hideDesktopIcons: false, recentCount: 0
        ).flatMap(\.items)
        XCTAssertEqual(items.first { $0.id == "save_replay" }?.statusSuffix, "Off")
        XCTAssertEqual(items.first { $0.id == "save_replay" }?.title, "Save Rolling Replay")
        XCTAssertEqual(items.first { $0.id == "open_main_app" }?.statusSuffix, "Ready")
    }

    func testCaptureCardsSayWhatWillHappen() {
        XCTAssertEqual(CaptureMode.display.detail(countdown: 3, replay: 0), "Takes the picture after 3 seconds.")
        XCTAssertEqual(CaptureMode.display.detail(countdown: 0, replay: 0), "Takes the picture at once.")
        XCTAssertEqual(CaptureMode.replaySave.detail(countdown: 0, replay: 0, preferred: 60), "Off. Press to keep the last 60 seconds from now on.")
        XCTAssertEqual(CaptureMode.replaySave.detail(countdown: 0, replay: 30), "On. Press to save the last 30 seconds.")
        let words = CaptureMode.allCases.map { $0.title + $0.detail(countdown: 3, replay: 0) }.joined()
        for jargon in ["OCR", "4K", "buffer", "VideoToolbox", "HUD", "OBS"] { XCTAssertFalse(words.contains(jargon), jargon) }
    }
}
