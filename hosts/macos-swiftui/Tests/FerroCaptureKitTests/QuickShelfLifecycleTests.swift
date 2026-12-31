import CoreGraphics
import XCTest
@testable import FerroCaptureKit

final class QuickShelfLifecycleTests: XCTestCase {

    func testPolicyDefaultsAndDimensions() {
        XCTAssertEqual(QuickShelfPolicy.defaultAutoDismissSeconds, 6)
        XCTAssertEqual(QuickShelfPolicy.autoDismissSeconds, 6.0)
        XCTAssertEqual(QuickShelfPolicy.durationOptions, [3, 5, 6, 10, 15, 30, 0])
        XCTAssertEqual(QuickShelfPolicy.panelSize, CGSize(width: 336, height: 224))
        XCTAssertEqual(QuickShelfPolicy.previewSize, CGSize(width: 312, height: 124))
        XCTAssertEqual(QuickShelfPolicy.normalizedAutoDismissSeconds(-5), 0)
        XCTAssertEqual(QuickShelfPolicy.normalizedAutoDismissSeconds(0), 0)
        XCTAssertEqual(QuickShelfPolicy.normalizedAutoDismissSeconds(12), 12)
        XCTAssertEqual(QuickShelfPolicy.normalizedAutoDismissSeconds(999), 300)
        XCTAssertEqual(QuickShelfPolicy.durationLabel(for: 0), "Never")
        XCTAssertEqual(QuickShelfPolicy.durationLabel(for: 6), "6 s")
    }

    func testShouldAutoDismissPausesOnHoverOrPopoverOrNever() {
        XCTAssertTrue(QuickShelfPolicy.shouldAutoDismiss(isHovered: false, isPopoverOpen: false))
        XCTAssertTrue(QuickShelfPolicy.shouldAutoDismiss(isHovered: false, isPopoverOpen: false, autoDismissSeconds: 10))
        XCTAssertFalse(QuickShelfPolicy.shouldAutoDismiss(isHovered: false, isPopoverOpen: false, autoDismissSeconds: 0))
        XCTAssertFalse(QuickShelfPolicy.shouldAutoDismiss(isHovered: true, isPopoverOpen: false))
        XCTAssertFalse(QuickShelfPolicy.shouldAutoDismiss(isHovered: false, isPopoverOpen: true))
        XCTAssertFalse(QuickShelfPolicy.shouldAutoDismiss(isHovered: true, isPopoverOpen: true))
    }

    func testShelfFramePlacesBottomLeftWithinVisibleFrame() {
        let screen = CGRect(x: 0, y: 34, width: 1728, height: 1083)
        let frame = QuickShelfPolicy.shelfFrame(in: screen)
        XCTAssertEqual(frame.origin, CGPoint(x: 24, y: 58))
        XCTAssertEqual(frame.size, CGSize(width: 336, height: 224))

        let offsetScreen = CGRect(x: 1728, y: 0, width: 1440, height: 900)
        let offsetFrame = QuickShelfPolicy.shelfFrame(in: offsetScreen)
        XCTAssertEqual(offsetFrame.origin, CGPoint(x: 1752, y: 24))
        XCTAssertEqual(offsetFrame.size, CGSize(width: 336, height: 224))

        let tinyScreen = CGRect(x: 0, y: 0, width: 320, height: 200)
        let clamped = QuickShelfPolicy.shelfFrame(in: tinyScreen)
        XCTAssertGreaterThanOrEqual(clamped.minX, tinyScreen.minX)
        XCTAssertGreaterThanOrEqual(clamped.minY, tinyScreen.minY)
        XCTAssertEqual(clamped.size, CGSize(width: 336, height: 224))
    }
}
