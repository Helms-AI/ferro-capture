import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Clip Splitting & Speed Multiplier Timeline

public struct ClipSegment: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var label: String
    public var startSec: Double
    public var endSec: Double
    public var speedMultiplier: Double
    public var isMuted: Bool

    public init(
        id: String = UUID().uuidString,
        label: String,
        startSec: Double,
        endSec: Double,
        speedMultiplier: Double = 1.0,
        isMuted: Bool = false
    ) {
        self.id = id
        self.label = label
        self.startSec = max(0, startSec)
        self.endSec = max(self.startSec, endSec)
        self.speedMultiplier = min(8.0, max(0.25, speedMultiplier))
        self.isMuted = isMuted
    }

    public var sourceDurationSec: Double {
        max(0, endSec - startSec)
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
