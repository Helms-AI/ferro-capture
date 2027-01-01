import CoreGraphics
import Foundation
import os

public enum StitchDirection: String, Codable, Sendable, CaseIterable {
    case vertical
    case horizontal
}

public struct StitchOptions: Sendable, Equatable {
    public let direction: StitchDirection
    public let minOverlap: Int
    public let maxStickyHeaderSize: Int
    public let sampleStride: Int

    public init(
        direction: StitchDirection = .vertical,
        minOverlap: Int = 4,
        maxStickyHeaderSize: Int = 120,
        sampleStride: Int = 32
    ) {
        self.direction = direction
        self.minOverlap = max(2, minOverlap)
        self.maxStickyHeaderSize = max(0, maxStickyHeaderSize)
        self.sampleStride = max(1, sampleStride)
    }
}

/// High-performance FNV-1a row/column-hash scroll stitcher that detects and strips
/// duplicated sticky headers or sidebars between sequential scrolling frames.
public enum ScrollStitchEngine {
    public struct StitchResult: Sendable {
        public let image: CGImage
        public let stickyHeaderRowsRemoved: Int
        public let overlapRowsRemoved: Int
        public let direction: StitchDirection
        public let stickyBandRemoved: Int
        public let overlapRemoved: Int
        public let frameCount: Int

        public init(
            image: CGImage,
            stickyHeaderRowsRemoved: Int,
            overlapRowsRemoved: Int,
            direction: StitchDirection = .vertical,
            stickyBandRemoved: Int? = nil,
            overlapRemoved: Int? = nil,
            frameCount: Int = 1
        ) {
            self.image = image
            self.stickyHeaderRowsRemoved = stickyHeaderRowsRemoved
            self.overlapRowsRemoved = overlapRowsRemoved
            self.direction = direction
            self.stickyBandRemoved = stickyBandRemoved ?? stickyHeaderRowsRemoved
            self.overlapRemoved = overlapRemoved ?? overlapRowsRemoved
            self.frameCount = frameCount
        }
    }

    public static func stitch(frames: [CGImage], options: StitchOptions = StitchOptions()) -> StitchResult? {
        switch options.direction {
        case .vertical:
            return stitchVertical(frames: frames, options: options)
        case .horizontal:
            return stitchHorizontal(frames: frames, options: options)
        }
    }

    public static func stitchVertical(frames: [CGImage]) -> StitchResult? {
        stitchVertical(frames: frames, options: StitchOptions(direction: .vertical))
    }

    public static func stitchVertical(frames: [CGImage], options: StitchOptions) -> StitchResult? {
        guard let first = frames.first else { return nil }
        if frames.count == 1 {
            return StitchResult(
                image: first,
                stickyHeaderRowsRemoved: 0,
                overlapRowsRemoved: 0,
                direction: .vertical,
                stickyBandRemoved: 0,
                overlapRemoved: 0,
                frameCount: 1
            )
        }

        let width = first.width
        var hashesPerFrame: [[UInt64]] = []
        hashesPerFrame.reserveCapacity(frames.count)
        for frame in frames {
            guard frame.width == width,
                  let hashes = rowHashes(for: frame, targetSamples: options.sampleStride) else {
                return nil
            }
            hashesPerFrame.append(hashes)
        }

        let plan = computeSlicePlan(
            hashesPerFrame: hashesPerFrame,
            minOverlap: options.minOverlap,
            maxStickyBand: options.maxStickyHeaderSize
        )

        let totalHeight = plan.slices.reduce(0) { $0 + $1.length }
        guard totalHeight > 0,
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: totalHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        var cursorY = totalHeight
        for slice in plan.slices {
            let cropRect = CGRect(x: 0, y: slice.start, width: width, height: slice.length)
            guard let cropped = frames[slice.frameIndex].cropping(to: cropRect) else { continue }
            cursorY -= slice.length
            ctx.draw(cropped, in: CGRect(x: 0, y: cursorY, width: width, height: slice.length))
        }
        guard let finalImg = ctx.makeImage() else { return nil }
        return StitchResult(
            image: finalImg,
            stickyHeaderRowsRemoved: plan.stickyRemoved,
            overlapRowsRemoved: plan.overlapRemoved,
            direction: .vertical,
            stickyBandRemoved: plan.stickyRemoved,
            overlapRemoved: plan.overlapRemoved,
            frameCount: frames.count
        )
    }

    public static func stitchHorizontal(
        frames: [CGImage],
        options: StitchOptions = StitchOptions(direction: .horizontal)
    ) -> StitchResult? {
        guard let first = frames.first else { return nil }
        if frames.count == 1 {
            return StitchResult(
                image: first,
                stickyHeaderRowsRemoved: 0,
                overlapRowsRemoved: 0,
                direction: .horizontal,
                stickyBandRemoved: 0,
                overlapRemoved: 0,
                frameCount: 1
            )
        }

        let height = first.height
        var hashesPerFrame: [[UInt64]] = []
        hashesPerFrame.reserveCapacity(frames.count)
        for frame in frames {
            guard frame.height == height,
                  let hashes = columnHashes(for: frame, targetSamples: options.sampleStride) else {
                return nil
            }
            hashesPerFrame.append(hashes)
        }

        let plan = computeSlicePlan(
            hashesPerFrame: hashesPerFrame,
            minOverlap: options.minOverlap,
            maxStickyBand: options.maxStickyHeaderSize
        )

        let totalWidth = plan.slices.reduce(0) { $0 + $1.length }
        guard totalWidth > 0,
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: totalWidth,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        var cursorX = 0
        for slice in plan.slices {
            let cropRect = CGRect(x: slice.start, y: 0, width: slice.length, height: height)
            guard let cropped = frames[slice.frameIndex].cropping(to: cropRect) else { continue }
            ctx.draw(cropped, in: CGRect(x: cursorX, y: 0, width: slice.length, height: height))
            cursorX += slice.length
        }
        guard let finalImg = ctx.makeImage() else { return nil }
        return StitchResult(
            image: finalImg,
            stickyHeaderRowsRemoved: 0,
            overlapRowsRemoved: 0,
            direction: .horizontal,
            stickyBandRemoved: plan.stickyRemoved,
            overlapRemoved: plan.overlapRemoved,
            frameCount: frames.count
        )
    }

    // MARK: - Shared FNV-1a Sticky & Overlap Matching

    private struct SliceSpec {
        let frameIndex: Int
        let start: Int
        let length: Int
    }

    private struct SlicePlan {
        let slices: [SliceSpec]
        let stickyRemoved: Int
        let overlapRemoved: Int
    }

    private static func computeSlicePlan(
        hashesPerFrame: [[UInt64]],
        minOverlap: Int,
        maxStickyBand: Int
    ) -> SlicePlan {
        var stickyBand = 0
        let maxSticky = min(
            maxStickyBand,
            min(hashesPerFrame[0].count, hashesPerFrame[1].count) / 3
        )
        while stickyBand < maxSticky && hashesPerFrame[0][stickyBand] == hashesPerFrame[1][stickyBand] {
            stickyBand += 1
        }

        var slices: [SliceSpec] = [SliceSpec(frameIndex: 0, start: 0, length: hashesPerFrame[0].count)]
        var totalOverlap = 0
        var totalSticky = 0

        for idx in 1..<hashesPerFrame.count {
            let prev = hashesPerFrame[idx - 1]
            let curr = hashesPerFrame[idx]
            let startAfterSticky = stickyBand
            totalSticky += startAfterSticky

            let maxOverlap = min(prev.count - startAfterSticky, curr.count - startAfterSticky)
            var bestOverlap = 0
            if maxOverlap >= minOverlap {
                for ov in stride(from: maxOverlap, through: minOverlap, by: -1) {
                    var match = true
                    for k in 0..<ov {
                        if prev[prev.count - ov + k] != curr[startAfterSticky + k] {
                            match = false
                            break
                        }
                    }
                    if match {
                        bestOverlap = ov
                        break
                    }
                }
            }
            totalOverlap += bestOverlap
            let sliceStart = startAfterSticky + bestOverlap
            let sliceLen = max(0, curr.count - sliceStart)
            if sliceLen > 0 {
                slices.append(SliceSpec(frameIndex: idx, start: sliceStart, length: sliceLen))
            }
        }
        return SlicePlan(slices: slices, stickyRemoved: totalSticky, overlapRemoved: totalOverlap)
    }

    /// Computes fast FNV-1a 64-bit hash per pixel row.
    private static func rowHashes(for image: CGImage, targetSamples: Int) -> [UInt64]? {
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
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hashes = [UInt64](repeating: 0, count: h)
        let step = max(1, w / max(1, targetSamples)) * 4
        for y in 0..<h {
            var hash: UInt64 = 14695981039346656037
            let rowStart = y * bpr
            var x = 0
            while x < bpr {
                hash ^= UInt64(buf[rowStart + x])
                hash &*= 1099511628211
                hash ^= UInt64(buf[rowStart + x + 1])
                hash &*= 1099511628211
                hash ^= UInt64(buf[rowStart + x + 2])
                hash &*= 1099511628211
                x += step
            }
            hashes[y] = hash
        }
        return hashes
    }

    /// Computes fast FNV-1a 64-bit hash per pixel column.
    private static func columnHashes(for image: CGImage, targetSamples: Int) -> [UInt64]? {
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
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hashes = [UInt64](repeating: 0, count: w)
        let stepY = max(1, h / max(1, targetSamples))
        for x in 0..<w {
            var hash: UInt64 = 14695981039346656037
            let colOffset = x * 4
            var y = 0
            while y < h {
                let idx = y * bpr + colOffset
                hash ^= UInt64(buf[idx])
                hash &*= 1099511628211
                hash ^= UInt64(buf[idx + 1])
                hash &*= 1099511628211
                hash ^= UInt64(buf[idx + 2])
                hash &*= 1099511628211
                y += stepY
            }
            hashes[x] = hash
        }
        return hashes
    }
}

// MARK: - Incremental Live Scrolling Capture Session

public final class ScrollStitchSession: @unchecked Sendable {
    private struct State {
        var frames: [SpillableImageBuffer] = []
        var lastFrameHash: UInt64?
        var options: StitchOptions
    }

    private let lock: OSAllocatedUnfairLock<State>
    private let memoryPool: CaptureMemoryPool

    public init(options: StitchOptions = StitchOptions(), memoryPool: CaptureMemoryPool = .shared) {
        self.memoryPool = memoryPool
        self.lock = OSAllocatedUnfairLock(initialState: State(options: options))
    }

    deinit {
        reset()
    }

    public var frameCount: Int {
        lock.withLock { $0.frames.count }
    }

    public func latestFrame() -> CGImage? {
        let last = lock.withLock { $0.frames.last }
        return last?.materializeImage()
    }

    /// Appends a captured frame band, returning `false` when it duplicates the previous frame identically.
    @discardableResult
    public func appendFrame(_ frame: CGImage) -> Bool {
        let hash = quickFrameHash(frame)
        let isDuplicate = lock.withLock { state -> Bool in
            if let lastHash = state.lastFrameHash, lastHash == hash {
                return true
            }
            return false
        }
        guard !isDuplicate else { return false }
        let buffered = memoryPool.store(frame)
        let accepted = lock.withLock { state -> Bool in
            if let lastHash = state.lastFrameHash, lastHash == hash {
                return false
            }
            state.frames.append(buffered)
            state.lastFrameHash = hash
            return true
        }
        if !accepted {
            buffered.release()
        }
        return accepted
    }

    public func reset() {
        let old = lock.withLock { state -> [SpillableImageBuffer] in
            let frames = state.frames
            state.frames.removeAll(keepingCapacity: false)
            state.lastFrameHash = nil
            return frames
        }
        for frame in old {
            frame.release()
        }
    }

    public func finish(options: StitchOptions? = nil) -> ScrollStitchEngine.StitchResult? {
        let (buffers, resolvedOptions) = lock.withLock { ($0.frames, options ?? $0.options) }
        guard !buffers.isEmpty else { return nil }
        let images = buffers.compactMap { $0.materializeImage() }
        guard !images.isEmpty else { return nil }
        return ScrollStitchEngine.stitch(frames: images, options: resolvedOptions)
    }

    private func quickFrameHash(_ image: CGImage) -> UInt64 {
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
        let stepY = max(1, h / 24)
        let stepX = max(1, w / 24)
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
