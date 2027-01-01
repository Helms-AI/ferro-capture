import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class StudioViewportSizingTests: XCTestCase {

    func testLandscapeFullscreenImageFillsViewportProportionally() {
        let fitted = StudioViewportSizing.fittedCardSize(
            mediaSize: CGSize(width: 3456, height: 2234),
            availableSize: CGSize(width: 900, height: 700),
            padding: 20,
            chromeHeight: 30
        )
        // Must fill far beyond the old 680x410 cap without overflowing 900x700
        XCTAssertGreaterThan(fitted.cardSize.width, 860)
        XCTAssertLessThanOrEqual(fitted.cardSize.width, 900.5)
        XCTAssertLessThanOrEqual(fitted.cardSize.height, 700.5)
        let sourceAspect = 3456.0 / 2234.0
        let mediaAspect = fitted.mediaSize.width / fitted.mediaSize.height
        XCTAssertEqual(mediaAspect, sourceAspect, accuracy: 0.01)
        XCTAssertEqual(fitted.cardSize.width, fitted.mediaSize.width + 40, accuracy: 0.5)
        XCTAssertEqual(fitted.cardSize.height, fitted.mediaSize.height + 70, accuracy: 0.5)
    }

    func testTallNarrowRegionFillsHeightWithoutHorizontalBars() {
        let fitted = StudioViewportSizing.fittedCardSize(
            mediaSize: CGSize(width: 300, height: 900),
            availableSize: CGSize(width: 900, height: 700),
            padding: 16,
            chromeHeight: 30
        )
        XCTAssertEqual(fitted.cardSize.height, 700, accuracy: 0.5)
        XCTAssertLessThan(fitted.cardSize.width, 280)
        XCTAssertEqual(fitted.mediaSize.width / fitted.mediaSize.height, 1.0 / 3.0, accuracy: 0.01)
    }

    func testWideStripRegionFillsWidthWithoutVerticalBars() {
        let fitted = StudioViewportSizing.fittedCardSize(
            mediaSize: CGSize(width: 1600, height: 240),
            availableSize: CGSize(width: 900, height: 700),
            padding: 16,
            chromeHeight: 30
        )
        XCTAssertEqual(fitted.cardSize.width, 900, accuracy: 0.5)
        XCTAssertLessThan(fitted.cardSize.height, 220)
        XCTAssertEqual(fitted.mediaSize.width / fitted.mediaSize.height, 1600.0 / 240.0, accuracy: 0.02)
    }

    func testForcedAspectRatioConstrainsOuterCardProportionally() {
        let fitted16x9 = StudioViewportSizing.fittedCardSize(
            mediaSize: CGSize(width: 1000, height: 1000),
            availableSize: CGSize(width: 900, height: 700),
            padding: 16,
            chromeHeight: 30,
            forcedAspectRatio: 16.0 / 9.0
        )
        XCTAssertEqual(fitted16x9.cardSize.width / fitted16x9.cardSize.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(fitted16x9.cardSize.width, 900.5)
        XCTAssertLessThanOrEqual(fitted16x9.cardSize.height, 700.5)

        let fitted9x16 = StudioViewportSizing.fittedCardSize(
            mediaSize: CGSize(width: 1920, height: 1080),
            availableSize: CGSize(width: 900, height: 700),
            padding: 14,
            chromeHeight: 28,
            forcedAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(fitted9x16.cardSize.width / fitted9x16.cardSize.height, 9.0 / 16.0, accuracy: 0.01)
        XCTAssertEqual(fitted9x16.cardSize.height, 700, accuracy: 0.5)
    }

    func testZeroMediaSizeFallsBackCleanly() {
        let fitted = StudioViewportSizing.fittedCardSize(
            mediaSize: .zero,
            availableSize: CGSize(width: 800, height: 600),
            padding: 16,
            chromeHeight: 28
        )
        XCTAssertTrue(fitted.cardSize.width.isFinite && fitted.cardSize.width > 0)
        XCTAssertTrue(fitted.cardSize.height.isFinite && fitted.cardSize.height > 0)
        XCTAssertEqual(fitted.mediaSize.width / fitted.mediaSize.height, 1.6, accuracy: 0.02)
    }

    func testWriteImageCaptureForJpegAlsoWritesPngDataToPasteboard() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-clip-png-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cg = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 32, height: 24, hex: "#dc2626"))
        let jpegData = try XCTUnwrap(ImageStudioRenderer.encode(cg, format: .jpeg))
        let jpegURL = tmpDir.appendingPathComponent("shot.jpg")
        try jpegData.write(to: jpegURL)

        let pb = NSPasteboard(name: NSPasteboard.Name("fc-test-\(UUID().uuidString)"))
        CaptureClipboard.writeImageCapture(url: jpegURL, data: jpegData, fileExtension: "jpg", to: pb)

        let pngData = pb.data(forType: .png)
        XCTAssertNotNil(pngData, "Non-PNG captures should also populate .png on pasteboard for web/Electron apps")
        XCTAssertGreaterThan(pngData?.count ?? 0, 50)
        XCTAssertNotNil(pb.data(forType: .tiff))
        XCTAssertNotNil(pb.string(forType: .fileURL))
    }
}
