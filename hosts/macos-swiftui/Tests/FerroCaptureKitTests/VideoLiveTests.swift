import AVFoundation
import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class VideoLiveTests: XCTestCase {

    // MARK: - Helpers

    private func makeStripedVerticalFrame(
        width: Int,
        height: Int,
        stickyTop: Int,
        scrollOffset: Int
    ) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for row in 0..<height {
            let isHeader = row < stickyTop
            let r: CGFloat
            let g: CGFloat
            let b: CGFloat
            if isHeader {
                r = 0.12
                g = 0.15
                b = 0.22
            } else {
                let logical = (row - stickyTop) + scrollOffset
                r = CGFloat((logical * 7 + 19) % 251) / 255.0
                g = CGFloat((logical * 13 + 73) % 251) / 255.0
                b = CGFloat((logical * 29 + 41) % 251) / 255.0
            }
            ctx.setFillColor(CGColor(colorSpace: cs, components: [r, g, b, 1.0])!)
            // row 0 = top visual row
            ctx.fill(CGRect(x: 0, y: height - 1 - row, width: width, height: 1))
        }
        return ctx.makeImage()!
    }

    private func makeStripedHorizontalFrame(
        width: Int,
        height: Int,
        stickyLeft: Int,
        scrollOffset: Int
    ) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for col in 0..<width {
            let isSticky = col < stickyLeft
            let r: CGFloat
            let g: CGFloat
            let b: CGFloat
            if isSticky {
                r = 0.14
                g = 0.16
                b = 0.24
            } else {
                let logical = (col - stickyLeft) + scrollOffset
                r = CGFloat((logical * 11 + 31) % 251) / 255.0
                g = CGFloat((logical * 17 + 59) % 251) / 255.0
                b = CGFloat((logical * 23 + 97) % 251) / 255.0
            }
            ctx.setFillColor(CGColor(colorSpace: cs, components: [r, g, b, 1.0])!)
            ctx.fill(CGRect(x: col, y: 0, width: 1, height: height))
        }
        return ctx.makeImage()!
    }

    private func makeGradientFrame(width: Int, height: Int, seed: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let bpr = width * 4
        var bytes = [UInt8](repeating: 255, count: bpr * height)
        for y in 0..<height {
            for x in 0..<width {
                let idx = y * bpr + x * 4
                bytes[idx] = UInt8((x * 3 + seed * 37) & 0xFF)
                bytes[idx + 1] = UInt8((y * 5 + seed * 53) & 0xFF)
                bytes[idx + 2] = UInt8(((x ^ y) * 7 + seed * 19) & 0xFF)
                bytes[idx + 3] = 255
            }
        }
        let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func pixelRGB(_ image: CGImage, x: Int, yTop: Int) -> (UInt8, UInt8, UInt8) {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &px,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(
            image,
            in: CGRect(x: -x, y: -(image.height - 1 - yTop), width: image.width, height: image.height)
        )
        return (px[0], px[1], px[2])
    }

    // MARK: - 1. Recording Configuration & Hardware VideoToolbox Plan

    func testRecorderConfigCodecAndAssetWriterPlan() {
        let cfgH264 = RecorderConfig(
            width: 1921, // odd dimension should validate to even
            height: 1081,
            fps: 60,
            codec: "h264",
            captureSystemAudio: true,
            captureMic: true,
            target: .region(CGRect(x: 100, y: 80, width: 1280, height: 720), displayID: 1),
            replayWindow: .sec120
        )
        let validated = cfgH264.validated()
        XCTAssertEqual(validated.width % 2, 0)
        XCTAssertEqual(validated.height % 2, 0)
        XCTAssertEqual(validated.resolvedCodec, .h264)
        XCTAssertEqual(validated.resolvedCodec.avCodecType, .h264)
        XCTAssertEqual(validated.replayWindow, .sec120)

        let coordinator = ScreenRecorderCoordinator()
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-plan-\(UUID().uuidString).mp4")
        let plan = coordinator.makeAssetWriterPlan(config: cfgH264, outputURL: outURL)
        XCTAssertEqual(plan.videoCodec, .h264)
        XCTAssertEqual(plan.width, 1920)
        XCTAssertEqual(plan.height, 1080)
        XCTAssertTrue(plan.hasSystemAudioTrack)
        XCTAssertTrue(plan.hasMicrophoneTrack)
        XCTAssertGreaterThan(plan.bitrateBps, 1_000_000)

        let cfgHEVC = RecorderConfig(
            width: 2560,
            height: 1440,
            fps: 30,
            codec: "hevc",
            captureSystemAudio: false,
            captureMic: false,
            target: .window(windowID: 42),
            replayWindow: .sec30
        )
        let hevcPlan = coordinator.makeAssetWriterPlan(config: cfgHEVC, outputURL: outURL)
        XCTAssertEqual(hevcPlan.videoCodec, .hevc)
        XCTAssertEqual(hevcPlan.videoCodec.avCodecType, .hevc)
        XCTAssertFalse(hevcPlan.hasSystemAudioTrack)
        XCTAssertFalse(hevcPlan.hasMicrophoneTrack)
        XCTAssertEqual(cfgHEVC.videoCompressionSettings()[AVVideoCodecKey] as? String, AVVideoCodecType.hevc.rawValue)
    }

    func testStreamConfigurationAppliesTargetAndAudioFlags() {
        let coordinator = ScreenRecorderCoordinator()
        let region = CGRect(x: 50, y: 60, width: 800, height: 600)
        let cfg = RecorderConfig(
            width: 1600,
            height: 1200,
            fps: 60,
            codec: "h264",
            captureSystemAudio: true,
            captureMic: true,
            target: .region(region, displayID: 1),
            replayWindow: .sec60,
            showCursor: true
        )
        let scCfg = coordinator.buildStreamConfiguration(for: cfg)
        XCTAssertEqual(scCfg.width, 1600)
        XCTAssertEqual(scCfg.height, 1200)
        XCTAssertEqual(scCfg.minimumFrameInterval, CMTime(value: 1, timescale: 60))
        XCTAssertTrue(scCfg.capturesAudio)
        XCTAssertTrue(scCfg.showsCursor)
        XCTAssertEqual(scCfg.sourceRect, region)
    }

    func testCoordinatorPauseResumeAndReplayWindow() {
        let coordinator = ScreenRecorderCoordinator()
        coordinator.setReplayWindow(.sec30)
        XCTAssertEqual(coordinator.replayWindow(), .sec30)
        XCTAssertEqual(coordinator.status().replayWindowSec, 30)
        XCTAssertFalse(coordinator.status().isPaused)

        coordinator.setReplayWindow(.sec120)
        XCTAssertEqual(coordinator.replayWindow(), .sec120)
        XCTAssertEqual(coordinator.status().replayWindowSec, 120)

        // Pausing while not recording must be a safe no-op
        coordinator.pause()
        XCTAssertFalse(coordinator.status().isPaused)
        XCTAssertEqual(coordinator.elapsedSeconds(), 0)
    }

    // MARK: - 2. Rolling Replay Buffer Bounds & Retroactive MP4/Frame Save

    func testRollingReplayBufferWindowAndFrameBounds() {
        XCTAssertEqual(RollingReplayWindow.sec30.seconds, 30)
        XCTAssertEqual(RollingReplayWindow.sec60.seconds, 60)
        XCTAssertEqual(RollingReplayWindow.sec120.seconds, 120)

        let ring = RollingReplayBuffer(window: .sec30, maxBytes: 10_000, maxFrames: 5)
        for i in 0..<10 {
            ring.push(ReplayFrameSlot(timestampSec: Double(i) * 4.0, byteCount: 500, isAnomaly: i == 7, note: i == 7 ? "Spike" : ""))
        }
        let frames = ring.snapshotFrames()
        XCTAssertLessThanOrEqual(frames.count, 5)
        XCTAssertLessThanOrEqual(ring.currentBytes(), 10_000)
        XCTAssertEqual(ring.anomalyBookmarks().count, 1)

        // Retroactive slice of last 10 seconds
        let recent = ring.retroactiveSlice(lastSeconds: 10.0)
        XCTAssertFalse(recent.isEmpty)
        let latest = frames.last!.timestampSec
        for f in recent {
            XCTAssertGreaterThanOrEqual(f.timestampSec, latest - 10.0)
        }
    }

    func testRollingReplayBufferSavesRetroactiveMP4AndFrameSequence() async throws {
        let ring = RollingReplayBuffer(window: .sec30, maxBytes: 8 * 1024 * 1024, maxFrames: 300)
        let f1 = makeGradientFrame(width: 160, height: 120, seed: 1)
        let f2 = makeGradientFrame(width: 160, height: 120, seed: 2)
        let f3 = makeGradientFrame(width: 160, height: 120, seed: 3)

        XCTAssertTrue(ring.push(image: f1, timestampSec: 1.0, isAnomaly: false, note: ""))
        XCTAssertTrue(ring.push(image: f2, timestampSec: 1.5, isAnomaly: true, note: "Click"))
        XCTAssertTrue(ring.push(image: f3, timestampSec: 2.0, isAnomaly: false, note: ""))
        XCTAssertEqual(ring.frameCount(), 3)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-replay-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Save frame sequence (latest=2.0, lastSeconds=0.8 -> cutoff=1.2 -> 1.5 and 2.0)
        let frameDir = tmpDir.appendingPathComponent("frames", isDirectory: true)
        let exportedFrames = try ring.saveRetroactiveFrames(lastSeconds: 0.8, to: frameDir)
        XCTAssertEqual(exportedFrames.count, 2) // 1.5 and 2.0
        for url in exportedFrames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }

        // Save real hardware-encoded MP4 via AVAssetWriter
        let mp4URL = tmpDir.appendingPathComponent("replay.mp4")
        let result = try await ring.saveRetroactiveReplay(
            lastSeconds: 5.0,
            to: mp4URL,
            fps: 10,
            width: 160,
            height: 120,
            codec: .h264
        )
        XCTAssertEqual(result.fileURL, mp4URL)
        XCTAssertGreaterThan(result.byteCount, 0)
        XCTAssertGreaterThan(result.durationSec, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4URL.path))

        let asset = AVURLAsset(url: mp4URL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
    }

    // MARK: - 3. Clip Timeline Split & Speed Multiplier

    func testClipTimelineSplitSpeedMuteAndRemove() throws {
        let base = ClipTimeline(sourceDurationSec: 20.0, initialLabel: "Recording")
        XCTAssertEqual(base.segments.count, 1)
        XCTAssertEqual(base.totalEffectiveDurationSec, 20.0, accuracy: 0.001)

        // Boundary split is ignored
        let unchanged = base.split(at: 0.05, minSegmentDurationSec: 0.25)
        XCTAssertEqual(unchanged.segments.count, 1)

        // Split into 3 segments: [0..5], [5..15], [15..20]
        let split1 = base.split(at: 5.0)
        let split2 = split1.split(at: 15.0)
        XCTAssertEqual(split2.segments.count, 3)
        XCTAssertEqual(split2.segments[0].startSec, 0.0, accuracy: 0.001)
        XCTAssertEqual(split2.segments[0].endSec, 5.0, accuracy: 0.001)
        XCTAssertEqual(split2.segments[1].startSec, 5.0, accuracy: 0.001)
        XCTAssertEqual(split2.segments[1].endSec, 15.0, accuracy: 0.001)
        XCTAssertEqual(split2.segments[2].startSec, 15.0, accuracy: 0.001)
        XCTAssertEqual(split2.segments[2].endSec, 20.0, accuracy: 0.001)

        // Set middle segment speed to 2.0x -> effective duration becomes 5 + 5 + 5 = 15s
        let middleId = split2.segments[1].id
        let sped = split2.setSpeed(2.0, forSegmentId: middleId)
        XCTAssertEqual(sped.totalEffectiveDurationSec, 15.0, accuracy: 0.001)
        XCTAssertEqual(sped.remapSourceTimeToEffective(15.0), 10.0, accuracy: 0.001)

        // Toggle mute
        let muted = sped.toggleMute(segmentId: middleId)
        XCTAssertTrue(muted.segments[1].isMuted)

        // Remove middle segment -> 2 segments left, effective duration = 10s
        let removed = muted.removeSegment(id: middleId)
        XCTAssertEqual(removed.segments.count, 2)
        XCTAssertEqual(removed.totalEffectiveDurationSec, 10.0, accuracy: 0.001)

        // Removing the last remaining segment is rejected safely
        let oneSeg = base.removeSegment(id: base.segments[0].id)
        XCTAssertEqual(oneSeg.segments.count, 1)
    }

    // MARK: - 4. Cursor Auto-Zoom Keyframes (Out-of-Order & Clip Clamping)

    func testCursorTelemetryAutoZoomSortingAndClamping() {
        let log = CursorTelemetryLog()
        // Record out of chronological order + close duplicate clicks
        log.recordClick(timestampSec: 10.0, normX: 0.85, normY: 0.72)
        log.recordClick(timestampSec: 1.0, normX: 0.2, normY: 0.3)
        log.recordClick(timestampSec: 1.4, normX: 0.22, normY: 0.31)
        log.record(CursorSample(timestampSec: 3.0, normX: 0.5, normY: 0.5, isClick: false))
        XCTAssertEqual(log.count(), 4)

        let kfs = log.generateAutoZoomKeyframes(
            minSpacingSec: 2.5,
            zoomFactor: 1.8,
            defaultDurationSec: 2.5,
            clipDurationSec: 11.0
        )
        XCTAssertEqual(kfs.count, 2)
        XCTAssertEqual(kfs[0].startSec, 0.85, accuracy: 0.001)
        XCTAssertEqual(kfs[1].startSec, 9.85, accuracy: 0.001)
        // Second keyframe duration clamped so start + duration <= 11.0
        XCTAssertLessThanOrEqual(kfs[1].startSec + kfs[1].durationSec, 11.001)
        XCTAssertEqual(kfs[1].zoomFactor, 1.8, accuracy: 0.001)

        log.clear()
        XCTAssertEqual(log.count(), 0)
    }

    // MARK: - 5. Dynamic 9:16 Reframing

    func testDynamicReframer9x16AndTrack() {
        let left = DynamicReframer.vertical9x16(sourceWidth: 1920, sourceHeight: 1080, focusX: 0.0, focusY: 0.5)
        XCTAssertEqual(left.x, 0)
        XCTAssertEqual(left.height, 1080)
        XCTAssertEqual(left.width % 2, 0)
        XCTAssertEqual(left.height % 2, 0)

        let right = DynamicReframer.vertical9x16(sourceWidth: 1920, sourceHeight: 1080, focusX: 1.0, focusY: 0.5)
        XCTAssertEqual(right.x + right.width, 1920)

        let kfs = [
            AutoZoomKeyframe(startSec: 0, focusX: 0.1, focusY: 0.5),
            AutoZoomKeyframe(startSec: 3, focusX: 0.9, focusY: 0.5),
        ]
        let track = DynamicReframer.reframeTrack(sourceWidth: 1920, sourceHeight: 1080, targetAspect: 9.0 / 16.0, keyframes: kfs)
        XCTAssertEqual(track.count, 2)
        XCTAssertLessThan(track[0].x, track[1].x)
    }

    // MARK: - 6. Smart GIF Encoder Target Size Presets

    func testSmartGifPresetsAndBudgeting() {
        XCTAssertEqual(GifPreset.slack.maxBytes, 8 * 1024 * 1024)
        XCTAssertEqual(GifPreset.github.maxBytes, 10 * 1024 * 1024)
        XCTAssertEqual(GifPreset.discord.maxBytes, 25 * 1024 * 1024)

        let f1 = makeGradientFrame(width: 240, height: 160, seed: 1)
        let f2 = makeGradientFrame(width: 240, height: 160, seed: 2)
        let f3 = makeGradientFrame(width: 240, height: 160, seed: 3)

        // Duplicate consecutive frames should coalesce cleanly
        let result = SmartGifEncoder.encode(frames: [f1, f1, f2, f2, f3], preset: .slack, fps: 10)
        XCTAssertNotNil(result)
        guard let res = result else { return }
        XCTAssertTrue(res.fitsBudget)
        XCTAssertLessThanOrEqual(res.byteCount, GifPreset.slack.maxBytes)
        XCTAssertEqual(res.frameCount, 3) // coalesced duplicates
        let sig = String(decoding: res.data.prefix(6), as: UTF8.self)
        XCTAssertTrue(sig == "GIF89a" || sig == "GIF87a")
    }

    // MARK: - 7. SRT Caption Generation, Formatting & Round-Trip Parsing

    func testSrtCaptionFormatAndRoundTrip() throws {
        XCTAssertEqual(SrtCaptionGenerator.formatTimestamp(0), "00:00:00,000")
        XCTAssertEqual(SrtCaptionGenerator.formatTimestamp(3661.245), "01:01:01,245")

        let steps = [
            SopStep(number: 1, timestampSec: 1.5, instruction: "Click Export", appName: "FerroCapture"),
            SopStep(number: 2, timestampSec: 4.0, instruction: "Choose GitHub GIF preset", appName: "FerroCapture"),
        ]
        let cues = SrtCaptionGenerator.buildCues(from: steps, defaultCueDurationSec: 2.5)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].endSec, 4.0, accuracy: 0.001)

        let srt = SrtCaptionGenerator.formatSrt(cues: cues)
        XCTAssertTrue(srt.contains("00:00:01,500 --> 00:00:04,000"))
        XCTAssertTrue(srt.contains("Click Export"))

        let parsed = SrtCaptionGenerator.parseSrt(srt)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].text, "Click Export")
        XCTAssertEqual(parsed[1].startSec, 4.0, accuracy: 0.001)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-captions-\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try SrtCaptionGenerator.exportSrt(cues: cues, to: tmp)
        let readBack = try String(contentsOf: tmp, encoding: .utf8)
        XCTAssertEqual(readBack, srt)
    }

    // MARK: - 8. SOP Markdown & Timestamped Step Export

    func testSopMarkdownAndFileExport() throws {
        let kfs = [
            AutoZoomKeyframe(startSec: 2.0, durationSec: 2.0, zoomFactor: 1.6, focusX: 0.25, focusY: 0.5),
            AutoZoomKeyframe(startSec: 65.0, durationSec: 2.0, zoomFactor: 2.0, focusX: 0.75, focusY: 0.3),
        ]
        let steps = SopGuideGenerator.steps(from: kfs, appName: "Xcode")
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].number, 1)
        XCTAssertEqual(steps[1].timestampSec, 65.0, accuracy: 0.001)

        let md = SopGuideGenerator.buildMarkdown(title: "Deploy Checklist", steps: steps, appName: "Xcode", includeChecklist: true)
        XCTAssertTrue(md.contains("# Deploy Checklist"))
        XCTAssertTrue(md.contains("- [ ]"))
        XCTAssertTrue(md.contains("[01:05]"))

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-sop-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try SopGuideGenerator.exportMarkdown(title: "Deploy Checklist", steps: steps, appName: "Xcode", to: tmp)
        let content = try String(contentsOf: tmp, encoding: .utf8)
        XCTAssertEqual(content, md)
    }

    // MARK: - 9. Scroll Stitch Engine (Vertical & Horizontal + Sticky Header Dedup)

    func testScrollStitchVerticalAndHorizontalDeduplication() throws {
        // Vertical: 12px sticky header, 68px body; frame 2 scrolled down by 24px (overlap = 44px)
        let v1 = makeStripedVerticalFrame(width: 100, height: 80, stickyTop: 12, scrollOffset: 0)
        let v2 = makeStripedVerticalFrame(width: 100, height: 80, stickyTop: 12, scrollOffset: 24)
        let vRes = try XCTUnwrap(ScrollStitchEngine.stitch(frames: [v1, v2], options: StitchOptions(direction: .vertical)))
        XCTAssertEqual(vRes.direction, .vertical)
        XCTAssertEqual(vRes.stickyHeaderRowsRemoved, 12)
        XCTAssertEqual(vRes.overlapRowsRemoved, 44)
        XCTAssertEqual(vRes.image.height, 104) // 80 + (80 - 12 - 44)
        XCTAssertEqual(vRes.frameCount, 2)

        // Check pixel continuity at top (sticky header) and bottom (new scrolled content)
        let topPx = pixelRGB(vRes.image, x: 10, yTop: 2)
        let origTopPx = pixelRGB(v1, x: 10, yTop: 2)
        XCTAssertEqual(topPx.0, origTopPx.0)
        XCTAssertEqual(topPx.1, origTopPx.1)

        // Horizontal: 10px sticky sidebar, 70px body; frame 2 scrolled right by 20px (overlap = 50px)
        let h1 = makeStripedHorizontalFrame(width: 80, height: 60, stickyLeft: 10, scrollOffset: 0)
        let h2 = makeStripedHorizontalFrame(width: 80, height: 60, stickyLeft: 10, scrollOffset: 20)
        let hRes = try XCTUnwrap(ScrollStitchEngine.stitchHorizontal(frames: [h1, h2]))
        XCTAssertEqual(hRes.direction, .horizontal)
        XCTAssertEqual(hRes.stickyBandRemoved, 10)
        XCTAssertEqual(hRes.overlapRemoved, 50)
        XCTAssertEqual(hRes.image.width, 100) // 80 + (80 - 10 - 50)
        XCTAssertEqual(hRes.image.height, 60)
    }
}
