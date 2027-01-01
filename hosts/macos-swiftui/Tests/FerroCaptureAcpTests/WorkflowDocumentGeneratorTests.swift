import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import XCTest
@testable import FerroCaptureAcp
@testable import FerroCaptureKit

enum TestVideoFixture {
    static func writeSyntheticMP4(
        to url: URL,
        width: Int = 320,
        height: Int = 240,
        frameCount: Int = 12,
        fps: Int32 = 4,
        changeAtFrame: Int? = 6
    ) async throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let pool = adaptor.pixelBufferPool!
        for i in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var maybeBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
            guard let buffer = maybeBuffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let isAfterChange = changeAtFrame.map { i >= $0 } ?? false
            let r: UInt8 = isAfterChange ? 220 : 24
            let g: UInt8 = isAfterChange ? 40 : 80
            let b: UInt8 = isAfterChange ? 40 : 180
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    row[x * 4] = 255 // A
                    row[x * 4 + 1] = r // R
                    row[x * 4 + 2] = g // G
                    row[x * 4 + 3] = b // B
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let pts = CMTime(value: CMTimeValue(i), timescale: fps)
            adaptor.append(buffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let err = writer.error {
            throw err
        }
    }
}

final class WorkflowDocumentGeneratorTests: XCTestCase {

    func testGeneratesSopGuideWithKeyframesCaptionsAndPiiScrubbing() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-workflow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let videoURL = tmpDir.appendingPathComponent("demo.mp4")
        let assetsDir = tmpDir.appendingPathComponent("assets", isDirectory: true)
        try await TestVideoFixture.writeSyntheticMP4(to: videoURL, frameCount: 12, fps: 4, changeAtFrame: 6)

        let telemetry: [CursorEvent] = [
            CursorEvent(kind: .click, timestampSec: 0.5, normX: 0.25, normY: 0.30),
            CursorEvent(kind: .keystroke, timestampSec: 1.0, normX: 0.25, normY: 0.30, keyLabel: "a", modifiers: []),
            CursorEvent(kind: .click, timestampSec: 2.0, normX: 0.70, normY: 0.60),
        ]
        let captions: [CaptionCue] = [
            CaptionCue(index: 1, startSec: 0.2, endSec: 1.1, text: "Open settings for alex@example.dev"),
            CaptionCue(index: 2, startSec: 1.7, endSec: 2.6, text: "Paste key sk-live-1234567890abcdef and save"),
        ]

        let doc = await WorkflowDocumentGenerator.generate(
            videoURL: videoURL,
            telemetry: telemetry,
            captions: captions,
            format: .sopGuide,
            outputAssetsDir: assetsDir,
            appName: "FerroCapture"
        )

        XCTAssertEqual(doc.format, .sopGuide)
        XCTAssertEqual(doc.steps.count, 2)
        XCTAssertEqual(doc.keyframePaths.count, 2)
        for path in doc.keyframePaths {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "Expected badged keyframe PNG at \(path)")
        }
        XCTAssertGreaterThanOrEqual(doc.redactedPiiCount, 2)
        XCTAssertFalse(doc.markdown.contains("alex@example.dev"))
        XCTAssertFalse(doc.markdown.contains("sk-live-1234567890abcdef"))
        XCTAssertTrue(doc.markdown.contains("Step 1"))
        XCTAssertTrue(doc.markdown.contains("Step 2"))
    }

    func testSupportsPrWalkthroughAndBugTicketWithoutVideo() async {
        let telemetry: [CursorEvent] = [
            CursorEvent(kind: .click, timestampSec: 0.4, normX: 0.5, normY: 0.5),
            CursorEvent(kind: .click, timestampSec: 1.8, normX: 0.2, normY: 0.8),
        ]
        let captions: [CaptionCue] = [
            CaptionCue(index: 1, startSec: 0.1, endSec: 0.9, text: "Click Export"),
            CaptionCue(index: 2, startSec: 1.5, endSec: 2.2, text: "Error banner appeared"),
        ]

        let prDoc = await WorkflowDocumentGenerator.generate(
            videoURL: nil,
            telemetry: telemetry,
            captions: captions,
            format: .prWalkthrough,
            outputAssetsDir: nil,
            appName: "Workshop"
        )
        XCTAssertEqual(prDoc.format, .prWalkthrough)
        XCTAssertTrue(prDoc.markdown.contains("## Flow Walkthrough"))
        XCTAssertTrue(prDoc.markdown.contains("Verification Checklist"))
        XCTAssertTrue(prDoc.keyframePaths.isEmpty)

        let bugDoc = await WorkflowDocumentGenerator.generate(
            videoURL: nil,
            telemetry: telemetry,
            captions: captions,
            format: .bugTicket,
            outputAssetsDir: nil,
            appName: "Workshop"
        )
        XCTAssertEqual(bugDoc.format, .bugTicket)
        XCTAssertTrue(bugDoc.markdown.contains("Steps to Reproduce"))
        XCTAssertTrue(bugDoc.markdown.contains("Error banner appeared"))
    }
}
