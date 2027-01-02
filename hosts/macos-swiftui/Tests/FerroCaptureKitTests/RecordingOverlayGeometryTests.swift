import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class RecordingOverlayGeometryTests: XCTestCase {

    func testFormatElapsedClampsNegativeAndFormatsMMSSAndHMMSS() {
        XCTAssertEqual(RecordingFrameGeometry.formatElapsed(-4.2), "00:00")
        XCTAssertEqual(RecordingFrameGeometry.formatElapsed(0), "00:00")
        XCTAssertEqual(RecordingFrameGeometry.formatElapsed(9.9), "00:09")
        XCTAssertEqual(RecordingFrameGeometry.formatElapsed(65), "01:05")
        XCTAssertEqual(RecordingFrameGeometry.formatElapsed(3661), "1:01:01")
    }

    func testQuartzToCocoaFlipsYOnPrimaryAndSecondaryDisplays() {
        let primaryDisplay = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let primaryScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let qRect = CGRect(x: 100, y: 50, width: 400, height: 200)
        let cRect = RecordingFrameGeometry.quartzToCocoa(
            rect: qRect,
            displayBounds: primaryDisplay,
            screenFrame: primaryScreen
        )
        XCTAssertEqual(cRect.origin.x, 100, accuracy: 0.5)
        XCTAssertEqual(cRect.origin.y, 650, accuracy: 0.5)
        XCTAssertEqual(cRect.width, 400, accuracy: 0.5)
        XCTAssertEqual(cRect.height, 200, accuracy: 0.5)

        // Secondary display offset to the right with a different AppKit origin
        let secDisplay = CGRect(x: 1440, y: 100, width: 1920, height: 1080)
        let secScreen = CGRect(x: 1440, y: -180, width: 1920, height: 1080)
        let secQuartz = CGRect(x: 1540, y: 200, width: 600, height: 300)
        let secCocoa = RecordingFrameGeometry.quartzToCocoa(
            rect: secQuartz,
            displayBounds: secDisplay,
            screenFrame: secScreen
        )
        XCTAssertEqual(secCocoa.origin.x, 1540, accuracy: 0.5)
        XCTAssertEqual(secCocoa.origin.y, 500, accuracy: 0.5)
        XCTAssertEqual(secCocoa.width, 600, accuracy: 0.5)
        XCTAssertEqual(secCocoa.height, 300, accuracy: 0.5)
    }

    func testFrameOverlayRectExpandsOutwardForRegionAndMatchesScreenForDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let regionRect = CGRect(x: 200, y: 150, width: 500, height: 300)
        let expanded = RecordingFrameGeometry.frameOverlayRect(
            for: .region(regionRect, displayID: nil),
            screenFrame: screen,
            displayBounds: display,
            borderWidth: 3
        )
        XCTAssertEqual(expanded.origin.x, 197, accuracy: 0.5)
        XCTAssertEqual(expanded.origin.y, 447, accuracy: 0.5)
        XCTAssertEqual(expanded.width, 506, accuracy: 0.5)
        XCTAssertEqual(expanded.height, 306, accuracy: 0.5)

        let fullscreen = RecordingFrameGeometry.frameOverlayRect(
            for: .display(displayID: nil),
            screenFrame: screen,
            displayBounds: display,
            borderWidth: 3
        )
        XCTAssertEqual(fullscreen, screen)
    }

    func testControlBarOriginPrefersBelowThenAboveAndClampsInsideVisibleFrame() {
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 830)
        let barSize = CGSize(width: 320, height: 40)

        // Centered below when room exists
        let midFrame = CGRect(x: 300, y: 300, width: 500, height: 300)
        let below = RecordingFrameGeometry.controlBarOrigin(forFrame: midFrame, barSize: barSize, visibleFrame: visible, margin: 12)
        XCTAssertEqual(below.x, 390, accuracy: 0.5)
        XCTAssertEqual(below.y, 248, accuracy: 0.5)

        // Above when near bottom edge
        let lowFrame = CGRect(x: 300, y: 44, width: 500, height: 300)
        let above = RecordingFrameGeometry.controlBarOrigin(forFrame: lowFrame, barSize: barSize, visibleFrame: visible, margin: 12)
        XCTAssertEqual(above.x, 390, accuracy: 0.5)
        XCTAssertEqual(above.y, 356, accuracy: 0.5)

        // Bottom-center for fullscreen frame
        let fullFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let fullBar = RecordingFrameGeometry.controlBarOrigin(forFrame: fullFrame, barSize: barSize, visibleFrame: visible, margin: 12)
        XCTAssertEqual(fullBar.x, 560, accuracy: 0.5)
        XCTAssertEqual(fullBar.y, 52, accuracy: 0.5)

        // Clamped horizontally when frame is near right edge
        let edgeFrame = CGRect(x: 1350, y: 300, width: 90, height: 200)
        let clamped = RecordingFrameGeometry.controlBarOrigin(forFrame: edgeFrame, barSize: barSize, visibleFrame: visible, margin: 12)
        XCTAssertEqual(clamped.x, 1108, accuracy: 0.5)
    }

    func testRecorderConfigExcludedWindowNumbersDefaultsEmptyAndValidates() {
        let defaultCfg = RecorderConfig()
        XCTAssertTrue(defaultCfg.excludedWindowNumbers.isEmpty)

        let customCfg = RecorderConfig(excludedWindowNumbers: [101, 202])
        let validated = customCfg.validated()
        XCTAssertEqual(validated.excludedWindowNumbers, [101, 202])
    }

    func testTrayMenuPrependsStopRecordingWhenRecordingAndOmitsWhenIdle() {
        let registry = HotkeyRegistry(preset: .ferro)

        let activeSections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: true,
            hideDesktopIcons: false,
            recentCount: 3
        )
        let firstActive = activeSections.first?.items ?? []
        XCTAssertEqual(firstActive.first?.id, "stop_recording")
        XCTAssertEqual(firstActive.first?.title, "Stop recording")
        XCTAssertTrue(firstActive.contains { $0.id == "pause_resume_record" })

        let idleSections = registry.buildTrayMenu(
            defaultProviderName: "Local Folder",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: false,
            recentCount: 3
        )
        let allIdleIds = idleSections.flatMap(\.items).map(\.id)
        XCTAssertFalse(allIdleIds.contains("stop_recording"))
    }
}
