import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import Metal
import os
import Speech
import UniformTypeIdentifiers

// MARK: - Hardware Metal GPU Video Compositor

public final class MetalVideoCompositor: @unchecked Sendable {
    public static let shared = MetalVideoCompositor()

    private let lock = NSLock()
    private var initialized = false
    private var device: (any MTLDevice)?
    private var context: CIContext?

    private init() {}

    private func ensureInitialized() -> (device: (any MTLDevice)?, context: CIContext) {
        lock.lock()
        defer { lock.unlock() }
        if !initialized {
            let dev = MTLCreateSystemDefaultDevice()
            device = dev
            if let dev {
                context = CIContext(mtlDevice: dev, options: [.cacheIntermediates: false])
            } else {
                context = CIContext(options: [.cacheIntermediates: false])
            }
            initialized = true
        }
        return (device, context ?? CIContext(options: [.cacheIntermediates: false]))
    }

    public var isMetalActive: Bool {
        ensureInitialized().device != nil
    }

    public var deviceName: String {
        ensureInitialized().device?.name ?? "CPU CoreImage Fallback"
    }

    public func ciContext() -> CIContext {
        ensureInitialized().context
    }

    public func renderImage(_ image: CIImage, extent: CGRect) -> CGImage? {
        ensureInitialized().context.createCGImage(image, from: extent)
    }

    public func clearCaches() {
        lock.lock()
        let ctx = context
        lock.unlock()
        ctx?.clearCaches()
    }
}

// MARK: - Clip Splitting & Speed Multiplier Timeline

public struct ClipSegment: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var label: String
    public var startSec: Double
    public var endSec: Double
    public var trimStartOffsetSec: Double
    public var trimEndOffsetSec: Double
    public var speedMultiplier: Double
    public var isMuted: Bool

    public init(
        id: String = UUID().uuidString,
        label: String,
        startSec: Double,
        endSec: Double,
        trimStartOffsetSec: Double = 0.0,
        trimEndOffsetSec: Double = 0.0,
        speedMultiplier: Double = 1.0,
        isMuted: Bool = false
    ) {
        self.id = id
        self.label = label
        self.startSec = max(0, startSec)
        self.endSec = max(self.startSec, endSec)
        let rawDur = max(0, self.endSec - self.startSec)
        self.trimStartOffsetSec = min(rawDur, max(0, trimStartOffsetSec))
        self.trimEndOffsetSec = min(max(0, rawDur - self.trimStartOffsetSec), max(0, trimEndOffsetSec))
        self.speedMultiplier = min(8.0, max(0.25, speedMultiplier))
        self.isMuted = isMuted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? "Clip"
        self.startSec = max(0, try c.decode(Double.self, forKey: .startSec))
        self.endSec = max(self.startSec, try c.decode(Double.self, forKey: .endSec))
        let rawDur = max(0, self.endSec - self.startSec)
        let tStart = max(0, try c.decodeIfPresent(Double.self, forKey: .trimStartOffsetSec) ?? 0)
        let tEnd = max(0, try c.decodeIfPresent(Double.self, forKey: .trimEndOffsetSec) ?? 0)
        self.trimStartOffsetSec = min(rawDur, tStart)
        self.trimEndOffsetSec = min(max(0, rawDur - self.trimStartOffsetSec), tEnd)
        self.speedMultiplier = min(8.0, max(0.25, try c.decodeIfPresent(Double.self, forKey: .speedMultiplier) ?? 1.0))
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
    }

    public var trimmedStartSec: Double {
        min(endSec, startSec + max(0, trimStartOffsetSec))
    }

    public var trimmedEndSec: Double {
        max(trimmedStartSec, endSec - max(0, trimEndOffsetSec))
    }

    public var sourceDurationSec: Double {
        max(0, trimmedEndSec - trimmedStartSec)
    }

    public var effectiveDurationSec: Double {
        sourceDurationSec / max(0.25, speedMultiplier)
    }
}

public struct ClipTimeline: Codable, Sendable, Equatable {
    public let sourceDurationSec: Double
    public var segments: [ClipSegment]

    public init(sourceDurationSec: Double, initialLabel: String = "Main Clip") {
        let clamped = max(0, sourceDurationSec)
        self.sourceDurationSec = clamped
        self.segments = [
            ClipSegment(
                label: initialLabel,
                startSec: 0,
                endSec: clamped,
                speedMultiplier: 1.0,
                isMuted: false
            )
        ]
    }

    public init(sourceDurationSec: Double, segments: [ClipSegment]) {
        self.sourceDurationSec = max(0, sourceDurationSec)
        self.segments = segments
    }

    public var totalEffectiveDurationSec: Double {
        segments.reduce(0) { $0 + $1.effectiveDurationSec }
    }

    public func segment(at sourceTimeSec: Double) -> ClipSegment? {
        segments.first { sourceTimeSec >= $0.startSec && sourceTimeSec <= $0.endSec }
    }

    public func split(at sourceTimeSec: Double, minSegmentDurationSec: Double = 0.25) -> ClipTimeline {
        var next: [ClipSegment] = []
        next.reserveCapacity(segments.count + 1)
        var didSplit = false

        for seg in segments {
            if !didSplit && sourceTimeSec > seg.startSec + minSegmentDurationSec && sourceTimeSec < seg.endSec - minSegmentDurationSec {
                let left = ClipSegment(
                    id: seg.id,
                    label: seg.label,
                    startSec: seg.startSec,
                    endSec: sourceTimeSec,
                    speedMultiplier: seg.speedMultiplier,
                    isMuted: seg.isMuted
                )
                let right = ClipSegment(
                    label: "\(seg.label) (Part \(segments.count + 1))",
                    startSec: sourceTimeSec,
                    endSec: seg.endSec,
                    speedMultiplier: seg.speedMultiplier,
                    isMuted: seg.isMuted
                )
                next.append(left)
                next.append(right)
                didSplit = true
            } else {
                next.append(seg)
            }
        }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: next)
    }

    public func setSpeed(_ speedMultiplier: Double, forSegmentId id: String) -> ClipTimeline {
        let clamped = min(8.0, max(0.25, speedMultiplier))
        let updated = segments.map { seg -> ClipSegment in
            guard seg.id == id else { return seg }
            var copy = seg
            copy.speedMultiplier = clamped
            return copy
        }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: updated)
    }

    public func setSegmentSpeed(id: String, speed: Double) -> ClipTimeline {
        let clamped = min(4.0, max(0.25, speed))
        let updated = segments.map { seg -> ClipSegment in
            guard seg.id == id else { return seg }
            var copy = seg
            copy.speedMultiplier = clamped
            return copy
        }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: updated)
    }

    public func trimSegment(id: String, trimStartOffsetSec: Double, trimEndOffsetSec: Double) -> ClipTimeline {
        let updated = segments.map { seg -> ClipSegment in
            guard seg.id == id else { return seg }
            let rawDur = max(0, seg.endSec - seg.startSec)
            let safeStart = min(rawDur, max(0, trimStartOffsetSec))
            let safeEnd = min(max(0, rawDur - safeStart), max(0, trimEndOffsetSec))
            return ClipSegment(
                id: seg.id,
                label: seg.label,
                startSec: seg.startSec,
                endSec: seg.endSec,
                trimStartOffsetSec: safeStart,
                trimEndOffsetSec: safeEnd,
                speedMultiplier: seg.speedMultiplier,
                isMuted: seg.isMuted
            )
        }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: updated)
    }

    public func toggleMute(segmentId id: String) -> ClipTimeline {
        let updated = segments.map { seg -> ClipSegment in
            guard seg.id == id else { return seg }
            var copy = seg
            copy.isMuted.toggle()
            return copy
        }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: updated)
    }

    public func removeSegment(id: String) -> ClipTimeline {
        guard segments.count > 1 else { return self }
        let remaining = segments.filter { $0.id != id }
        guard !remaining.isEmpty else { return self }
        return ClipTimeline(sourceDurationSec: sourceDurationSec, segments: remaining)
    }

    public func remapSourceTimeToEffective(_ sourceTimeSec: Double) -> Double {
        var acc = 0.0
        for seg in segments {
            if sourceTimeSec >= seg.endSec {
                acc += seg.effectiveDurationSec
            } else if sourceTimeSec > seg.startSec {
                acc += (sourceTimeSec - seg.startSec) / max(0.25, seg.speedMultiplier)
                break
            } else {
                break
            }
        }
        return acc
    }
}

// MARK: - Cursor-Aware Dynamic Reframing (16:9 -> 9:16 / 1:1)

public struct ReframeCropRect: Codable, Sendable, Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum DynamicReframer {
    /// Computes a clamped vertical (9:16) or square (1:1) crop window centered on the cursor focus point.
    public static func cropRect(
        sourceWidth: Int,
        sourceHeight: Int,
        targetAspect: Double,
        focusX: Double,
        focusY: Double
    ) -> ReframeCropRect {
        let srcW = max(1, sourceWidth)
        let srcH = max(1, sourceHeight)
        let aspect = max(0.25, targetAspect)
        var cropH = srcH
        var cropW = Int((Double(cropH) * aspect).rounded())
        if cropW > srcW {
            cropW = srcW
            cropH = Int((Double(cropW) / aspect).rounded())
        }
        let cx = Int((min(1, max(0, focusX)) * Double(srcW)).rounded())
        let cy = Int((min(1, max(0, focusY)) * Double(srcH)).rounded())
        let x = min(srcW - cropW, max(0, cx - cropW / 2))
        let y = min(srcH - cropH, max(0, cy - cropH / 2))
        return ReframeCropRect(x: x, y: y, width: cropW, height: cropH)
    }

    /// Computes an encoder-safe even-dimension 9:16 portrait crop centered on `(focusX, focusY)`.
    public static func vertical9x16(
        sourceWidth: Int,
        sourceHeight: Int,
        focusX: Double,
        focusY: Double
    ) -> ReframeCropRect {
        let raw = cropRect(
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            targetAspect: 9.0 / 16.0,
            focusX: focusX,
            focusY: focusY
        )
        let evenW = max(2, raw.width & ~1)
        let evenH = max(2, raw.height & ~1)
        let clampedX = min(max(0, sourceWidth - evenW), max(0, raw.x))
        let clampedY = min(max(0, sourceHeight - evenH), max(0, raw.y))
        return ReframeCropRect(x: clampedX, y: clampedY, width: evenW, height: evenH)
    }

    /// Computes a normalized `[0, 1]` crop rect matching encoder-safe even pixel dimensions.
    public static func normalizedCrop(
        sourceWidth: Int,
        sourceHeight: Int,
        targetAspect: Double,
        focusX: Double,
        focusY: Double
    ) -> CGRect {
        let srcW = max(2, sourceWidth)
        let srcH = max(2, sourceHeight)
        let raw = cropRect(
            sourceWidth: srcW,
            sourceHeight: srcH,
            targetAspect: targetAspect,
            focusX: focusX,
            focusY: focusY
        )
        let evenW = max(2, raw.width & ~1)
        let evenH = max(2, raw.height & ~1)
        let clampedX = min(max(0, srcW - evenW), max(0, raw.x))
        let clampedY = min(max(0, srcH - evenH), max(0, raw.y))
        return CGRect(
            x: Double(clampedX) / Double(srcW),
            y: Double(clampedY) / Double(srcH),
            width: Double(evenW) / Double(srcW),
            height: Double(evenH) / Double(srcH)
        )
    }

    /// Generates a sequence of crop rects matching each Auto-Zoom keyframe.
    public static func reframeTrack(
        sourceWidth: Int,
        sourceHeight: Int,
        targetAspect: Double,
        keyframes: [AutoZoomKeyframe]
    ) -> [ReframeCropRect] {
        keyframes.map { kf in
            let raw = cropRect(
                sourceWidth: sourceWidth,
                sourceHeight: sourceHeight,
                targetAspect: targetAspect,
                focusX: kf.focusX,
                focusY: kf.focusY
            )
            let evenW = max(2, raw.width & ~1)
            let evenH = max(2, raw.height & ~1)
            let clampedX = min(max(0, sourceWidth - evenW), max(0, raw.x))
            let clampedY = min(max(0, sourceHeight - evenH), max(0, raw.y))
            return ReframeCropRect(x: clampedX, y: clampedY, width: evenW, height: evenH)
        }
    }
}

// MARK: - Text-Readable Smart GIF Encoder (ImageIO Zero-Dep + Size Budgeting)

public enum GifPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case slack
    case github
    case discord

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .slack: return "Slack"
        case .github: return "GitHub"
        case .discord: return "Discord"
        }
    }

    public var maxBytes: Int {
        switch self {
        case .slack: return 8 * 1024 * 1024
        case .github: return 10 * 1024 * 1024
        case .discord: return 25 * 1024 * 1024
        }
    }

    public var maxWidth: Int {
        switch self {
        case .slack: return 800
        case .github: return 960
        case .discord: return 1280
        }
    }

    public var defaultFPS: Double {
        switch self {
        case .slack: return 10
        case .github: return 12
        case .discord: return 15
        }
    }
}

public struct GifEncodeResult: Sendable {
    public let data: Data
    public let preset: GifPreset
    public let byteCount: Int
    public let frameCount: Int
    public let width: Int
    public let height: Int
    public let fps: Double
    public let fitsBudget: Bool
    public let scaleFactor: Double

    public init(
        data: Data,
        preset: GifPreset,
        byteCount: Int,
        frameCount: Int,
        width: Int,
        height: Int,
        fps: Double,
        fitsBudget: Bool,
        scaleFactor: Double
    ) {
        self.data = data
        self.preset = preset
        self.byteCount = byteCount
        self.frameCount = frameCount
        self.width = width
        self.height = height
        self.fps = fps
        self.fitsBudget = fitsBudget
        self.scaleFactor = scaleFactor
    }
}

public enum SmartGifEncoder {
    /// Encodes frames to an animated GIF89a, holding duplicate consecutive frames cleanly.
    public static func encode(frames: [CGImage], frameDelaySec: Double = 0.12) -> Data? {
        guard !frames.isEmpty else { return nil }
        let coalesced = coalesceDuplicates(frames: frames, baseDelaySec: frameDelaySec)
        return encodeTimedFrames(coalesced)
    }

    /// Encodes frames while honoring the target file-size budget (`Slack ≤ 8 MB`, `GitHub ≤ 10 MB`, `Discord ≤ 25 MB`).
    public static func encode(
        frames: [CGImage],
        preset: GifPreset,
        fps: Double? = nil
    ) -> GifEncodeResult? {
        guard let first = frames.first else { return nil }
        let targetFPS = max(1, fps ?? preset.defaultFPS)
        let baseDelay = 1.0 / targetFPS
        let coalesced = coalesceDuplicates(frames: frames, baseDelaySec: baseDelay)

        let baseMaxScale = min(1.0, Double(preset.maxWidth) / Double(max(1, first.width)))
        let scaleSteps: [Double] = [1.0, 0.8, 0.65, 0.5, 0.35, 0.25].map { $0 * baseMaxScale }
        let strideSteps: [Int] = [1, 1, 2, 2, 3, 4]

        var bestResult: GifEncodeResult?

        for attempt in 0..<scaleSteps.count {
            let scale = max(0.15, scaleSteps[attempt])
            let step = strideSteps[attempt]
            let targetW = max(16, Int((Double(first.width) * scale).rounded()))
            let targetH = max(16, Int((Double(first.height) * scale).rounded()))

            let sampled = subsample(coalesced, stride: step)
            let resized = sampled.compactMap { entry -> (CGImage, Double)? in
                guard let img = scale >= 0.999 ? entry.0 : resize(image: entry.0, width: targetW, height: targetH) else {
                    return nil
                }
                return (img, entry.1)
            }
            guard let data = encodeTimedFrames(resized) else { continue }
            let result = GifEncodeResult(
                data: data,
                preset: preset,
                byteCount: data.count,
                frameCount: resized.count,
                width: targetW,
                height: targetH,
                fps: targetFPS / Double(step),
                fitsBudget: data.count <= preset.maxBytes,
                scaleFactor: scale
            )
            bestResult = result
            if result.fitsBudget {
                return result
            }
        }
        return bestResult
    }

    private static func coalesceDuplicates(frames: [CGImage], baseDelaySec: Double) -> [(CGImage, Double)] {
        var out: [(CGImage, Double)] = []
        var lastHash: UInt64?
        for frame in frames {
            let hash = fastImageHash(frame)
            if let lh = lastHash, lh == hash, !out.isEmpty {
                out[out.count - 1].1 += baseDelaySec
            } else {
                out.append((frame, baseDelaySec))
                lastHash = hash
            }
        }
        return out
    }

    private static func subsample(_ frames: [(CGImage, Double)], stride step: Int) -> [(CGImage, Double)] {
        guard step > 1, frames.count > 2 else { return frames }
        var out: [(CGImage, Double)] = []
        var idx = 0
        while idx < frames.count {
            var delay = frames[idx].1
            var j = idx + 1
            while j < frames.count && j < idx + step {
                delay += frames[j].1
                j += 1
            }
            out.append((frames[idx].0, delay))
            idx += step
        }
        return out
    }

    private static func encodeTimedFrames(_ frames: [(CGImage, Double)]) -> Data? {
        guard !frames.isEmpty else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            return nil
        }
        let fileProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: 0,
            ],
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        for (img, delay) in frames {
            let frameProps: [String: Any] = [
                kCGImagePropertyGIFDictionary as String: [
                    kCGImagePropertyGIFUnclampedDelayTime as String: max(0.02, delay),
                ],
            ]
            CGImageDestinationAddImage(dest, img, frameProps as CFDictionary)
        }
        return CGImageDestinationFinalize(dest) ? (out as Data) : nil
    }

    private static func resize(image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func fastImageHash(_ image: CGImage) -> UInt64 {
        let w = image.width
        let h = image.height
        let bpr = w * 4
        var buf = [UInt8](repeating: 0, count: bpr * h)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &buf,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: bpr,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return 0
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hash: UInt64 = 14695981039346656037
        let stepY = max(1, h / 16)
        let stepX = max(1, w / 16)
        var y = 0
        while y < h {
            let row = y * bpr
            var x = 0
            while x < w {
                let off = row + x * 4
                hash ^= UInt64(buf[off])
                hash &*= 1099511628211
                hash ^= UInt64(buf[off + 1])
                hash &*= 1099511628211
                hash ^= UInt64(buf[off + 2])
                hash &*= 1099511628211
                x += stepX
            }
            y += stepY
        }
        hash ^= UInt64(w)
        hash &*= 1099511628211
        hash ^= UInt64(h)
        hash &*= 1099511628211
        return hash
    }
}

// MARK: - SRT Caption Generation, Formatting & Round-Trip Parsing

public struct CaptionCue: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let index: Int
    public let startSec: Double
    public let endSec: Double
    public let text: String

    public init(
        id: String = UUID().uuidString,
        index: Int,
        startSec: Double,
        endSec: Double,
        text: String
    ) {
        self.id = id
        self.index = index
        self.startSec = max(0, startSec)
        self.endSec = max(self.startSec, endSec)
        self.text = text
    }
}

public enum SrtCaptionGenerator {
    /// Formats seconds as `HH:MM:SS,mmm` using pure integer math (zero DateFormatter).
    public static func formatTimestamp(_ seconds: Double) -> String {
        let totalMillis = max(0, Int((seconds * 1000.0).rounded()))
        let millis = totalMillis % 1000
        let totalSecs = totalMillis / 1000
        let secs = totalSecs % 60
        let mins = (totalSecs / 60) % 60
        let hours = totalSecs / 3600
        return "\(twoDigits(hours)):\(twoDigits(mins)):\(twoDigits(secs)),\(threeDigits(millis))"
    }

    public static func buildCues(
        from steps: [SopStep],
        defaultCueDurationSec: Double = 2.5
    ) -> [CaptionCue] {
        let sorted = steps.sorted { $0.timestampSec < $1.timestampSec }
        var cues: [CaptionCue] = []
        cues.reserveCapacity(sorted.count)
        for (idx, step) in sorted.enumerated() {
            let start = max(0, step.timestampSec)
            let nextStart = idx + 1 < sorted.count ? sorted[idx + 1].timestampSec : (start + defaultCueDurationSec)
            let end = max(start + 0.5, min(start + defaultCueDurationSec, nextStart))
            cues.append(CaptionCue(
                index: idx + 1,
                startSec: start,
                endSec: end,
                text: step.instruction
            ))
        }
        return cues
    }

    public static func buildCues(
        from keyframes: [AutoZoomKeyframe],
        appName: String
    ) -> [CaptionCue] {
        let steps = SopGuideGenerator.steps(from: keyframes, appName: appName)
        return buildCues(from: steps)
    }

    public static func formatSrt(cues: [CaptionCue]) -> String {
        cues.enumerated().map { idx, cue in
            let lineIndex = cue.index > 0 ? cue.index : (idx + 1)
            return "\(lineIndex)\n\(formatTimestamp(cue.startSec)) --> \(formatTimestamp(cue.endSec))\n\(cue.text)"
        }.joined(separator: "\n\n") + (cues.isEmpty ? "" : "\n")
    }

    public static func exportSrt(cues: [CaptionCue], to outputURL: URL) throws -> URL {
        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let content = formatSrt(cues: cues)
        try content.write(to: outputURL, atomically: true, encoding: .utf8)
        return outputURL
    }

    public static func updateCue(
        _ cues: [CaptionCue],
        index: Int,
        startSec: Double? = nil,
        endSec: Double? = nil,
        text: String? = nil
    ) -> [CaptionCue] {
        cues.map { cue in
            guard cue.index == index else { return cue }
            let s = max(0, startSec ?? cue.startSec)
            let e = max(s, endSec ?? cue.endSec)
            return CaptionCue(index: cue.index, startSec: s, endSec: e, text: text ?? cue.text)
        }
    }

    public static func insertCue(
        _ cues: [CaptionCue],
        startSec: Double,
        endSec: Double,
        text: String
    ) -> [CaptionCue] {
        let s = max(0, startSec)
        let e = max(s, endSec)
        var next = cues
        next.append(CaptionCue(index: cues.count + 1, startSec: s, endSec: e, text: text))
        return next.sorted { $0.startSec < $1.startSec }.enumerated().map { idx, cue in
            CaptionCue(index: idx + 1, startSec: cue.startSec, endSec: cue.endSec, text: cue.text)
        }
    }

    public static func deleteCue(_ cues: [CaptionCue], index: Int) -> [CaptionCue] {
        cues.filter { $0.index != index }.enumerated().map { idx, cue in
            CaptionCue(index: idx + 1, startSec: cue.startSec, endSec: cue.endSec, text: cue.text)
        }
    }

    public static func parseSrt(_ srt: String) -> [CaptionCue] {
        let normalized = srt.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var result: [CaptionCue] = []

        for block in blocks {
            let lines = block
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard lines.count >= 3,
                  let index = Int(lines[0]),
                  let arrowRange = lines[1].range(of: "-->") else {
                continue
            }
            let startStr = String(lines[1][..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let endStr = String(lines[1][arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard let startSec = parseTimestamp(startStr),
                  let endSec = parseTimestamp(endStr) else {
                continue
            }
            let text = lines.dropFirst(2).joined(separator: "\n")
            result.append(CaptionCue(index: index, startSec: startSec, endSec: endSec, text: text))
        }
        return result
    }

    private static func parseTimestamp(_ value: String) -> Double? {
        let commaSplit = value.split(separator: ",")
        guard commaSplit.count == 2,
              let millis = Int(commaSplit[1]) else {
            return nil
        }
        let hms = commaSplit[0].split(separator: ":")
        guard hms.count == 3,
              let h = Int(hms[0]),
              let m = Int(hms[1]),
              let s = Int(hms[2]) else {
            return nil
        }
        return Double(h * 3600 + m * 60 + s) + Double(millis) / 1000.0
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private static func threeDigits(_ value: Int) -> String {
        if value < 10 { return "00\(value)" }
        if value < 100 { return "0\(value)" }
        return "\(value)"
    }
}

// MARK: - Illustrated Step-by-Step SOP Generator

public struct SopStep: Codable, Sendable, Equatable {
    public let number: Int
    public let timestampSec: Double
    public let instruction: String
    public let appName: String

    public init(number: Int, timestampSec: Double, instruction: String, appName: String) {
        self.number = number
        self.timestampSec = timestampSec
        self.instruction = instruction
        self.appName = appName
    }
}

public enum SopGuideGenerator {
    public static func steps(from keyframes: [AutoZoomKeyframe], appName: String) -> [SopStep] {
        keyframes.enumerated().map { idx, kf in
            let focusPctX = Int((kf.focusX * 100).rounded())
            let focusPctY = Int((kf.focusY * 100).rounded())
            let zoomTenths = Int((kf.zoomFactor * 10).rounded())
            let zoomStr = "\(zoomTenths / 10).\(zoomTenths % 10)"
            return SopStep(
                number: idx + 1,
                timestampSec: kf.startSec,
                instruction: "Click target at (\(focusPctX)%, \(focusPctY)%) — auto-zoom \(zoomStr)×",
                appName: appName
            )
        }
    }

    public static func buildMarkdown(title: String, keyframes: [AutoZoomKeyframe], appName: String) -> String {
        var lines: [String] = [
            "# \(title)",
            "",
            "_Generated locally from click telemetry in \(appName)._",
            "",
        ]
        if keyframes.isEmpty {
            lines.append("1. Open **\(appName)** and start your workflow.")
            lines.append("2. Stop recording to auto-extract click keyframes.")
        } else {
            for (idx, kf) in keyframes.enumerated() {
                let stamp = formatShortStamp(kf.startSec)
                let focusPctX = Int((kf.focusX * 100).rounded())
                let focusPctY = Int((kf.focusY * 100).rounded())
                let zoomTenths = Int((kf.zoomFactor * 10).rounded())
                let zoomStr = "\(zoomTenths / 10).\(zoomTenths % 10)"
                lines.append("\(idx + 1). **[\(stamp)]** Click target at `(\(focusPctX)%, \(focusPctY)%)` — auto-zoom `\(zoomStr)×`.")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func buildMarkdown(
        title: String,
        steps: [SopStep],
        appName: String,
        includeChecklist: Bool = true
    ) -> String {
        var lines: [String] = [
            "# \(title)",
            "",
            "_Generated locally from \(appName) session telemetry._",
            "",
        ]
        if steps.isEmpty {
            lines.append("1. Open **\(appName)** and start your workflow.")
            lines.append("2. Stop recording to auto-extract timestamped steps.")
        } else {
            for step in steps {
                let stamp = formatShortStamp(step.timestampSec)
                if includeChecklist {
                    lines.append("- [ ] **Step \(step.number) [\(stamp)]** \(step.instruction)")
                } else {
                    lines.append("\(step.number). **[\(stamp)]** \(step.instruction)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func exportMarkdown(
        title: String,
        steps: [SopStep],
        appName: String,
        to outputURL: URL,
        includeChecklist: Bool = true
    ) throws -> URL {
        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let md = buildMarkdown(title: title, steps: steps, appName: appName, includeChecklist: includeChecklist)
        try md.write(to: outputURL, atomically: true, encoding: .utf8)
        return outputURL
    }

    private static func formatShortStamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mm = total / 60
        let ss = total % 60
        let mStr = mm < 10 ? "0\(mm)" : "\(mm)"
        let sStr = ss < 10 ? "0\(ss)" : "\(ss)"
        return "\(mStr):\(sStr)"
    }
}

// MARK: - Real AVAsset Video Exporter (Trim / Split / Speed / 9:16 Crop / Smart GIF)

public enum VideoExportFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case mp4H264
    case movHevc
    case smartGif

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .mp4H264: return "mp4"
        case .movHevc: return "mov"
        case .smartGif: return "gif"
        }
    }

    public var displayName: String {
        switch self {
        case .mp4H264: return "MP4 (H.264)"
        case .movHevc: return "MOV (HEVC)"
        case .smartGif: return "Smart GIF"
        }
    }
}

public struct VideoExportResult: Codable, Sendable, Equatable {
    public let fileURL: URL
    public let format: VideoExportFormat
    public let durationSec: Double
    public let byteCount: Int64
    public let width: Int
    public let height: Int
    public let frameCount: Int?
    public let fitsBudget: Bool

    public init(
        fileURL: URL,
        format: VideoExportFormat,
        durationSec: Double,
        byteCount: Int64,
        width: Int,
        height: Int,
        frameCount: Int? = nil,
        fitsBudget: Bool = true
    ) {
        self.fileURL = fileURL
        self.format = format
        self.durationSec = durationSec
        self.byteCount = byteCount
        self.width = width
        self.height = height
        self.frameCount = frameCount
        self.fitsBudget = fitsBudget
    }
}

public enum VideoExportError: Error, LocalizedError, Sendable, Equatable {
    case sourceNotFound(String)
    case noVideoTrack
    case invalidTimeline
    case exportFailed(String)
    case gifEncodeFailed

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound(let path):
            return "Source video not found: \(path)"
        case .noVideoTrack:
            return "Source media contains no video track."
        case .invalidTimeline:
            return "Timeline contains no valid exportable segments."
        case .exportFailed(let reason):
            return "Video export failed: \(reason)"
        case .gifEncodeFailed:
            return "Unable to encode frames into Smart GIF."
        }
    }
}

public enum VideoExporter {
    /// Resolves decimal byte budget from the Video Studio Size Target label.
    /// Returns `nil` for `"Original Quality"` (uncapped).
    public static func maxBytes(forSizeTargetLabel label: String) -> Int? {
        let lower = label.lowercased()
        if lower.contains("github") { return 10_000_000 }
        if lower.contains("discord") { return 25_000_000 }
        if lower.contains("slack") { return 8_000_000 }
        return nil
    }

    /// Computes target `AVVideoAverageBitRateKey` in bits/sec so total output fits under `maxBytes`
    /// with 10% container/muxing headroom after reserving `audioBitrateBps`.
    /// Returns `nil` when `maxBytes` is `nil` or non-positive (`Original Quality`).
    public static func targetVideoBitrateBps(
        maxBytes: Int?,
        durationSec: Double,
        audioBitrateBps: Int = 128_000
    ) -> Int? {
        guard let maxBytes, maxBytes > 0 else { return nil }
        let safeDuration = max(0.5, durationSec)
        let totalBudgetBps = (Double(maxBytes) * 8.0 * 0.90) / safeDuration
        let videoBps = totalBudgetBps - Double(max(0, audioBitrateBps))
        return min(50_000_000, max(200_000, Int(videoBps.rounded())))
    }

    /// Parses a UI playback speed label such as `"0.5×"`, `"1.5×"`, or `"2.0×"` into a clamped multiplier.
    public static func parseSpeedMultiplier(_ label: String) -> Double {
        let cleaned = label
            .replacingOccurrences(of: "×", with: "")
            .replacingOccurrences(of: "x", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value.isFinite, value > 0 else {
            return 1.0
        }
        return min(8.0, max(0.25, value))
    }

    /// Exports a real recorded video URL honoring clip trim/split segments, speed multipliers,
    /// muted segments, optional 9:16 crop (`AVMutableVideoComposition`), optional frame-blend
    /// `motionBlur`, bitrate target (`AVVideoAverageBitRateKey`), and real frame extraction
    /// via `AVAssetImageGenerator` into `SmartGifEncoder`.
    ///
    /// `reframeCrop` accepts either normalized `[0, 1]` coordinates or pixel coordinates.
    public static func export(
        sourceURL: URL,
        to outputURL: URL,
        timeline: ClipTimeline? = nil,
        format: VideoExportFormat = .mp4H264,
        sizeTarget: GifPreset? = nil,
        reframeCrop: CGRect? = nil,
        gifFPS: Double = 10,
        maxGifFrames: Int = 120,
        autoZoomKeyframes: [AutoZoomKeyframe] = [],
        cursorSmoothing: Double = 0.0,
        motionBlur: Bool = false,
        targetMaxBytes: Int? = nil,
        playbackSpeedMultiplier: Double = 1.0
    ) async throws -> VideoExportResult {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw VideoExportError.sourceNotFound(sourceURL.path)
        }

        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let srcVideoTrack = videoTracks.first else {
            throw VideoExportError.noVideoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let srcAudioTrack = audioTracks.first

        let rawDuration = try await asset.load(.duration)
        let sourceDurationSec = CMTimeGetSeconds(rawDuration)
        guard sourceDurationSec.isFinite && sourceDurationSec > 0 else {
            throw VideoExportError.invalidTimeline
        }

        let naturalSize = try await srcVideoTrack.load(.naturalSize)
        let preferredTransform = try await srcVideoTrack.load(.preferredTransform)
        let nominalFPS = (try? await srcVideoTrack.load(.nominalFrameRate)) ?? 30
        let safeFPS = max(1, min(120, Int(nominalFPS > 0 ? nominalFPS.rounded() : 30)))

        let segments: [ClipSegment]
        if let timeline, !timeline.segments.isEmpty {
            segments = timeline.segments
        } else {
            segments = [ClipSegment(label: "Main", startSec: 0, endSec: sourceDurationSec)]
        }

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw VideoExportError.exportFailed("Cannot create composition video track.")
        }

        var compAudioTrack: AVMutableCompositionTrack?
        if srcAudioTrack != nil && segments.contains(where: { !$0.isMuted }) {
            compAudioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        }

        let globalSpeed = min(8.0, max(0.25, playbackSpeedMultiplier))
        var insertCursor = CMTime.zero
        for seg in segments {
            let start = max(0, min(sourceDurationSec, seg.trimmedStartSec))
            let end = max(start, min(sourceDurationSec, seg.trimmedEndSec))
            let segDur = end - start
            guard segDur > 0.02 else { continue }

            let srcRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: segDur, preferredTimescale: 600)
            )
            try compVideoTrack.insertTimeRange(srcRange, of: srcVideoTrack, at: insertCursor)
            let speed = min(8.0, max(0.25, seg.speedMultiplier * globalSpeed))
            let targetDurSec = segDur / speed
            let targetDur = CMTime(seconds: targetDurSec, preferredTimescale: 600)
            let insertedRange = CMTimeRange(start: insertCursor, duration: srcRange.duration)

            if abs(speed - 1.0) > 0.001 {
                compVideoTrack.scaleTimeRange(insertedRange, toDuration: targetDur)
            }

            if !seg.isMuted, let srcAudioTrack, let compAudioTrack {
                try? compAudioTrack.insertTimeRange(srcRange, of: srcAudioTrack, at: insertCursor)
                if abs(speed - 1.0) > 0.001 {
                    compAudioTrack.scaleTimeRange(insertedRange, toDuration: targetDur)
                }
            }

            insertCursor = CMTimeAdd(insertCursor, targetDur)
        }

        let totalDurationSec = CMTimeGetSeconds(insertCursor)
        guard totalDurationSec.isFinite && totalDurationSec > 0.02 else {
            throw VideoExportError.invalidTimeline
        }

        // Compute oriented source size & optional crop composition
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedW = max(2, abs(transformedRect.width))
        let orientedH = max(2, abs(transformedRect.height))
        let baseNormTransform = preferredTransform.concatenating(
            CGAffineTransform(translationX: -transformedRect.minX, y: -transformedRect.minY)
        )

        var outputW = max(2, Int(orientedW.rounded()) & ~1)
        var outputH = max(2, Int(orientedH.rounded()) & ~1)
        var cropX: CGFloat = 0
        var cropY: CGFloat = 0
        var hasCrop = false
        var videoComposition: AVMutableVideoComposition?

        if let rawCrop = reframeCrop {
            let isNormalized = rawCrop.width <= 1.001 && rawCrop.height <= 1.001
            let pxRect: CGRect
            if isNormalized {
                pxRect = CGRect(
                    x: rawCrop.origin.x * orientedW,
                    y: rawCrop.origin.y * orientedH,
                    width: rawCrop.width * orientedW,
                    height: rawCrop.height * orientedH
                )
            } else {
                pxRect = rawCrop
            }
            let cropW = max(2, min(Int(orientedW.rounded()) & ~1, Int(pxRect.width.rounded()) & ~1))
            let cropH = max(2, min(Int(orientedH.rounded()) & ~1, Int(pxRect.height.rounded()) & ~1))
            cropX = max(0, min(orientedW - CGFloat(cropW), pxRect.origin.x))
            cropY = max(0, min(orientedH - CGFloat(cropH), pxRect.origin.y))
            outputW = cropW
            outputH = cropH
            hasCrop = true
        }

        let validZooms = autoZoomKeyframes
            .filter { $0.zoomFactor > 1.01 && $0.durationSec > 0.1 && $0.startSec < totalDurationSec }
            .sorted { $0.startSec < $1.startSec }

        if hasCrop || !validZooms.isEmpty {
            let vc = AVMutableVideoComposition()
            vc.renderSize = CGSize(width: outputW, height: outputH)
            vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(safeFPS))
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: insertCursor)
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)

            let baseTransform = baseNormTransform.concatenating(
                CGAffineTransform(translationX: -cropX, y: -cropY)
            )

            if validZooms.isEmpty {
                layerInstruction.setTransform(baseTransform, at: .zero)
            } else {
                let smooth = min(1.0, max(0.0, cursorSmoothing))
                let outW = CGFloat(outputW)
                let outH = CGFloat(outputH)
                var cursorSec = 0.0
                var prevFocusX = 0.5
                var prevFocusY = 0.5

                for (idx, kf) in validZooms.enumerated() {
                    let start = max(cursorSec, min(totalDurationSec, kf.startSec))
                    let end = max(start, min(totalDurationSec, kf.startSec + kf.durationSec))
                    let dur = end - start
                    guard dur >= 0.15 else { continue }

                    // Smooth consecutive focus jitter according to cursorSmoothing
                    let blendedFX = idx == 0 ? kf.focusX : (prevFocusX * smooth * 0.35 + kf.focusX * (1.0 - smooth * 0.35))
                    let blendedFY = idx == 0 ? kf.focusY : (prevFocusY * smooth * 0.35 + kf.focusY * (1.0 - smooth * 0.35))
                    prevFocusX = blendedFX
                    prevFocusY = blendedFY

                    let zoom = CGFloat(min(4.0, max(1.05, kf.zoomFactor)))
                    let fxOut = min(outW, max(0, CGFloat(blendedFX) * orientedW - cropX))
                    let fyOut = min(outH, max(0, CGFloat(blendedFY) * orientedH - cropY))
                    let tx = min(0, max(outW * (1.0 - zoom), outW * 0.5 - fxOut * zoom))
                    let ty = min(0, max(outH * (1.0 - zoom), outH * 0.5 - fyOut * zoom))
                    let zoomedTransform = baseTransform.concatenating(
                        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: tx, ty: ty)
                    )

                    let easeSec = min(dur * 0.4, 0.18 + smooth * 0.42)
                    if start > cursorSec {
                        layerInstruction.setTransform(baseTransform, at: CMTime(seconds: cursorSec, preferredTimescale: 600))
                    }
                    let rampInRange = CMTimeRange(
                        start: CMTime(seconds: start, preferredTimescale: 600),
                        duration: CMTime(seconds: easeSec, preferredTimescale: 600)
                    )
                    layerInstruction.setTransformRamp(fromStart: baseTransform, toEnd: zoomedTransform, timeRange: rampInRange)

                    let rampOutStart = max(start + easeSec, end - easeSec)
                    let rampOutRange = CMTimeRange(
                        start: CMTime(seconds: rampOutStart, preferredTimescale: 600),
                        duration: CMTime(seconds: max(0.05, end - rampOutStart), preferredTimescale: 600)
                    )
                    layerInstruction.setTransformRamp(fromStart: zoomedTransform, toEnd: baseTransform, timeRange: rampOutRange)
                    cursorSec = end
                }
                if cursorSec < totalDurationSec {
                    layerInstruction.setTransform(baseTransform, at: CMTime(seconds: cursorSec, preferredTimescale: 600))
                }
            }

            instruction.layerInstructions = [layerInstruction]
            vc.instructions = [instruction]
            videoComposition = vc
        } else if !preferredTransform.isIdentity {
            compVideoTrack.preferredTransform = preferredTransform
        }

        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        if format == .smartGif {
            let preset = sizeTarget ?? .github
            let safeGifFPS = max(1.0, min(20.0, gifFPS > 0 ? gifFPS : preset.defaultFPS))
            let frameCount = max(1, min(maxGifFrames, Int((totalDurationSec * safeGifFPS).rounded())))
            let stepSec = totalDurationSec / Double(max(1, frameCount))

            let generator = AVAssetImageGenerator(asset: composition)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            generator.maximumSize = CGSize(width: preset.maxWidth, height: preset.maxWidth)
            if let videoComposition {
                generator.videoComposition = videoComposition
            }

            var frames: [CGImage] = []
            frames.reserveCapacity(frameCount)
            for i in 0..<frameCount {
                let t = CMTime(seconds: min(totalDurationSec - 0.01, Double(i) * stepSec), preferredTimescale: 600)
                if let img = try? await generateImage(generator: generator, at: t) {
                    frames.append(img)
                }
            }
            guard !frames.isEmpty,
                  let gif = SmartGifEncoder.encode(frames: frames, preset: preset, fps: safeGifFPS) else {
                throw VideoExportError.gifEncodeFailed
            }
            try gif.data.write(to: outputURL, options: .atomic)
            return VideoExportResult(
                fileURL: outputURL,
                format: .smartGif,
                durationSec: totalDurationSec,
                byteCount: Int64(gif.byteCount),
                width: gif.width,
                height: gif.height,
                frameCount: gif.frameCount,
                fitsBudget: gif.fitsBudget
            )
        }

        let resolvedMaxBytes: Int? = targetMaxBytes ?? sizeTarget.map {
            switch $0 {
            case .slack: return 8_000_000
            case .github: return 10_000_000
            case .discord: return 25_000_000
            }
        }
        let targetAudioBps = compAudioTrack != nil ? 128_000 : 0
        let targetVideoBps = targetVideoBitrateBps(
            maxBytes: resolvedMaxBytes,
            durationSec: totalDurationSec,
            audioBitrateBps: targetAudioBps
        )

        let fileType: AVFileType = (format == .movHevc) ? .mov : .mp4
        let avCodec: AVVideoCodecType = (format == .movHevc) ? .hevc : .h264

        if targetVideoBps != nil || motionBlur {
            try await exportWithAssetWriter(
                composition: composition,
                videoTrack: compVideoTrack,
                audioTrack: compAudioTrack,
                videoComposition: videoComposition,
                outputURL: outputURL,
                fileType: fileType,
                codec: avCodec,
                width: outputW,
                height: outputH,
                fps: safeFPS,
                averageBitrateBps: targetVideoBps,
                motionBlur: motionBlur
            )
            let attrs = try FileManager.default.attributesOfItem(atPath: outputURL.path)
            let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let fits = resolvedMaxBytes.map { bytes <= Int64($0) } ?? true
            return VideoExportResult(
                fileURL: outputURL,
                format: format,
                durationSec: totalDurationSec,
                byteCount: bytes,
                width: outputW,
                height: outputH,
                frameCount: nil,
                fitsBudget: fits
            )
        }

        let preferredPreset: String
        switch format {
        case .mp4H264:
            preferredPreset = AVAssetExportPresetHighestQuality
        case .movHevc:
            preferredPreset = AVAssetExportPresetHEVCHighestQuality
        case .smartGif:
            preferredPreset = AVAssetExportPresetHighestQuality
        }

        let isCompatible = await AVAssetExportSession.compatibility(
            ofExportPreset: preferredPreset,
            with: composition,
            outputFileType: fileType
        )
        let chosenPreset = isCompatible ? preferredPreset : AVAssetExportPresetMediumQuality
        guard let session = AVAssetExportSession(asset: composition, presetName: chosenPreset) else {
            throw VideoExportError.exportFailed("Unable to initialize AVAssetExportSession.")
        }
        session.outputURL = outputURL
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        if let videoComposition {
            session.videoComposition = videoComposition
        }

        try await runExportSession(session, to: outputURL, as: fileType)

        let attrs = try FileManager.default.attributesOfItem(atPath: outputURL.path)
        let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return VideoExportResult(
            fileURL: outputURL,
            format: format,
            durationSec: totalDurationSec,
            byteCount: bytes,
            width: outputW,
            height: outputH,
            frameCount: nil,
            fitsBudget: true
        )
    }

    private static func exportWithAssetWriter(
        composition: AVMutableComposition,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        videoComposition: AVMutableVideoComposition?,
        outputURL: URL,
        fileType: AVFileType,
        codec: AVVideoCodecType,
        width: Int,
        height: Int,
        fps: Int,
        averageBitrateBps: Int?,
        motionBlur: Bool
    ) async throws {
        let reader = try AVAssetReader(asset: composition)
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ]
        let videoOutput: AVAssetReaderOutput
        if let videoComposition {
            let vco = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: readerVideoSettings
            )
            vco.videoComposition = videoComposition
            vco.alwaysCopiesSampleData = false
            videoOutput = vco
        } else {
            let to = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
            to.alwaysCopiesSampleData = false
            videoOutput = to
        }
        guard reader.canAdd(videoOutput) else {
            throw VideoExportError.exportFailed("Cannot attach video reader output.")
        }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let ao = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            ao.alwaysCopiesSampleData = false
            if reader.canAdd(ao) {
                reader.add(ao)
                audioOutput = ao
            }
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        writer.shouldOptimizeForNetworkUse = true

        var compressionProps: [String: Any] = [
            AVVideoExpectedSourceFrameRateKey: fps,
        ]
        if let averageBitrateBps {
            compressionProps[AVVideoAverageBitRateKey] = averageBitrateBps
            compressionProps[AVVideoMaxKeyFrameIntervalKey] = max(1, fps * 2)
        }
        let writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: codec.rawValue,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compressionProps,
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: adaptorAttrs
        )
        guard writer.canAdd(videoInput) else {
            throw VideoExportError.exportFailed("Cannot attach video writer input.")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            ai.expectsMediaDataInRealTime = false
            if writer.canAdd(ai) {
                writer.add(ai)
                audioInput = ai
            }
        }

        guard reader.startReading() else {
            throw VideoExportError.exportFailed(reader.error?.localizedDescription ?? "AVAssetReader failed to start.")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw VideoExportError.exportFailed(writer.error?.localizedDescription ?? "AVAssetWriter failed to start.")
        }
        writer.startSession(atSourceTime: .zero)

        let ciContext: CIContext? = motionBlur ? MetalVideoCompositor.shared.ciContext() : nil
        let targetRect = CGRect(x: 0, y: 0, width: width, height: height)

        let queue = DispatchQueue(label: "ai.ferro.capture.video-writer")
        nonisolated(unsafe) let unsafeReader = reader
        nonisolated(unsafe) let unsafeWriter = writer
        nonisolated(unsafe) let unsafeVideoOutput = videoOutput
        nonisolated(unsafe) let unsafeVideoInput = videoInput
        nonisolated(unsafe) let unsafeAdaptor = adaptor
        nonisolated(unsafe) let unsafeAudioOutput = audioOutput
        nonisolated(unsafe) let unsafeAudioInput = audioInput
        nonisolated(unsafe) let unsafeCIContext = ciContext

        final class WriterCompletionState: @unchecked Sendable {
            private let lock = NSLock()
            private var videoDone = false
            private var audioDone = false
            private var resumed = false
            private var previousFrame: CIImage?

            init(hasAudio: Bool) {
                self.audioDone = !hasAudio
            }

            func updatePreviousFrame(_ image: CIImage?) -> CIImage? {
                lock.lock()
                defer { lock.unlock() }
                let prev = previousFrame
                previousFrame = image
                return prev
            }

            func markVideoDone() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                videoDone = true
                if videoDone && audioDone && !resumed {
                    resumed = true
                    return true
                }
                return false
            }

            func markAudioDone() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                audioDone = true
                if videoDone && audioDone && !resumed {
                    resumed = true
                    return true
                }
                return false
            }
        }

        let state = WriterCompletionState(hasAudio: audioInput != nil && audioOutput != nil)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let finalizeIfReady: @Sendable () -> Void = {
                unsafeWriter.finishWriting {
                    if unsafeWriter.status == .completed {
                        continuation.resume(returning: ())
                    } else {
                        let msg = unsafeWriter.error?.localizedDescription ?? unsafeReader.error?.localizedDescription ?? "Writer failed"
                        continuation.resume(throwing: VideoExportError.exportFailed(msg))
                    }
                }
            }

            unsafeVideoInput.requestMediaDataWhenReady(on: queue) {
                while unsafeVideoInput.isReadyForMoreMediaData {
                    guard let sample = unsafeVideoOutput.copyNextSampleBuffer() else {
                        unsafeVideoInput.markAsFinished()
                        if state.markVideoDone() {
                            finalizeIfReady()
                        }
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    guard let srcBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                    if motionBlur,
                       let ctx = unsafeCIContext,
                       let pool = unsafeAdaptor.pixelBufferPool {
                        let current = CIImage(cvPixelBuffer: srcBuffer).cropped(to: targetRect)
                        let prev = state.updatePreviousFrame(current)
                        var dstBuffer: CVPixelBuffer?
                        if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dstBuffer) == kCVReturnSuccess,
                           let outBuf = dstBuffer {
                            let composed: CIImage
                            if let prev,
                               let blend = CIFilter(name: "CIDissolveTransition", parameters: [
                                   kCIInputImageKey: prev,
                                   kCIInputTargetImageKey: current,
                                   kCIInputTimeKey: 0.72,
                               ])?.outputImage {
                                composed = blend.cropped(to: targetRect)
                            } else {
                                composed = current
                            }
                            ctx.render(composed, to: outBuf, bounds: targetRect, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                            unsafeAdaptor.append(outBuf, withPresentationTime: pts)
                            continue
                        }
                    }
                    unsafeAdaptor.append(srcBuffer, withPresentationTime: pts)
                }
            }

            if unsafeAudioOutput != nil, unsafeAudioInput != nil {
                unsafeAudioInput?.requestMediaDataWhenReady(on: queue) {
                    while let ai = unsafeAudioInput, let ao = unsafeAudioOutput, ai.isReadyForMoreMediaData {
                        guard let sample = ao.copyNextSampleBuffer() else {
                            ai.markAsFinished()
                            if state.markAudioDone() {
                                finalizeIfReady()
                            }
                            return
                        }
                        ai.append(sample)
                    }
                }
            }
        }
    }

    private static func generateImage(generator: AVAssetImageGenerator, at time: CMTime) async throws -> CGImage {
        if #available(macOS 15.0, *) {
            let (image, _) = try await generator.image(at: time)
            return image
        } else {
            return try generator.copyCGImage(at: time, actualTime: nil)
        }
    }

    /// `AVAssetExportSession.export(to:as:)` crashes on macOS 15 when the app is built with Xcode 26.3, so this uses the older call.
    private static func runExportSession(
        _ session: AVAssetExportSession,
        to outputURL: URL,
        as fileType: AVFileType
    ) async throws {
        session.outputURL = outputURL
        session.outputFileType = fileType
        nonisolated(unsafe) let unsafeSession = session
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                unsafeSession.exportAsynchronously {
                    continuation.resume()
                }
            }
        } onCancel: {
            unsafeSession.cancelExport()
        }
        if unsafeSession.status == .cancelled { throw CancellationError() }
        if unsafeSession.status != .completed {
            throw VideoExportError.exportFailed(unsafeSession.error?.localizedDescription ?? "Unknown export error")
        }
    }
}

// MARK: - Real AVAssetReader PCM Silence Detector

public struct SilenceInterval: Codable, Sendable, Equatable {
    public let startSec: Double
    public let endSec: Double
    public let durationSec: Double

    public init(startSec: Double, endSec: Double) {
        self.startSec = max(0, startSec)
        self.endSec = max(self.startSec, endSec)
        self.durationSec = self.endSec - self.startSec
    }
}

public struct SilenceDetectionResult: Codable, Sendable, Equatable {
    public let intervals: [SilenceInterval]
    public let timeline: ClipTimeline
    public let sourceDurationSec: Double
    public let removedSeconds: Double
    public let intervalCount: Int
    public let thresholdDb: Float
    public let minSilenceSec: Double

    public init(
        intervals: [SilenceInterval],
        timeline: ClipTimeline,
        sourceDurationSec: Double,
        removedSeconds: Double,
        intervalCount: Int,
        thresholdDb: Float,
        minSilenceSec: Double
    ) {
        self.intervals = intervals
        self.timeline = timeline
        self.sourceDurationSec = sourceDurationSec
        self.removedSeconds = removedSeconds
        self.intervalCount = intervalCount
        self.thresholdDb = thresholdDb
        self.minSilenceSec = minSilenceSec
    }
}

public enum SilenceDetector {
    /// Reads PCM audio via `AVAssetReader`, computes windowed RMS in dBFS, and returns a
    /// non-destructively trimmed `ClipTimeline` (returns `0` intervals cleanly on video-only/silent tracks).
    public static func detectAndTrim(
        sourceURL: URL,
        thresholdDb: Float = -42,
        minSilenceSec: Double = 0.6,
        windowSec: Double = 0.05,
        paddingSec: Double = 0.08,
        initialTimeline: ClipTimeline? = nil
    ) async throws -> SilenceDetectionResult {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw VideoExportError.sourceNotFound(sourceURL.path)
        }

        let asset = AVURLAsset(url: sourceURL)
        let rawDuration = try await asset.load(.duration)
        let sourceDurationSec = max(0, CMTimeGetSeconds(rawDuration))
        let baseTimeline = initialTimeline ?? ClipTimeline(sourceDurationSec: sourceDurationSec)

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first, sourceDurationSec > 0 else {
            return SilenceDetectionResult(
                intervals: [],
                timeline: baseTimeline,
                sourceDurationSec: sourceDurationSec,
                removedSeconds: 0,
                intervalCount: 0,
                thresholdDb: thresholdDb,
                minSilenceSec: minSilenceSec
            )
        }

        let formatDescs = (try? await audioTrack.load(.formatDescriptions)) ?? []
        var sampleRate = 48_000.0
        var channels = 1
        if let desc = formatDescs.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 { channels = Int(asbd.mChannelsPerFrame) }
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return SilenceDetectionResult(
                intervals: [],
                timeline: baseTimeline,
                sourceDurationSec: sourceDurationSec,
                removedSeconds: 0,
                intervalCount: 0,
                thresholdDb: thresholdDb,
                minSilenceSec: minSilenceSec
            )
        }
        reader.add(output)
        guard reader.startReading() else {
            return SilenceDetectionResult(
                intervals: [],
                timeline: baseTimeline,
                sourceDurationSec: sourceDurationSec,
                removedSeconds: 0,
                intervalCount: 0,
                thresholdDb: thresholdDb,
                minSilenceSec: minSilenceSec
            )
        }

        var monoSamples: [Float] = []
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            var length = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &dataPointer
            )
            guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= MemoryLayout<Float>.size else {
                continue
            }
            let floatCount = length / MemoryLayout<Float>.size
            let floats = ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { $0 }
            let strideCh = max(1, channels)
            monoSamples.reserveCapacity(monoSamples.count + floatCount / strideCh)
            var idx = 0
            while idx < floatCount {
                if strideCh == 1 {
                    monoSamples.append(floats[idx])
                } else {
                    var sum: Float = 0
                    let end = min(floatCount, idx + strideCh)
                    for c in idx..<end { sum += floats[c] }
                    monoSamples.append(sum / Float(end - idx))
                }
                idx += strideCh
            }
        }

        let rawIntervals = detectIntervals(
            inSamples: monoSamples,
            sampleRate: sampleRate,
            thresholdDb: thresholdDb,
            minSilenceSec: minSilenceSec,
            windowSec: windowSec
        )

        // Apply padding guard so speech attacks/releases stay natural
        let paddedIntervals: [SilenceInterval] = rawIntervals.compactMap { interval in
            let s = interval.startSec + paddingSec
            let e = interval.endSec - paddingSec
            guard e - s >= 0.1 else { return nil }
            return SilenceInterval(startSec: s, endSec: e)
        }

        guard !paddedIntervals.isEmpty else {
            return SilenceDetectionResult(
                intervals: [],
                timeline: baseTimeline,
                sourceDurationSec: sourceDurationSec,
                removedSeconds: 0,
                intervalCount: 0,
                thresholdDb: thresholdDb,
                minSilenceSec: minSilenceSec
            )
        }

        // Build non-destructive kept segments
        var kept: [ClipSegment] = []
        var cursor = 0.0
        var partIndex = 1
        for sil in paddedIntervals {
            let clampedStart = max(cursor, min(sourceDurationSec, sil.startSec))
            if clampedStart - cursor >= 0.1 {
                kept.append(ClipSegment(
                    label: "Segment \(partIndex)",
                    startSec: cursor,
                    endSec: clampedStart
                ))
                partIndex += 1
            }
            cursor = max(cursor, min(sourceDurationSec, sil.endSec))
        }
        if sourceDurationSec - cursor >= 0.1 {
            kept.append(ClipSegment(
                label: "Segment \(partIndex)",
                startSec: cursor,
                endSec: sourceDurationSec
            ))
        }

        // If track is 100% silent, return 0 intervals cleanly without emptying timeline
        guard !kept.isEmpty else {
            return SilenceDetectionResult(
                intervals: [],
                timeline: baseTimeline,
                sourceDurationSec: sourceDurationSec,
                removedSeconds: 0,
                intervalCount: 0,
                thresholdDb: thresholdDb,
                minSilenceSec: minSilenceSec
            )
        }

        let trimmedTimeline = ClipTimeline(sourceDurationSec: sourceDurationSec, segments: kept)
        let removed = max(0, sourceDurationSec - trimmedTimeline.totalEffectiveDurationSec)

        return SilenceDetectionResult(
            intervals: paddedIntervals,
            timeline: trimmedTimeline,
            sourceDurationSec: sourceDurationSec,
            removedSeconds: removed,
            intervalCount: paddedIntervals.count,
            thresholdDb: thresholdDb,
            minSilenceSec: minSilenceSec
        )
    }

    /// Pure PCM windowed RMS silence detector (returns silence intervals `>= minSilenceSec`).
    public static func detectIntervals(
        inSamples samples: [Float],
        sampleRate: Double,
        thresholdDb: Float = -42,
        minSilenceSec: Double = 0.6,
        windowSec: Double = 0.05
    ) -> [SilenceInterval] {
        guard !samples.isEmpty, sampleRate > 0 else { return [] }
        let winSize = max(1, Int((sampleRate * max(0.01, windowSec)).rounded()))
        let thresholdLinear = pow(Float(10.0), thresholdDb / 20.0)

        var intervals: [SilenceInterval] = []
        var silentStartIdx: Int?

        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + winSize)
            var sumSq: Float = 0
            for i in offset..<end {
                let s = samples[i]
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(max(1, end - offset)))
            if rms < thresholdLinear {
                if silentStartIdx == nil {
                    silentStartIdx = offset
                }
            } else if let start = silentStartIdx {
                let startSec = Double(start) / sampleRate
                let endSec = Double(offset) / sampleRate
                if endSec - startSec >= minSilenceSec {
                    intervals.append(SilenceInterval(startSec: startSec, endSec: endSec))
                }
                silentStartIdx = nil
            }
            offset = end
        }

        if let start = silentStartIdx {
            let startSec = Double(start) / sampleRate
            let endSec = Double(samples.count) / sampleRate
            if endSec - startSec >= minSilenceSec {
                intervals.append(SilenceInterval(startSec: startSec, endSec: endSec))
            }
        }
        return intervals
    }
}

// MARK: - Real AVAssetReader Audio Waveform Peak Extractor

public enum AudioWaveformExtractor {
    /// Extracts normalized peak amplitudes `[0, 1]` across `bucketCount` windows via `AVAssetReader`.
    /// Returns `[]` cleanly on missing files, video-only media, or completely silent audio tracks.
    public static func extractPeaks(from sourceURL: URL, bucketCount: Int = 96) async -> [Float] {
        let tracks = await extractTrackPeaks(from: sourceURL, bucketCount: bucketCount)
        return tracks.systemPeaks
    }

    /// Extracts separate normalized peak arrays for System Audio (track 0) and Microphone (track 1).
    /// Returns empty arrays for any absent or silent track.
    public static func extractTrackPeaks(
        from sourceURL: URL,
        bucketCount: Int = 96
    ) async -> (systemPeaks: [Float], micPeaks: [Float]) {
        let count = max(1, min(1024, bucketCount))
        guard FileManager.default.fileExists(atPath: sourceURL.path) else { return ([], []) }

        let asset = AVURLAsset(url: sourceURL)
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
              !audioTracks.isEmpty else {
            return ([], [])
        }

        let systemPeaks = await extractPeaks(for: audioTracks[0], in: asset, bucketCount: count)
        let micPeaks: [Float]
        if audioTracks.count >= 2 {
            micPeaks = await extractPeaks(for: audioTracks[1], in: asset, bucketCount: count)
        } else {
            micPeaks = []
        }
        return (systemPeaks, micPeaks)
    }

    private static func extractPeaks(
        for audioTrack: AVAssetTrack,
        in asset: AVURLAsset,
        bucketCount count: Int
    ) async -> [Float] {
        let formatDescs = (try? await audioTrack.load(.formatDescriptions)) ?? []
        var channels = 1
        if let desc = formatDescs.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
           asbd.mChannelsPerFrame > 0 {
            channels = Int(asbd.mChannelsPerFrame)
        }

        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var samples: [Float] = []
        let strideCh = max(1, channels)
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            var length = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &dataPointer
            )
            guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length >= MemoryLayout<Float>.size else {
                continue
            }
            let floatCount = length / MemoryLayout<Float>.size
            let floats = ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { $0 }
            samples.reserveCapacity(samples.count + floatCount / strideCh)
            var idx = 0
            while idx < floatCount {
                var maxAbs: Float = 0
                let end = min(floatCount, idx + strideCh)
                for c in idx..<end {
                    let a = abs(floats[c])
                    if a > maxAbs { maxAbs = a }
                }
                samples.append(maxAbs)
                idx += strideCh
            }
        }

        guard !samples.isEmpty else { return [] }
        var peaks = [Float](repeating: 0, count: count)
        let total = samples.count
        for b in 0..<count {
            let start = (b * total) / count
            let end = max(start + 1, ((b + 1) * total) / count)
            var peak: Float = 0
            for i in start..<min(total, end) {
                if samples[i] > peak { peak = samples[i] }
            }
            peaks[b] = peak
        }

        let globalMax = peaks.max() ?? 0
        guard globalMax > 1e-5 else { return [] }
        return peaks.map { min(1.0, max(0.0, $0 / globalMax)) }
    }
}

// MARK: - On-Device Speech Caption Recognizer (Zero Cloud Bytes)

public enum OnDeviceCaptionRecognizer {
    /// Transcribes speech strictly on-device (`requiresOnDeviceRecognition = true`).
    /// Falls back cleanly to timestamped `telemetryFallback` cues when audio is absent/silent
    /// or speech authorization is unavailable.
    public static func transcribe(
        sourceURL: URL,
        telemetryFallback: [CursorEvent] = []
    ) async -> [CaptionCue] {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            return buildFallbackCues(from: telemetryFallback)
        }

        let asset = AVURLAsset(url: sourceURL)
        let hasAudio = ((try? await asset.loadTracks(withMediaType: .audio).isEmpty) == false)
        guard hasAudio else {
            return buildFallbackCues(from: telemetryFallback)
        }

        // Never block headless CLI/tests waiting for a permission prompt; only run when authorized.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale.current),
              recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            return buildFallbackCues(from: telemetryFallback)
        }

        let recognized = await runOnDeviceRecognition(recognizer: recognizer, url: sourceURL)
        if !recognized.isEmpty {
            return recognized
        }
        return buildFallbackCues(from: telemetryFallback)
    }

    /// Derives clean timestamped cues directly from recorded cursor clicks & modifier shortcuts.
    public static func buildFallbackCues(from events: [CursorEvent]) -> [CaptionCue] {
        let interesting = events
            .filter { $0.kind == .click || ($0.kind == .keystroke && !($0.keyLabel ?? "").isEmpty) }
            .sorted { $0.timestampSec < $1.timestampSec }
        guard !interesting.isEmpty else { return [] }

        var cues: [CaptionCue] = []
        cues.reserveCapacity(interesting.count)
        for (idx, event) in interesting.enumerated() {
            let start = max(0, event.timestampSec)
            let nextStart = idx + 1 < interesting.count ? interesting[idx + 1].timestampSec : (start + 2.0)
            let end = max(start + 0.5, min(start + 2.0, nextStart))
            let text: String
            switch event.kind {
            case .click:
                let pctX = Int((event.normX * 100).rounded())
                let pctY = Int((event.normY * 100).rounded())
                text = "Click at (\(pctX)%, \(pctY)%)"
            case .keystroke:
                text = "Press \(event.keyLabel ?? "shortcut")"
            case .move:
                continue
            }
            cues.append(CaptionCue(index: idx + 1, startSec: start, endSec: end, text: text))
        }
        return cues
    }

    private static func runOnDeviceRecognition(recognizer: SFSpeechRecognizer, url: URL) async -> [CaptionCue] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        nonisolated(unsafe) let unsafeRecognizer = recognizer
        nonisolated(unsafe) let unsafeRequest = request

        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            _ = unsafeRecognizer.recognitionTask(with: unsafeRequest) { result, error in
                if let error {
                    _ = error
                    if resumed.withLock({ let was = $0; $0 = true; return !was }) {
                        continuation.resume(returning: [])
                    }
                    return
                }
                guard let result, result.isFinal else { return }
                let segments = result.bestTranscription.segments
                var cues: [CaptionCue] = []
                if segments.isEmpty {
                    let full = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !full.isEmpty {
                        cues.append(CaptionCue(index: 1, startSec: 0, endSec: 2.5, text: full))
                    }
                } else {
                    var bufferWords: [String] = []
                    var cueStart = segments[0].timestamp
                    var cueEnd = segments[0].timestamp + segments[0].duration
                    for (idx, seg) in segments.enumerated() {
                        if bufferWords.isEmpty {
                            cueStart = seg.timestamp
                        }
                        bufferWords.append(seg.substring)
                        cueEnd = max(cueStart + 0.5, seg.timestamp + seg.duration)
                        let shouldFlush = bufferWords.count >= 8 || idx == segments.count - 1
                        if shouldFlush {
                            cues.append(CaptionCue(
                                index: cues.count + 1,
                                startSec: cueStart,
                                endSec: cueEnd,
                                text: bufferWords.joined(separator: " ")
                            ))
                            bufferWords.removeAll(keepingCapacity: true)
                        }
                    }
                }
                if resumed.withLock({ let was = $0; $0 = true; return !was }) {
                    continuation.resume(returning: cues)
                }
            }
        }
    }
}
