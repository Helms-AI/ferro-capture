import AVFoundation
import CoreGraphics
import Foundation
import os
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

    // MARK: - 10. Real AVAsset VideoExporter (Split, Speed, 9:16 Crop, Smart GIF)

    private func makeTestVideoURL(durationSec: Double = 2.0, width: Int = 320, height: Int = 180, fps: Int = 10) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-src-\(UUID().uuidString).mp4")
        let ring = RollingReplayBuffer(window: .sec30, maxBytes: 16 * 1024 * 1024, maxFrames: 200)
        let totalFrames = max(2, Int((durationSec * Double(fps)).rounded()))
        for i in 0..<totalFrames {
            let img = makeGradientFrame(width: width, height: height, seed: i + 1)
            ring.push(image: img, timestampSec: Double(i) / Double(fps), compressionQuality: 0.85)
        }
        _ = try await ring.saveRetroactiveReplay(
            lastSeconds: durationSec + 2.0,
            to: url,
            fps: fps,
            width: width,
            height: height,
            codec: .h264
        )
        return url
    }

    private func makeTestAudioFileWithSilence(
        sampleRate: Double = 44_100,
        tone1Sec: Double = 1.0,
        silenceSec: Double = 1.2,
        tone2Sec: Double = 1.0
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-audio-\(UUID().uuidString).caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        let totalFrames = Int((tone1Sec + silenceSec + tone2Sec) * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames))!
        buffer.frameLength = AVAudioFrameCount(totalFrames)
        let ch = buffer.floatChannelData![0]

        let tone1End = Int(tone1Sec * sampleRate)
        let silenceEnd = Int((tone1Sec + silenceSec) * sampleRate)
        for i in 0..<totalFrames {
            if i < tone1End || i >= silenceEnd {
                ch[i] = 0.35 * sin(Float(2.0 * Double.pi * 440.0 * Double(i) / sampleRate))
            } else {
                ch[i] = 0.0
            }
        }
        try file.write(from: buffer)
        return url
    }

    func testVideoExporterMp4SpeedCropAndSmartGif() async throws {
        let srcURL = try await makeTestVideoURL(durationSec: 2.0, width: 320, height: 180, fps: 10)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let base = ClipTimeline(sourceDurationSec: 2.0)
        let split = base.split(at: 1.0)
        let sped = split.setSpeed(2.0, forSegmentId: split.segments[1].id) // effective = 1.0 + 0.5 = 1.5s

        // 1. Export MP4 H.264 with speed multiplier + 9:16 crop
        let outMP4 = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-exp-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outMP4) }

        let crop = DynamicReframer.vertical9x16(sourceWidth: 320, sourceHeight: 180, focusX: 0.5, focusY: 0.5)
        let cropRect = CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)

        let mp4Res = try await VideoExporter.export(
            sourceURL: srcURL,
            to: outMP4,
            timeline: sped,
            format: .mp4H264,
            sizeTarget: nil,
            reframeCrop: cropRect
        )
        XCTAssertEqual(mp4Res.format, .mp4H264)
        XCTAssertGreaterThan(mp4Res.byteCount, 0)
        XCTAssertEqual(mp4Res.durationSec, 1.5, accuracy: 0.35)
        XCTAssertEqual(mp4Res.width, crop.width)
        XCTAssertEqual(mp4Res.height, crop.height)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outMP4.path))

        // 2. Export real frame-extracted Smart GIF honoring Slack budget
        let outGIF = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-exp-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: outGIF) }

        let gifRes = try await VideoExporter.export(
            sourceURL: srcURL,
            to: outGIF,
            timeline: sped,
            format: .smartGif,
            sizeTarget: .slack,
            reframeCrop: nil,
            gifFPS: 5
        )
        XCTAssertEqual(gifRes.format, .smartGif)
        XCTAssertTrue(gifRes.fitsBudget)
        XCTAssertGreaterThan(gifRes.byteCount, 0)
        XCTAssertLessThanOrEqual(gifRes.byteCount, Int64(GifPreset.slack.maxBytes))
        XCTAssertGreaterThan(gifRes.frameCount ?? 0, 2)
        let gifData = try Data(contentsOf: outGIF)
        let sig = String(decoding: gifData.prefix(6), as: UTF8.self)
        XCTAssertTrue(sig == "GIF89a" || sig == "GIF87a")
    }

    // MARK: - 11. Real AVAssetReader PCM Silence Detector

    func testSilenceDetectorFindsKnownGapAndHandlesVideoOnly() async throws {
        // Real synthesized audio with 1.0s tone, 1.2s silence, 1.0s tone
        let audioURL = try makeTestAudioFileWithSilence(tone1Sec: 1.0, silenceSec: 1.2, tone2Sec: 1.0)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let res = try await SilenceDetector.detectAndTrim(
            sourceURL: audioURL,
            thresholdDb: -42,
            minSilenceSec: 0.6
        )
        XCTAssertEqual(res.intervalCount, 1)
        XCTAssertGreaterThan(res.removedSeconds, 0.8)
        XCTAssertLessThan(res.removedSeconds, 1.35)
        XCTAssertEqual(res.timeline.segments.count, 2)
        XCTAssertLessThan(res.timeline.totalEffectiveDurationSec, res.sourceDurationSec - 0.8)

        // Video-only file with no audio track returns 0 intervals cleanly
        let videoOnlyURL = try await makeTestVideoURL(durationSec: 1.0, width: 160, height: 120, fps: 10)
        defer { try? FileManager.default.removeItem(at: videoOnlyURL) }

        let silentRes = try await SilenceDetector.detectAndTrim(sourceURL: videoOnlyURL)
        XCTAssertEqual(silentRes.intervalCount, 0)
        XCTAssertEqual(silentRes.removedSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(silentRes.timeline.segments.count, 1)
    }

    // MARK: - 12. Replay Monitoring Lifecycle State

    func testReplayMonitoringStartsFalseAndStopIsIdempotent() async {
        let coordinator = ScreenRecorderCoordinator()
        XCTAssertFalse(coordinator.isReplayMonitoring())
        await coordinator.stopReplayMonitoring()
        XCTAssertFalse(coordinator.isReplayMonitoring())
    }

    // MARK: - 13. Incremental ScrollStitchSession

    func testScrollStitchSessionDedupAndFinish() throws {
        let session = ScrollStitchSession(options: StitchOptions(direction: .vertical))
        XCTAssertEqual(session.frameCount, 0)
        XCTAssertNil(session.finish())

        let f1 = makeStripedVerticalFrame(width: 100, height: 80, stickyTop: 12, scrollOffset: 0)
        let f2 = makeStripedVerticalFrame(width: 100, height: 80, stickyTop: 12, scrollOffset: 24)

        XCTAssertTrue(session.appendFrame(f1))
        XCTAssertFalse(session.appendFrame(f1)) // identical duplicate rejected
        XCTAssertTrue(session.appendFrame(f2))
        XCTAssertEqual(session.frameCount, 2)

        let stitched = try XCTUnwrap(session.finish())
        XCTAssertEqual(stitched.stickyHeaderRowsRemoved, 12)
        XCTAssertEqual(stitched.overlapRowsRemoved, 44)
        XCTAssertEqual(stitched.image.height, 104)

        session.reset()
        XCTAssertEqual(session.frameCount, 0)
        XCTAssertNil(session.latestFrame())
    }

    // MARK: - 14. CursorTelemetryRecorder Normalization & Safe Headless Lifecycle

    func testCursorTelemetryRecorderNormalizationAndLifecycle() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // AppKit origin is bottom-left; top-left in normalized coords is (0, 0)
        let topLeft = CursorTelemetryRecorder.normalizeScreenPoint(CGPoint(x: 0, y: 900), in: bounds)
        XCTAssertEqual(topLeft.normX, 0.0, accuracy: 0.001)
        XCTAssertEqual(topLeft.normY, 0.0, accuracy: 0.001)

        let bottomRight = CursorTelemetryRecorder.normalizeScreenPoint(CGPoint(x: 1440, y: 0), in: bounds)
        XCTAssertEqual(bottomRight.normX, 1.0, accuracy: 0.001)
        XCTAssertEqual(bottomRight.normY, 1.0, accuracy: 0.001)

        let center = CursorTelemetryRecorder.normalizeScreenPoint(CGPoint(x: 720, y: 450), in: bounds)
        XCTAssertEqual(center.normX, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.normY, 0.5, accuracy: 0.001)

        // Out-of-bounds clamped strictly to [0, 1]
        let clamped = CursorTelemetryRecorder.normalizeScreenPoint(CGPoint(x: -50, y: 1200), in: bounds)
        XCTAssertEqual(clamped.normX, 0.0, accuracy: 0.001)
        XCTAssertEqual(clamped.normY, 0.0, accuracy: 0.001)

        // Synthetic event ingestion feeds telemetry log & callback safely in headless mode
        let log = CursorTelemetryLog()
        let recorder = CursorTelemetryRecorder(telemetryLog: log)
        let received = OSAllocatedUnfairLock(initialState: [CursorEvent]())
        recorder.setEventHandler { event in
            received.withLock { $0.append(event) }
        }
        recorder.start(referenceDate: Date().addingTimeInterval(-1.0))
        XCTAssertTrue(recorder.isRunning())
        recorder.recordSynthetic(
            kind: .click,
            screenPoint: CGPoint(x: 360, y: 675),
            bounds: bounds,
            timestampSec: 0.75
        )
        recorder.recordSynthetic(
            kind: .keystroke,
            screenPoint: CGPoint(x: 360, y: 675),
            bounds: bounds,
            keyLabel: "⌘⇧4",
            modifiers: ["⌘", "⇧"],
            timestampSec: 1.25
        )
        let events = recorder.stop()
        XCTAssertFalse(recorder.isRunning())
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].kind, .click)
        XCTAssertEqual(events[0].normX, 0.25, accuracy: 0.001)
        XCTAssertEqual(events[0].normY, 0.25, accuracy: 0.001)
        XCTAssertEqual(events[1].kind, .keystroke)
        XCTAssertEqual(events[1].keyLabel, "⌘⇧4")
        XCTAssertEqual(log.count(), 1) // click recorded into CursorTelemetryLog
        XCTAssertEqual(received.withLock { $0.count }, 2)
    }

    // MARK: - 15. Auto-Zoom & Cursor Smoothing in VideoExporter

    func testVideoExporterAppliesAutoZoomKeyframesAndSmoothing() async throws {
        let srcURL = try await makeTestVideoURL(durationSec: 2.0, width: 320, height: 180, fps: 10)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-zoom-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let keyframes = [
            AutoZoomKeyframe(startSec: 0.3, durationSec: 1.2, zoomFactor: 1.8, focusX: 0.75, focusY: 0.35),
        ]
        let res = try await VideoExporter.export(
            sourceURL: srcURL,
            to: outURL,
            timeline: ClipTimeline(sourceDurationSec: 2.0),
            format: .mp4H264,
            sizeTarget: nil,
            reframeCrop: nil,
            autoZoomKeyframes: keyframes,
            cursorSmoothing: 0.65
        )
        XCTAssertEqual(res.format, .mp4H264)
        XCTAssertEqual(res.width, 320)
        XCTAssertEqual(res.height, 180)
        XCTAssertGreaterThan(res.byteCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))

        let asset = AVURLAsset(url: outURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
    }

    // MARK: - 16. Real AVAssetReader AudioWaveformExtractor

    func testAudioWaveformExtractorOnToneSilenceToneAndVideoOnly() async throws {
        let audioURL = try makeTestAudioFileWithSilence(tone1Sec: 1.0, silenceSec: 1.2, tone2Sec: 1.0)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let peaks = await AudioWaveformExtractor.extractPeaks(from: audioURL, bucketCount: 32)
        XCTAssertEqual(peaks.count, 32)
        let maxPeak = peaks.max() ?? 0
        XCTAssertGreaterThan(maxPeak, 0.5)
        XCTAssertLessThanOrEqual(maxPeak, 1.001)
        // First tone buckets (~0..8) and final tone buckets (~24..31) must be significantly louder than middle silence (~12..19)
        let toneMean = (peaks[2] + peaks[4] + peaks[27] + peaks[29]) / 4.0
        let silenceMean = (peaks[13] + peaks[14] + peaks[15] + peaks[16]) / 4.0
        XCTAssertGreaterThan(toneMean, 0.4)
        XCTAssertLessThan(silenceMean, 0.05)

        // Video-only file returns empty peaks cleanly
        let videoOnlyURL = try await makeTestVideoURL(durationSec: 1.0, width: 160, height: 120, fps: 10)
        defer { try? FileManager.default.removeItem(at: videoOnlyURL) }

        let emptyPeaks = await AudioWaveformExtractor.extractPeaks(from: videoOnlyURL, bucketCount: 48)
        XCTAssertTrue(emptyPeaks.isEmpty)
    }

    // MARK: - 17. OnDeviceCaptionRecognizer Empty & Telemetry Fallback

    func testOnDeviceCaptionRecognizerEmptyAndTelemetryFallback() async throws {
        let videoOnlyURL = try await makeTestVideoURL(durationSec: 1.5, width: 160, height: 120, fps: 10)
        defer { try? FileManager.default.removeItem(at: videoOnlyURL) }

        // Empty telemetry + video-only returns empty array cleanly (no hardcoded demo strings)
        let emptyCues = await OnDeviceCaptionRecognizer.transcribe(sourceURL: videoOnlyURL, telemetryFallback: [])
        XCTAssertTrue(emptyCues.isEmpty)

        // Real CursorEvent telemetry derives real timestamped cues
        let telemetry: [CursorEvent] = [
            CursorEvent(kind: .click, timestampSec: 0.8, normX: 0.3, normY: 0.4),
            CursorEvent(kind: .keystroke, timestampSec: 2.1, normX: 0.3, normY: 0.4, keyLabel: "⌘E", modifiers: ["⌘"]),
        ]
        let cues = await OnDeviceCaptionRecognizer.transcribe(sourceURL: videoOnlyURL, telemetryFallback: telemetry)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].startSec, 0.8, accuracy: 0.001)
        XCTAssertTrue(cues[0].text.contains("30%"))
        XCTAssertTrue(cues[1].text.contains("⌘E"))
        let joined = cues.map(\.text).joined(separator: " ")
        XCTAssertFalse(joined.contains("Google Drive"))
        XCTAssertFalse(joined.contains("OAuth 2.0 PKCE"))
    }

    // MARK: - 18. ProRes 422 Codec & Separate Audio Tracks

    func testProRes422CodecSettingsAndMovContainerPlan() async throws {
        XCTAssertEqual(VideoCodec.from(raw: "ProRes 422"), .proRes422)
        XCTAssertEqual(VideoCodec.from(raw: "prores422"), .proRes422)
        XCTAssertEqual(VideoCodec.from(raw: "apcn"), .proRes422)
        XCTAssertEqual(VideoCodec.proRes422.avCodecType, .proRes422)
        XCTAssertEqual(VideoCodec.proRes422.fileExtension, "mov")
        XCTAssertEqual(VideoCodec.proRes422.avFileType, .mov)
        XCTAssertEqual(VideoCodec.h264.fileExtension, "mp4")
        XCTAssertEqual(VideoCodec.hevc.avFileType, .mp4)

        let cfg = RecorderConfig(
            width: 1920,
            height: 1080,
            fps: 30,
            codec: "ProRes 422",
            captureSystemAudio: true,
            captureMic: true,
            separateAudioTracks: false
        )
        XCTAssertEqual(cfg.resolvedCodec, .proRes422)
        XCTAssertFalse(cfg.separateAudioTracks)
        let settings = cfg.videoCompressionSettings()
        XCTAssertEqual(settings[AVVideoCodecKey] as? String, AVVideoCodecType.proRes422.rawValue)
        XCTAssertNil(settings[AVVideoCompressionPropertiesKey], "ProRes 422 must omit inter-frame bitrate compression properties")

        let coordinator = ScreenRecorderCoordinator()
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-prores-plan-\(UUID().uuidString).mov")
        let planMerged = coordinator.makeAssetWriterPlan(config: cfg, outputURL: outURL)
        XCTAssertEqual(planMerged.videoCodec, .proRes422)
        XCTAssertTrue(planMerged.hasSystemAudioTrack)
        XCTAssertFalse(planMerged.hasMicrophoneTrack, "Disabling separateAudioTracks must omit separate mic track when system audio is active")
        XCTAssertFalse(planMerged.separateAudioTracks)

        var cfgSeparate = cfg
        cfgSeparate.separateAudioTracks = true
        let planSep = coordinator.makeAssetWriterPlan(config: cfgSeparate, outputURL: outURL)
        XCTAssertTrue(planSep.hasSystemAudioTrack)
        XCTAssertTrue(planSep.hasMicrophoneTrack)
        XCTAssertTrue(planSep.separateAudioTracks)

        var cfgMicOnly = cfg
        cfgMicOnly.captureSystemAudio = false
        let planMicOnly = coordinator.makeAssetWriterPlan(config: cfgMicOnly, outputURL: outURL)
        XCTAssertFalse(planMicOnly.hasSystemAudioTrack)
        XCTAssertTrue(planMicOnly.hasMicrophoneTrack, "Mic-only capture keeps its single audio track even when separateAudioTracks is false")

        // Real AVAssetWriter ProRes 422 .mov export
        let ring = RollingReplayBuffer(window: .sec30, maxBytes: 8 * 1024 * 1024, maxFrames: 60)
        XCTAssertTrue(ring.push(image: makeGradientFrame(width: 160, height: 120, seed: 11), timestampSec: 0.0))
        XCTAssertTrue(ring.push(image: makeGradientFrame(width: 160, height: 120, seed: 12), timestampSec: 0.5))
        let movURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-prores-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movURL) }

        let result = try await ring.saveRetroactiveReplay(
            lastSeconds: 5.0,
            to: movURL,
            fps: 10,
            width: 160,
            height: 120,
            codec: .proRes422
        )
        XCTAssertEqual(result.codec, VideoCodec.proRes422.rawValue)
        XCTAssertGreaterThan(result.byteCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movURL.path))
    }

    // MARK: - 19. DynamicReframer Normalized Crop (Non-4K Dimensions)

    func testDynamicReframerNormalizedCropForNon4KDimensions() {
        // 1920x1080 -> 9:16 portrait crop: 608x1080 (even)
        let fhdPx = DynamicReframer.vertical9x16(sourceWidth: 1920, sourceHeight: 1080, focusX: 0.5, focusY: 0.5)
        let fhdNorm = DynamicReframer.normalizedCrop(sourceWidth: 1920, sourceHeight: 1080, targetAspect: 9.0 / 16.0, focusX: 0.5, focusY: 0.5)
        XCTAssertEqual(fhdNorm.origin.x, Double(fhdPx.x) / 1920.0, accuracy: 0.0005)
        XCTAssertEqual(fhdNorm.origin.y, Double(fhdPx.y) / 1080.0, accuracy: 0.0005)
        XCTAssertEqual(fhdNorm.size.width, Double(fhdPx.width) / 1920.0, accuracy: 0.0005)
        XCTAssertEqual(fhdNorm.size.height, 1.0, accuracy: 0.0005)
        XCTAssertNotEqual(fhdNorm.size.width, 0.32, accuracy: 0.001, "Must compute exact 1080p normalized width (~0.3167), not hardcoded 0.32")

        // 1440x900 (16:10) -> 9:16 portrait crop: 506x900 (even)
        let wxgaPx = DynamicReframer.vertical9x16(sourceWidth: 1440, sourceHeight: 900, focusX: 0.75, focusY: 0.4)
        let wxgaNorm = DynamicReframer.normalizedCrop(sourceWidth: 1440, sourceHeight: 900, targetAspect: 9.0 / 16.0, focusX: 0.75, focusY: 0.4)
        XCTAssertEqual(wxgaNorm.origin.x, Double(wxgaPx.x) / 1440.0, accuracy: 0.0005)
        XCTAssertEqual(wxgaNorm.size.width, Double(wxgaPx.width) / 1440.0, accuracy: 0.0005)
        XCTAssertEqual(wxgaNorm.size.height, 1.0, accuracy: 0.0005)
        XCTAssertGreaterThanOrEqual(wxgaNorm.origin.x, 0.0)
        XCTAssertLessThanOrEqual(wxgaNorm.origin.x + wxgaNorm.size.width, 1.0001)

        // Clamped right-edge focus stays inside [0, 1]
        let edgeNorm = DynamicReframer.normalizedCrop(sourceWidth: 1440, sourceHeight: 900, targetAspect: 9.0 / 16.0, focusX: 1.0, focusY: 0.5)
        XCTAssertEqual(edgeNorm.origin.x + edgeNorm.size.width, 1.0, accuracy: 0.0005)
    }

    // MARK: - 20. Bitrate Targeting (GitHub 10 MB, Discord 25 MB, Original)

    func testVideoExporterBitrateTargetCalculation() {
        XCTAssertEqual(VideoExporter.maxBytes(forSizeTargetLabel: "GitHub ≤ 10 MB"), 10_000_000)
        XCTAssertEqual(VideoExporter.maxBytes(forSizeTargetLabel: "Discord ≤ 25 MB"), 25_000_000)
        XCTAssertNil(VideoExporter.maxBytes(forSizeTargetLabel: "Original Quality"))

        // Original Quality -> no bitrate cap
        XCTAssertNil(VideoExporter.targetVideoBitrateBps(maxBytes: nil, durationSec: 30.0))

        // 60s clip: GitHub (10 MB) must yield strictly lower bitrate than Discord (25 MB)
        let ghBps = VideoExporter.targetVideoBitrateBps(maxBytes: 10_000_000, durationSec: 60.0)
        let dcBps = VideoExporter.targetVideoBitrateBps(maxBytes: 25_000_000, durationSec: 60.0)
        XCTAssertNotNil(ghBps)
        XCTAssertNotNil(dcBps)
        guard let gh = ghBps, let dc = dcBps else { return }
        XCTAssertLessThan(gh, dc)
        // With 128 kbps audio + 10% container margin, 60s * (gh + 128_000) / 8 must fit under 10 MB
        let estimatedGhBytes = Double(gh + 128_000) * 60.0 / 8.0
        XCTAssertLessThanOrEqual(estimatedGhBytes, 10_000_000.0)
        let estimatedDcBytes = Double(dc + 128_000) * 60.0 / 8.0
        XCTAssertLessThanOrEqual(estimatedDcBytes, 25_000_000.0)

        // Very long duration still clamps to minimum floor >= 200 kbps
        let longClipBps = VideoExporter.targetVideoBitrateBps(maxBytes: 10_000_000, durationSec: 1200.0)
        XCTAssertEqual(longClipBps, 200_000)
    }

    // MARK: - 21. VideoExporter Motion Blur + Bitrate Size Target

    func testVideoExporterMotionBlurAndSizeTargetProducesPlayableMp4() async throws {
        let srcURL = try await makeTestVideoURL(durationSec: 2.0, width: 320, height: 180, fps: 10)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-mblur-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let cropNorm = DynamicReframer.normalizedCrop(sourceWidth: 320, sourceHeight: 180, targetAspect: 9.0 / 16.0, focusX: 0.5, focusY: 0.5)
        let res = try await VideoExporter.export(
            sourceURL: srcURL,
            to: outURL,
            timeline: ClipTimeline(sourceDurationSec: 2.0),
            format: .mp4H264,
            sizeTarget: .github,
            reframeCrop: cropNorm,
            autoZoomKeyframes: [
                AutoZoomKeyframe(startSec: 0.2, durationSec: 1.0, zoomFactor: 1.6, focusX: 0.6, focusY: 0.4),
            ],
            cursorSmoothing: 0.7,
            motionBlur: true,
            targetMaxBytes: 10_000_000
        )
        XCTAssertEqual(res.format, .mp4H264)
        XCTAssertGreaterThan(res.byteCount, 0)
        XCTAssertLessThanOrEqual(res.byteCount, 10_000_000)
        XCTAssertTrue(res.fitsBudget)
        XCTAssertEqual(res.durationSec, 2.0, accuracy: 0.4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))

        let asset = AVURLAsset(url: outURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
        let trackDuration = try await asset.load(.duration)
        XCTAssertGreaterThan(CMTimeGetSeconds(trackDuration), 1.4)
    }

    // MARK: - 22. Stage 1A: Per-Track Audio Waveforms & Export Playback Speed Multiplier

    private func makeDualTrackAudioMovieURL(
        durationSec: Double = 2.0,
        sampleRate: Double = 44_100
    ) async throws -> URL {
        let track1URL = try makeTestAudioFileWithSilence(sampleRate: sampleRate, tone1Sec: 1.0, silenceSec: 1.0, tone2Sec: 0.0)
        let track2URL = try makeTestAudioFileWithSilence(sampleRate: sampleRate, tone1Sec: 0.0, silenceSec: 1.0, tone2Sec: 1.0)
        defer {
            try? FileManager.default.removeItem(at: track1URL)
            try? FileManager.default.removeItem(at: track2URL)
        }

        let comp = AVMutableComposition()
        let a1 = AVURLAsset(url: track1URL)
        let a2 = AVURLAsset(url: track2URL)
        let t1 = try await a1.loadTracks(withMediaType: .audio)[0]
        let t2 = try await a2.loadTracks(withMediaType: .audio)[0]
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: durationSec, preferredTimescale: 600))

        let c1 = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: 1)!
        let c2 = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!
        try c1.insertTimeRange(range, of: t1, at: .zero)
        try c2.insertTimeRange(range, of: t2, at: .zero)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-dual-audio-\(UUID().uuidString).mov")
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "FerroCaptureTests", code: 1)
        }
        session.outputURL = outURL
        session.outputFileType = .mov
        // export(to:as:) crashes on macOS 15 when built with Xcode 26.3.
        await withCheckedContinuation { cont in
            session.exportAsynchronously { cont.resume() }
        }
        XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "")
        return outURL
    }

    func testAudioWaveformExtractorSeparateSystemAndMicTracks() async throws {
        // Dual-track file: system track loud in first half, mic track loud in second half
        let dualURL = try await makeDualTrackAudioMovieURL(durationSec: 2.0)
        defer { try? FileManager.default.removeItem(at: dualURL) }

        let tracks = await AudioWaveformExtractor.extractTrackPeaks(from: dualURL, bucketCount: 32)
        XCTAssertEqual(tracks.systemPeaks.count, 32)
        XCTAssertEqual(tracks.micPeaks.count, 32)

        let sysFirstHalf = tracks.systemPeaks[0..<12].reduce(0, +) / 12.0
        let sysSecondHalf = tracks.systemPeaks[20..<32].reduce(0, +) / 12.0
        XCTAssertGreaterThan(sysFirstHalf, 0.4)
        XCTAssertLessThan(sysSecondHalf, 0.08)

        let micFirstHalf = tracks.micPeaks[0..<12].reduce(0, +) / 12.0
        let micSecondHalf = tracks.micPeaks[20..<32].reduce(0, +) / 12.0
        XCTAssertLessThan(micFirstHalf, 0.08)
        XCTAssertGreaterThan(micSecondHalf, 0.4)

        // Single-track file populates systemPeaks and leaves micPeaks empty
        let singleURL = try makeTestAudioFileWithSilence(tone1Sec: 1.0, silenceSec: 0.5, tone2Sec: 0.5)
        defer { try? FileManager.default.removeItem(at: singleURL) }
        let singleTracks = await AudioWaveformExtractor.extractTrackPeaks(from: singleURL, bucketCount: 24)
        XCTAssertEqual(singleTracks.systemPeaks.count, 24)
        XCTAssertTrue(singleTracks.micPeaks.isEmpty)

        // Video-only file leaves both tracks empty
        let videoOnlyURL = try await makeTestVideoURL(durationSec: 1.0, width: 160, height: 120, fps: 10)
        defer { try? FileManager.default.removeItem(at: videoOnlyURL) }
        let noTracks = await AudioWaveformExtractor.extractTrackPeaks(from: videoOnlyURL, bucketCount: 24)
        XCTAssertTrue(noTracks.systemPeaks.isEmpty)
        XCTAssertTrue(noTracks.micPeaks.isEmpty)
    }

    func testVideoExporterAppliesPlaybackSpeedMultiplier() async throws {
        XCTAssertEqual(VideoExporter.parseSpeedMultiplier("0.5×"), 0.5, accuracy: 0.001)
        XCTAssertEqual(VideoExporter.parseSpeedMultiplier("1.0×"), 1.0, accuracy: 0.001)
        XCTAssertEqual(VideoExporter.parseSpeedMultiplier("1.5×"), 1.5, accuracy: 0.001)
        XCTAssertEqual(VideoExporter.parseSpeedMultiplier("2.0×"), 2.0, accuracy: 0.001)
        XCTAssertEqual(VideoExporter.parseSpeedMultiplier("invalid"), 1.0, accuracy: 0.001)

        let srcURL = try await makeTestVideoURL(durationSec: 2.0, width: 320, height: 180, fps: 10)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-speed-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let timeline = ClipTimeline(sourceDurationSec: 2.0)
        let res = try await VideoExporter.export(
            sourceURL: srcURL,
            to: outURL,
            timeline: timeline,
            format: .mp4H264,
            playbackSpeedMultiplier: 2.0
        )
        XCTAssertEqual(res.durationSec, 1.0, accuracy: 0.25)

        let asset = AVURLAsset(url: outURL)
        let cmDur = try await asset.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(cmDur), 1.0, accuracy: 0.25)
    }
}
