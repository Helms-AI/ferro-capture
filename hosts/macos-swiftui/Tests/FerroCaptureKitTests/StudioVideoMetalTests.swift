import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import XCTest
@testable import FerroCaptureKit

final class StudioVideoMetalTests: XCTestCase {

    // MARK: - #1 Canvas Metadata, Snap Guides & Magnify Loupe

    func testMagnifyLoupeAnnotationMetadataBackwardCompatAndRender() throws {
        // Legacy JSON missing new optional fields must still decode cleanly
        let legacyJSON = ##"{"id":"a1","kind":"rectangle","x":0.1,"y":0.2,"width":0.3,"height":0.2,"text":"Box","hexColor":"#dc2626"}"##
        let legacy = try JSONDecoder().decode(VectorAnnotation.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.kind, .rectangle)
        XCTAssertNil(legacy.strokeColorHex)
        XCTAssertNil(legacy.strokeWidth)
        XCTAssertNil(legacy.fontSize)
        XCTAssertNil(legacy.magnifyZoom)

        // New magnifyLoupe round-trip + render changes output pixels
        let loupe = VectorAnnotation(
            kind: .magnifyLoupe,
            x: 0.25,
            y: 0.25,
            width: 0.30,
            height: 0.30,
            text: "",
            hexColor: "#38bdf8",
            strokeColorHex: "#38bdf8",
            strokeWidth: 3.0,
            fontSize: 14.0,
            magnifyZoom: 2.5
        )
        let encoded = try JSONEncoder().encode(loupe)
        let decoded = try JSONDecoder().decode(VectorAnnotation.self, from: encoded)
        XCTAssertEqual(decoded.kind, .magnifyLoupe)
        XCTAssertEqual(decoded.magnifyZoom, 2.5)
        XCTAssertEqual(decoded.strokeWidth, 3.0)

        let base = try XCTUnwrap(Self.makeCheckerImage(width: 128, height: 128))
        let plain = try XCTUnwrap(ImageStudioRenderer.render(source: base, annotations: [], config: BeautifierConfig(padding: 0, windowChrome: false, dropShadow: 0)))
        let withLoupe = try XCTUnwrap(ImageStudioRenderer.render(source: base, annotations: [loupe], config: BeautifierConfig(padding: 0, windowChrome: false, dropShadow: 0)))
        XCTAssertNotEqual(Self.rawRGBA(plain), Self.rawRGBA(withLoupe))
    }

    func testCanvasSnapEngineAndResizeHandleHitTest() {
        let sibling = CGRect(x: 0.50, y: 0.20, width: 0.20, height: 0.20)
        // Left edge snaps to sibling minX (0.50), centerY (0.298) snaps to sibling midY (0.30) -> y = 0.21
        let draggedCenter = CGRect(x: 0.492, y: 0.208, width: 0.18, height: 0.18)
        let snappedCenter = CanvasSnapEngine.snap(rect: draggedCenter, siblings: [sibling], threshold: 0.015)
        XCTAssertEqual(snappedCenter.rect.origin.x, 0.50, accuracy: 0.0001)
        XCTAssertEqual(snappedCenter.rect.midY, 0.30, accuracy: 0.0001)
        XCTAssertFalse(snappedCenter.guides.isEmpty)

        // Same height -> top edge snaps cleanly to sibling minY (0.20)
        let draggedTop = CGRect(x: 0.492, y: 0.208, width: 0.20, height: 0.20)
        let snappedTop = CanvasSnapEngine.snap(rect: draggedTop, siblings: [sibling], threshold: 0.015)
        XCTAssertEqual(snappedTop.rect.origin.x, 0.50, accuracy: 0.0001)
        XCTAssertEqual(snappedTop.rect.origin.y, 0.20, accuracy: 0.0001)

        // Resize corner hit-tests
        let target = CGRect(x: 0.20, y: 0.20, width: 0.40, height: 0.30)
        XCTAssertEqual(CanvasHandleHitTest.hitTest(point: CGPoint(x: 0.205, y: 0.205), in: target), .topLeft)
        XCTAssertEqual(CanvasHandleHitTest.hitTest(point: CGPoint(x: 0.595, y: 0.205), in: target), .topRight)
        XCTAssertEqual(CanvasHandleHitTest.hitTest(point: CGPoint(x: 0.205, y: 0.495), in: target), .bottomLeft)
        XCTAssertEqual(CanvasHandleHitTest.hitTest(point: CGPoint(x: 0.595, y: 0.495), in: target), .bottomRight)
        XCTAssertNil(CanvasHandleHitTest.hitTest(point: CGPoint(x: 0.40, y: 0.35), in: target))
    }

    // MARK: - #2 Visual Pixel-Diff & Heatmap Engine

    func testVisualDiffEngineIdenticalDifferentAndComparisonCards() throws {
        let left = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 64, height: 64, hex: "#141923"))
        let same = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 64, height: 64, hex: "#141923"))
        let right = try XCTUnwrap(Self.makeSolidWithBox(width: 64, height: 64, baseHex: "#141923", boxHex: "#ef4444", box: CGRect(x: 16, y: 16, width: 16, height: 16)))

        let zeroDiff = VisualDiffEngine.compare(left: left, right: same, pixelThreshold: 8)
        XCTAssertEqual(zeroDiff.changedPixelCount, 0)
        XCTAssertEqual(zeroDiff.diffPercent, 0.0, accuracy: 0.0001)
        XCTAssertTrue(zeroDiff.changedRegions.isEmpty)

        let diff = VisualDiffEngine.compare(left: left, right: right, pixelThreshold: 8)
        XCTAssertEqual(diff.totalPixelCount, 64 * 64)
        XCTAssertGreaterThan(diff.changedPixelCount, 200)
        XCTAssertGreaterThan(diff.diffPercent, 5.0)
        XCTAssertFalse(diff.changedRegions.isEmpty)
        XCTAssertNotNil(diff.heatmap)

        for mode in [VisualDiffMode.sideBySide, .curtainSplit, .heatmapOverlay] {
            let card = VisualDiffEngine.renderComparisonCard(left: left, right: right, mode: mode, splitFraction: 0.5)
            XCTAssertNotNil(card, "Failed to render \(mode)")
        }
    }

    // MARK: - #3 Video Segment Trim, Speed, Caption Editing & Auto-Zoom Clamp

    func testClipSegmentTrimSpeedCaptionCrudAndAutoZoomClamp() {
        let baseTimeline = ClipTimeline(sourceDurationSec: 10.0, initialLabel: "Main")
        let segId = baseTimeline.segments[0].id
        let trimmed = baseTimeline.trimSegment(id: segId, trimStartOffsetSec: 2.0, trimEndOffsetSec: 3.0)
        XCTAssertEqual(trimmed.segments[0].trimmedStartSec, 2.0, accuracy: 0.001)
        XCTAssertEqual(trimmed.segments[0].trimmedEndSec, 7.0, accuracy: 0.001)
        XCTAssertEqual(trimmed.totalEffectiveDurationSec, 5.0, accuracy: 0.001)

        let sped = trimmed.setSegmentSpeed(id: segId, speed: 2.0)
        XCTAssertEqual(sped.segments[0].speedMultiplier, 2.0, accuracy: 0.001)
        XCTAssertEqual(sped.totalEffectiveDurationSec, 2.5, accuracy: 0.001)

        let clampedHigh = trimmed.setSegmentSpeed(id: segId, speed: 99.0)
        XCTAssertEqual(clampedHigh.segments[0].speedMultiplier, 4.0, accuracy: 0.001)
        let clampedLow = trimmed.setSegmentSpeed(id: segId, speed: 0.01)
        XCTAssertEqual(clampedLow.segments[0].speedMultiplier, 0.25, accuracy: 0.001)

        // Caption CRUD
        var cues = [CaptionCue(index: 1, startSec: 0, endSec: 2, text: "First")]
        cues = SrtCaptionGenerator.insertCue(cues, startSec: 2, endSec: 4, text: "Second")
        XCTAssertEqual(cues.count, 2)
        cues = SrtCaptionGenerator.updateCue(cues, index: 2, text: "Second Edited")
        XCTAssertEqual(cues[1].text, "Second Edited")
        cues = SrtCaptionGenerator.deleteCue(cues, index: 1)
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues[0].index, 1)
        XCTAssertEqual(cues[0].text, "Second Edited")

        // AutoZoomKeyframe clamp
        let kf = AutoZoomKeyframe.clamped(startSec: 1.0, durationSec: 2.0, focusX: 1.8, focusY: -0.4, scale: 9.0)
        XCTAssertEqual(kf.focusX, 1.0, accuracy: 0.0001)
        XCTAssertEqual(kf.focusY, 0.0, accuracy: 0.0001)
        XCTAssertEqual(kf.zoomFactor, 4.0, accuracy: 0.0001)
    }

    // MARK: - #4 Lossless WebP (VP8L) + PNG Optimizer + ExportFormat

    func testWebPEncoderPureSwiftAndLosslessRoundTripAndPngOptimizer() throws {
        let img = try XCTUnwrap(Self.makeSolidWithBox(width: 32, height: 24, baseHex: "#0f172a", boxHex: "#22c55e", box: CGRect(x: 4, y: 4, width: 12, height: 10)))

        // Pure-Swift VP8L round-trip decodes natively via ImageIO with exact dimensions & pixels
        let pureWebP = try XCTUnwrap(WebPEncoder.encodeLosslessPureSwift(img))
        XCTAssertTrue(pureWebP.starts(with: Data("RIFF".utf8)))
        XCTAssertEqual(String(data: pureWebP[8..<12], encoding: .ascii), "WEBP")
        XCTAssertEqual(String(data: pureWebP[12..<16], encoding: .ascii), "VP8L")
        let decodedPure = try XCTUnwrap(CGImageSourceCreateWithData(pureWebP as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(decodedPure.width, 32)
        XCTAssertEqual(decodedPure.height, 24)
        XCTAssertEqual(Self.rawRGBA(decodedPure), Self.rawRGBA(img))

        // Public WebPEncoder + ExportFormat.webp return real .webp with isFallback: false
        let encodedWebP = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(img, format: .webp))
        XCTAssertEqual(encodedWebP.fileExtension, "webp")
        XCTAssertFalse(encodedWebP.isFallback)
        let decodedPub = try XCTUnwrap(CGImageSourceCreateWithData(encodedWebP.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(decodedPub.width, 32)
        XCTAssertEqual(decodedPub.height, 24)

        // PNG optimizer: <= standard PNG size and exact pixels
        let standardPng = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(img, format: .png))
        let optPng = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(img, format: .pngOptimized))
        XCTAssertEqual(optPng.fileExtension, "png")
        XCTAssertFalse(optPng.isFallback)
        XCTAssertLessThanOrEqual(optPng.data.count, standardPng.data.count)
        let decodedOpt = try XCTUnwrap(CGImageSourceCreateWithData(optPng.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(Self.rawRGBA(decodedOpt), Self.rawRGBA(img))

        // Explicit HEIC format
        let heic = ImageStudioRenderer.encodeWithMetadata(img, format: .heic)
        XCTAssertNotNil(heic)
        XCTAssertEqual(heic?.fileExtension, "heic")
    }

    // MARK: - #5 RecorderConfig Live Window-Lock

    func testRecorderConfigWindowLockDefaultsAndCodableRoundTrip() throws {
        let cfg = RecorderConfig(lockToWindowID: 4242, followWindowAcrossDisplays: false)
        XCTAssertEqual(cfg.lockToWindowID, 4242)
        XCTAssertFalse(cfg.followWindowAcrossDisplays)
        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(RecorderConfig.self, from: data)
        XCTAssertEqual(decoded.lockToWindowID, 4242)
        XCTAssertFalse(decoded.followWindowAcrossDisplays)

        // Legacy JSON missing new fields decodes safely
        let legacy = try JSONDecoder().decode(RecorderConfig.self, from: Data(#"{"width":1280,"height":720}"#.utf8))
        XCTAssertNil(legacy.lockToWindowID)
        XCTAssertTrue(legacy.followWindowAcrossDisplays)
    }

    // MARK: - #8 Metal GPU Video Composition

    func testMetalVideoCompositorProbeRenderAndClearCaches() throws {
        let compositor = MetalVideoCompositor.shared
        let deviceName = compositor.deviceName
        XCTAssertFalse(deviceName.isEmpty)

        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 64, height: 48, hex: "#3b82f6"))
        let ci = CIImage(cgImage: src)
        let rendered = compositor.renderImage(ci, extent: CGRect(x: 0, y: 0, width: 64, height: 48))
        XCTAssertNotNil(rendered)
        XCTAssertEqual(rendered?.width, 64)
        XCTAssertEqual(rendered?.height, 48)
        compositor.clearCaches()
    }

    // MARK: - Helpers

    private static func makeCheckerImage(width: Int, height: Int) -> CGImage? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        for y in stride(from: 0, to: height, by: 16) {
            for x in stride(from: 0, to: width, by: 16) {
                let dark = ((x / 16) + (y / 16)).isMultiple(of: 2)
                ctx.setFillColor(red: dark ? 0.1 : 0.9, green: dark ? 0.15 : 0.25, blue: dark ? 0.25 : 0.4, alpha: 1.0)
                ctx.fill(CGRect(x: x, y: y, width: 16, height: 16))
            }
        }
        return ctx.makeImage()
    }

    private static func makeSolidWithBox(width: Int, height: Int, baseHex: String, boxHex: String, box: CGRect) -> CGImage? {
        guard let base = ImageStudioRenderer.makeSolidTestImage(width: width, height: height, hex: baseHex),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        let cleaned = boxHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&v)
        ctx.setFillColor(red: CGFloat((v >> 16) & 0xFF) / 255.0, green: CGFloat((v >> 8) & 0xFF) / 255.0, blue: CGFloat(v & 0xFF) / 255.0, alpha: 1.0)
        ctx.fill(box)
        return ctx.makeImage()
    }

    private static func rawRGBA(_ image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return []
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }
}
