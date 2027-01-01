import CoreGraphics
import XCTest
@testable import FerroCaptureKit

final class RegionSelectionGeometryTests: XCTestCase {

    func testLoupeCenterStaysOutsideMouseClearanceAtCenterAndAllCorners() {
        let screenSize = CGSize(width: 1440, height: 900)
        let cardSize = CGSize(width: 166, height: 178)
        let clearance: CGFloat = 34
        let topInset: CGFloat = 42
        let bottomInset: CGFloat = 78
        let edgePad: CGFloat = 14

        let testCursors: [CGPoint] = [
            CGPoint(x: 720, y: 450),     // center
            CGPoint(x: 0, y: 0),         // top-left corner
            CGPoint(x: 1440, y: 0),      // top-right corner
            CGPoint(x: 0, y: 900),       // bottom-left corner
            CGPoint(x: 1440, y: 900),    // bottom-right corner
            CGPoint(x: 720, y: 0),       // top edge
            CGPoint(x: 720, y: 900),     // bottom edge
            CGPoint(x: 0, y: 450),       // left edge
            CGPoint(x: 1440, y: 450),    // right edge
            CGPoint(x: 20, y: 44),       // near top-left inset
            CGPoint(x: 1420, y: 820),    // near bottom-right action bar
        ]

        for cursor in testCursors {
            let center = RegionSelectionGeometry.loupeCenter(
                cursor: cursor,
                selection: nil,
                cardSize: cardSize,
                screenSize: screenSize,
                mouseClearance: clearance,
                topInset: topInset,
                bottomInset: bottomInset,
                edgePadding: edgePad
            )
            let cardRect = CGRect(
                x: center.x - cardSize.width * 0.5,
                y: center.y - cardSize.height * 0.5,
                width: cardSize.width,
                height: cardSize.height
            )
            let clearanceBox = CGRect(
                x: cursor.x - clearance,
                y: cursor.y - clearance,
                width: clearance * 2,
                height: clearance * 2
            )

            XCTAssertGreaterThanOrEqual(cardRect.minX, edgePad - 0.5, "cursor=\(cursor) card=\(cardRect)")
            XCTAssertLessThanOrEqual(cardRect.maxX, screenSize.width - edgePad + 0.5, "cursor=\(cursor) card=\(cardRect)")
            XCTAssertGreaterThanOrEqual(cardRect.minY, topInset - 0.5, "cursor=\(cursor) card=\(cardRect)")
            XCTAssertLessThanOrEqual(cardRect.maxY, screenSize.height - bottomInset + 0.5, "cursor=\(cursor) card=\(cardRect)")
            XCTAssertFalse(cardRect.intersects(clearanceBox), "Loupe must stay strictly outside mouse clearance at cursor=\(cursor), card=\(cardRect)")
        }
    }

    func testLoupeCenterAvoidsActiveSelectionWhileDraggingInAllDirections() {
        let screenSize = CGSize(width: 1440, height: 900)
        let cardSize = CGSize(width: 166, height: 178)
        let clearance: CGFloat = 34
        let anchor = CGPoint(x: 700, y: 450)
        let deltas: [CGVector] = [
            CGVector(dx: 240, dy: 160),   // ↘
            CGVector(dx: -240, dy: 160),  // ↙
            CGVector(dx: 240, dy: -160),  // ↗
            CGVector(dx: -240, dy: -160), // ↖
        ]

        for d in deltas {
            let cursor = CGPoint(x: anchor.x + d.dx, y: anchor.y + d.dy)
            let selection = CGRect(
                x: min(anchor.x, cursor.x),
                y: min(anchor.y, cursor.y),
                width: abs(d.dx),
                height: abs(d.dy)
            )
            let center = RegionSelectionGeometry.loupeCenter(
                cursor: cursor,
                selection: selection,
                cardSize: cardSize,
                screenSize: screenSize,
                mouseClearance: clearance
            )
            let cardRect = CGRect(
                x: center.x - cardSize.width * 0.5,
                y: center.y - cardSize.height * 0.5,
                width: cardSize.width,
                height: cardSize.height
            )
            let clearanceBox = CGRect(
                x: cursor.x - clearance,
                y: cursor.y - clearance,
                width: clearance * 2,
                height: clearance * 2
            )

            XCTAssertFalse(cardRect.intersects(clearanceBox), "Loupe overlapped mouse at delta=\(d)")
            XCTAssertFalse(cardRect.intersects(selection), "Loupe overlapped expanding selection at delta=\(d), card=\(cardRect), sel=\(selection)")
        }
    }

    func testSelectionPhaseLifecycleAimingToDraggingToSelected() {
        let screenSize = CGSize(width: 1440, height: 900)
        var machine = RegionSelectionMachine(
            screenSize: screenSize,
            initialCursor: CGPoint(x: 320, y: 240),
            initialRect: nil
        )

        XCTAssertEqual(machine.phase, .aiming)
        XCTAssertNil(machine.selection)
        XCTAssertTrue(machine.isLoupeVisible)

        // Hovering in aiming moves cursor without creating a selection
        machine.moveCursor(to: CGPoint(x: 500, y: 300))
        XCTAssertEqual(machine.phase, .aiming)
        XCTAssertEqual(machine.cursorLocation, CGPoint(x: 500, y: 300))
        XCTAssertNil(machine.selection)
        XCTAssertTrue(machine.isLoupeVisible)

        // Accidental tiny click (< 4pt) returns to aiming with nil selection
        machine.dragChanged(start: CGPoint(x: 500, y: 300), current: CGPoint(x: 502, y: 301))
        machine.dragEnded()
        XCTAssertEqual(machine.phase, .aiming)
        XCTAssertNil(machine.selection)
        XCTAssertTrue(machine.isLoupeVisible)

        // Real drag up-left expands smoothly from start anchor
        let anchor = CGPoint(x: 600, y: 500)
        let current = CGPoint(x: 400, y: 320)
        machine.dragChanged(start: anchor, current: current)
        XCTAssertEqual(machine.phase, .dragging(anchor: anchor))
        XCTAssertEqual(machine.selection, CGRect(x: 400, y: 320, width: 200, height: 180))
        XCTAssertEqual(machine.cursorLocation, current)
        XCTAssertTrue(machine.isLoupeVisible)

        // Release locks into .selected and keeps loupe visible
        machine.dragEnded()
        XCTAssertEqual(machine.phase, .selected)
        XCTAssertEqual(machine.selection, CGRect(x: 400, y: 320, width: 200, height: 180))
        XCTAssertTrue(machine.isLoupeVisible)

        // Dragging outside existing selection starts a fresh expanding selection
        let newStart = CGPoint(x: 900, y: 200)
        let newEnd = CGPoint(x: 1120, y: 420)
        machine.dragChanged(start: newStart, current: newEnd)
        XCTAssertEqual(machine.phase, .dragging(anchor: newStart))
        XCTAssertEqual(machine.selection, CGRect(x: 900, y: 200, width: 220, height: 220))
        machine.dragEnded()
        XCTAssertEqual(machine.phase, .selected)

        // Dragging inside existing selection moves it without changing size
        machine.dragChanged(start: CGPoint(x: 950, y: 250), current: CGPoint(x: 990, y: 290))
        XCTAssertEqual(machine.selection, CGRect(x: 940, y: 240, width: 220, height: 220))
        machine.dragEnded()

        // Dragging bottom-right handle resizes it
        let br = CGPoint(x: 1160, y: 460)
        machine.dragChanged(start: br, current: CGPoint(x: 1200, y: 510))
        XCTAssertEqual(machine.selection, CGRect(x: 940, y: 240, width: 260, height: 270))
        machine.dragEnded()

        // Initializing with initialRect opens directly in .selected
        let preset = RegionSelectionMachine(
            screenSize: screenSize,
            initialCursor: CGPoint(x: 100, y: 100),
            initialRect: CGRect(x: 120, y: 140, width: 300, height: 200)
        )
        XCTAssertEqual(preset.phase, .selected)
        XCTAssertEqual(preset.selection, CGRect(x: 120, y: 140, width: 300, height: 200))
        XCTAssertTrue(preset.isLoupeVisible)
    }

    func testCocoaToOverlayLocalPointConversion() {
        let frame = CGRect(x: 100, y: 50, width: 1440, height: 900)
        let local = RegionSelectionGeometry.cocoaToOverlayPoint(
            mouseLocation: CGPoint(x: 340, y: 750),
            screenFrame: frame
        )
        XCTAssertEqual(local, CGPoint(x: 240, y: 200))

        let clampedLow = RegionSelectionGeometry.cocoaToOverlayPoint(
            mouseLocation: CGPoint(x: -50, y: 2000),
            screenFrame: frame
        )
        XCTAssertEqual(clampedLow, CGPoint(x: 0, y: 0))

        let clampedHigh = RegionSelectionGeometry.cocoaToOverlayPoint(
            mouseLocation: CGPoint(x: 5000, y: -100),
            screenFrame: frame
        )
        XCTAssertEqual(clampedHigh, CGPoint(x: 1440, y: 900))
    }

    func testRegionOverlayModeBehaviorAndCopy() {
        XCTAssertFalse(RegionOverlayMode.interactive.autoCompletesOnDragEnd)
        XCTAssertTrue(RegionOverlayMode.instantImage.autoCompletesOnDragEnd)
        XCTAssertTrue(RegionOverlayMode.instantRecord.autoCompletesOnDragEnd)
        XCTAssertTrue(RegionOverlayMode.instantWindow.autoCompletesOnDragEnd)

        XCTAssertFalse(RegionOverlayMode.interactive.topHudSubtitle.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantImage.topHudSubtitle.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantRecord.topHudSubtitle.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantWindow.topHudSubtitle.isEmpty)

        XCTAssertFalse(RegionOverlayMode.interactive.aimingHintText.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantImage.aimingHintText.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantRecord.aimingHintText.isEmpty)
        XCTAssertFalse(RegionOverlayMode.instantWindow.aimingHintText.isEmpty)

        XCTAssertNotEqual(RegionOverlayMode.instantImage.topHudSubtitle, RegionOverlayMode.instantRecord.topHudSubtitle)
        XCTAssertNotEqual(RegionOverlayMode.instantWindow.topHudSubtitle, RegionOverlayMode.instantImage.topHudSubtitle)
        XCTAssertNotEqual(RegionOverlayMode.instantImage.aimingHintText, RegionOverlayMode.instantRecord.aimingHintText)
        XCTAssertNotEqual(RegionOverlayMode.instantWindow.aimingHintText, RegionOverlayMode.instantImage.aimingHintText)
    }
}
