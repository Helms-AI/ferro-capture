import Compression
import CoreGraphics
import CoreImage
import CoreText
import Darwin
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

// MARK: - Vector Annotation & Beautifier Models

public enum AnnotationKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case arrow
    case stepBadge = "step_badge"
    case rectangle
    case text
    case blurRedact = "blur_redact"
    case spotlight
    case crop
    case demoSanitize = "demo_sanitize"
    case magnifyLoupe = "magnify_loupe"

    public var id: String { rawValue }
}

public struct VectorAnnotation: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let kind: AnnotationKind
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let text: String
    public let hexColor: String
    public let strokeColorHex: String?
    public let strokeWidth: Double?
    public let fontSize: Double?
    public let magnifyZoom: Double?

    public init(
        id: String = UUID().uuidString,
        kind: AnnotationKind,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        text: String = "",
        hexColor: String = "#dc2626",
        strokeColorHex: String? = nil,
        strokeWidth: Double? = nil,
        fontSize: Double? = nil,
        magnifyZoom: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.text = text
        self.hexColor = hexColor
        self.strokeColorHex = strokeColorHex
        self.strokeWidth = strokeWidth
        self.fontSize = fontSize
        self.magnifyZoom = magnifyZoom
    }
}

// MARK: - Canvas Snap Guides & Corner Resize Hit-Testing

public enum SnapAxis: String, Codable, Sendable, Equatable {
    case vertical
    case horizontal
}

public struct SnapGuide: Codable, Sendable, Equatable {
    public let axis: SnapAxis
    public let position: Double

    public init(axis: SnapAxis, position: Double) {
        self.axis = axis
        self.position = position
    }
}

public struct SnapResult: Sendable, Equatable {
    public let rect: CGRect
    public let guides: [SnapGuide]

    public init(rect: CGRect, guides: [SnapGuide]) {
        self.rect = rect
        self.guides = guides
    }
}

public enum CanvasSnapEngine {
    public static func snap(
        rect: CGRect,
        siblings: [CGRect],
        threshold: Double = 0.015
    ) -> SnapResult {
        var snapped = rect
        var guides: [SnapGuide] = []
        let tol = max(0.0, threshold)

        var xTargets: [Double] = [0.5]
        var yTargets: [Double] = [0.5]
        for sib in siblings {
            xTargets.append(contentsOf: [Double(sib.minX), Double(sib.midX), Double(sib.maxX)])
            yTargets.append(contentsOf: [Double(sib.minY), Double(sib.midY), Double(sib.maxY)])
        }

        // Snap X (left, center, right)
        var bestDX = tol + 1.0
        var chosenXGuide: Double?
        let xEdges: [(Double, Double)] = [
            (Double(snapped.minX), 0.0),
            (Double(snapped.midX), Double(snapped.width) * 0.5),
            (Double(snapped.maxX), Double(snapped.width)),
        ]
        for (edgeVal, offset) in xEdges {
            for target in xTargets {
                let d = abs(edgeVal - target)
                if d <= tol && d < bestDX {
                    bestDX = d
                    snapped.origin.x = CGFloat(target - offset)
                    chosenXGuide = target
                }
            }
        }
        if let gx = chosenXGuide {
            guides.append(SnapGuide(axis: .vertical, position: gx))
        }

        // Snap Y (top, center, bottom)
        var bestDY = tol + 1.0
        var chosenYGuide: Double?
        let yEdges: [(Double, Double)] = [
            (Double(snapped.minY), 0.0),
            (Double(snapped.midY), Double(snapped.height) * 0.5),
            (Double(snapped.maxY), Double(snapped.height)),
        ]
        for (edgeVal, offset) in yEdges {
            for target in yTargets {
                let d = abs(edgeVal - target)
                if d <= tol && d < bestDY {
                    bestDY = d
                    snapped.origin.y = CGFloat(target - offset)
                    chosenYGuide = target
                }
            }
        }
        if let gy = chosenYGuide {
            guides.append(SnapGuide(axis: .horizontal, position: gy))
        }

        return SnapResult(rect: snapped, guides: guides)
    }
}

public enum CanvasResizeHandle: String, Codable, Sendable, Equatable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

public enum CanvasHandleHitTest {
    public static func hitTest(
        point: CGPoint,
        in rect: CGRect,
        tolerance: CGFloat = 0.025
    ) -> CanvasResizeHandle? {
        let corners: [(CanvasResizeHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
        ]
        var closest: (CanvasResizeHandle, CGFloat)?
        for (handle, corner) in corners {
            let dist = hypot(point.x - corner.x, point.y - corner.y)
            if dist <= tolerance {
                if closest == nil || dist < closest!.1 {
                    closest = (handle, dist)
                }
            }
        }
        return closest?.0
    }
}

public enum BackdropPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case crimsonSteel = "crimson_steel"
    case midnightBlue = "midnight_blue"
    case slateGraphite = "slate_graphite"
    case frostSilver = "frost_silver"
    case obsidianFlat = "obsidian_flat"

    public var id: String { rawValue }

    public var startHex: String {
        switch self {
        case .crimsonSteel: return "#273047"
        case .midnightBlue: return "#0f172a"
        case .slateGraphite: return "#1f2937"
        case .frostSilver: return "#e2e8f0"
        case .obsidianFlat: return "#0b0d12"
        }
    }

    public var endHex: String {
        switch self {
        case .crimsonSteel: return "#3a1922"
        case .midnightBlue: return "#1e3a8a"
        case .slateGraphite: return "#0f172a"
        case .frostSilver: return "#94a3b8"
        case .obsidianFlat: return "#0b0d12"
        }
    }
}

public enum StudioAspectRatio: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto = "auto"
    case r16x9 = "16:9"
    case r4x3 = "4:3"
    case r1x1 = "1:1"
    case r9x16 = "9:16"

    public var id: String { rawValue }

    public var ratio: Double? {
        switch self {
        case .auto: return nil
        case .r16x9: return 16.0 / 9.0
        case .r4x3: return 4.0 / 3.0
        case .r1x1: return 1.0
        case .r9x16: return 9.0 / 16.0
        }
    }

    public var displayLabel: String {
        switch self {
        case .auto: return "Auto · Source"
        case .r16x9: return "16 : 9 · Landscape"
        case .r4x3: return "4 : 3 · Docs"
        case .r1x1: return "1 : 1 · Square"
        case .r9x16: return "9 : 16 · Social"
        }
    }

    public static func from(displayLabel: String) -> StudioAspectRatio {
        let lower = displayLabel.lowercased().replacingOccurrences(of: " ", with: "")
        if lower.contains("16:9") { return .r16x9 }
        if lower.contains("4:3") { return .r4x3 }
        if lower.contains("1:1") { return .r1x1 }
        if lower.contains("9:16") { return .r9x16 }
        return .auto
    }
}

public struct BeautifierConfig: Codable, Sendable, Equatable {
    public var backdrop: BackdropPreset
    public var padding: Double
    public var cornerRadius: Double
    public var shadowOpacity: Double {
        didSet {
            let clamped = min(1.0, max(0.0, shadowOpacity))
            if shadowOpacity != clamped { shadowOpacity = clamped }
            if dropShadow != clamped { dropShadow = clamped }
        }
    }
    public var dropShadow: Double {
        didSet {
            let clamped = min(1.0, max(0.0, dropShadow))
            if dropShadow != clamped { dropShadow = clamped }
            if shadowOpacity != clamped { shadowOpacity = clamped }
        }
    }
    public var windowChrome: Bool
    public var aspectRatio: StudioAspectRatio?

    enum CodingKeys: String, CodingKey {
        case backdrop
        case padding
        case cornerRadius
        case shadowOpacity
        case dropShadow
        case windowChrome
        case aspectRatio
    }

    public init(
        backdrop: BackdropPreset = .crimsonSteel,
        padding: Double = 40,
        cornerRadius: Double = 12,
        shadowOpacity: Double = 0.65,
        windowChrome: Bool = true,
        dropShadow: Double? = nil,
        aspectRatio: StudioAspectRatio? = nil
    ) {
        self.backdrop = backdrop
        self.padding = padding
        self.cornerRadius = cornerRadius
        let resolvedShadow = min(1.0, max(0.0, dropShadow ?? shadowOpacity))
        self.shadowOpacity = resolvedShadow
        self.dropShadow = resolvedShadow
        self.windowChrome = windowChrome
        self.aspectRatio = aspectRatio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.backdrop = try container.decodeIfPresent(BackdropPreset.self, forKey: .backdrop) ?? .crimsonSteel
        self.padding = try container.decodeIfPresent(Double.self, forKey: .padding) ?? 40
        self.cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 12
        let legacyShadow = try container.decodeIfPresent(Double.self, forKey: .shadowOpacity)
        let explicitDrop = try container.decodeIfPresent(Double.self, forKey: .dropShadow)
        let resolvedShadow = min(1.0, max(0.0, explicitDrop ?? legacyShadow ?? 0.65))
        self.shadowOpacity = resolvedShadow
        self.dropShadow = resolvedShadow
        self.windowChrome = try container.decodeIfPresent(Bool.self, forKey: .windowChrome) ?? true
        self.aspectRatio = try container.decodeIfPresent(StudioAspectRatio.self, forKey: .aspectRatio)
    }
}

// MARK: - High-Performance Off-Main-Thread CoreGraphics Renderer

public enum ImageStudioRenderer {
    public static let supportsNativeWebPEncoding: Bool = {
        let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return supported.contains("org.webmproject.webp") || supported.contains("public.webp")
    }()

    public static var smallFormatDisplayLabel: String {
        supportsNativeWebPEncoding ? "WebP" : "HEIC (Small)"
    }

    public enum ExportFormat: String, Sendable, CaseIterable {
        case png
        case pngOptimized = "png_optimized"
        case webp
        case heic
        case jpeg
        case pdf

        public static func from(displayLabel: String) -> ExportFormat {
            let lower = displayLabel.lowercased()
            if lower.contains("png") && lower.contains("opt") { return .pngOptimized }
            if lower.contains("webp") { return .webp }
            if lower.contains("heic") { return .heic }
            if lower.contains("jpg") || lower.contains("jpeg") { return .jpeg }
            if lower.contains("pdf") { return .pdf }
            return .png
        }
    }

    public struct EncodedImage: Sendable, Equatable {
        public let data: Data
        public let fileExtension: String
        public let utiIdentifier: String
        public let isFallback: Bool

        public init(data: Data, fileExtension: String, utiIdentifier: String, isFallback: Bool) {
            self.data = data
            self.fileExtension = fileExtension
            self.utiIdentifier = utiIdentifier
            self.isFallback = isFallback
        }
    }

    // Lazily initialize CIContext on first pixelate call to keep idle RSS low.
    // CIContext is documented thread-safe; guard lazy init with NSLock for Swift 6.0 Sendable compatibility.
    private final class LazyCIContextBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: CIContext?

        func get() -> CIContext {
            lock.lock()
            defer { lock.unlock() }
            if let cached { return cached }
            let created = CIContext(options: [.cacheIntermediates: false])
            cached = created
            return created
        }
    }

    private static let ciContextBox = LazyCIContextBox()

    private static func sharedCIContext() -> CIContext {
        ciContextBox.get()
    }

    public static func loadCGImage(fromPath path: String) -> CGImage? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else { return nil }
        let url = URL(fileURLWithPath: trimmed)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Backwards-compatible 1× render entrypoint.
    public static func render(
        source: CGImage,
        annotations: [VectorAnnotation],
        config: BeautifierConfig
    ) -> CGImage? {
        render(source: source, annotations: annotations, config: config, cropNormalized: nil, scale: 1.0)
    }

    /// Full render entrypoint supporting optional normalized top-left crop rect and scale factor (e.g., 1× / 2×).
    public static func render(
        source: CGImage,
        annotations: [VectorAnnotation],
        config: BeautifierConfig,
        cropNormalized: CGRect?,
        scale: Double
    ) -> CGImage? {
        let clampedScale = max(0.5, min(3.0, scale))
        let workingSource: CGImage = {
            guard let crop = cropNormalized else { return source }
            let nx = max(0.0, min(0.95, Double(crop.origin.x)))
            let ny = max(0.0, min(0.95, Double(crop.origin.y)))
            let nw = max(0.05, min(1.0 - nx, Double(crop.size.width)))
            let nh = max(0.05, min(1.0 - ny, Double(crop.size.height)))
            let pxRect = CGRect(
                x: floor(nx * Double(source.width)),
                y: floor(ny * Double(source.height)),
                width: max(16, floor(nw * Double(source.width))),
                height: max(16, floor(nh * Double(source.height)))
            ).integral
            return source.cropping(to: pxRect) ?? source
        }()

        let pad = Int((max(0, config.padding) * clampedScale).rounded())
        let chromeH = config.windowChrome ? Int((28.0 * clampedScale).rounded()) : 0
        let drawW = max(1, Int((Double(workingSource.width) * clampedScale).rounded()))
        let drawH = max(1, Int((Double(workingSource.height) * clampedScale).rounded()))
        let minOutW = drawW + pad * 2
        let minOutH = drawH + pad * 2 + chromeH

        let outW: Int
        let outH: Int
        if let targetRatio = config.aspectRatio?.ratio, targetRatio > 0 {
            let currentRatio = Double(minOutW) / Double(max(1, minOutH))
            if currentRatio < targetRatio {
                outH = minOutH
                outW = max(minOutW, Int((Double(outH) * targetRatio).rounded()))
            } else {
                outW = minOutW
                outH = max(minOutH, Int((Double(outW) / targetRatio).rounded()))
            }
        } else {
            outW = minOutW
            outH = minOutH
        }
        guard outW > 0, outH > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: outW,
                  height: outH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let s = CGFloat(clampedScale)

        // 1. Gradient backdrop
        let c0 = cgColor(hex: config.backdrop.startHex, alpha: 1.0, space: colorSpace)
        let c1 = cgColor(hex: config.backdrop.endHex, alpha: 1.0, space: colorSpace)
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: outH),
                end: CGPoint(x: outW, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        let cardTotalH = drawH + chromeH
        let cardX = (CGFloat(outW) - CGFloat(drawW)) * 0.5
        let cardY = (CGFloat(outH) - CGFloat(cardTotalH)) * 0.5
        let cardRect = CGRect(x: cardX, y: cardY, width: CGFloat(drawW), height: CGFloat(cardTotalH))
        let radius = CGFloat(max(0, config.cornerRadius)) * s
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 2. Shadow + clipped card
        ctx.saveGState()
        let effectiveShadow = min(1.0, max(0.0, config.dropShadow))
        if effectiveShadow > 0.01 {
            ctx.setShadow(
                offset: CGSize(width: 0, height: -10 * s),
                blur: 24 * s,
                color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, CGFloat(effectiveShadow)])
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(cgColor(hex: "#10151f", alpha: 1.0, space: colorSpace))
            ctx.fillPath()
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        if config.windowChrome {
            let barRect = CGRect(x: cardRect.minX, y: cardRect.maxY - CGFloat(chromeH), width: cardRect.width, height: CGFloat(chromeH))
            ctx.setFillColor(cgColor(hex: "#19202e", alpha: 1.0, space: colorSpace))
            ctx.fill(barRect)
            let dots = ["#ff5f57", "#febc2e", "#28c840"]
            for (idx, hex) in dots.enumerated() {
                ctx.setFillColor(cgColor(hex: hex, alpha: 1.0, space: colorSpace))
                let d: CGFloat = 9 * s
                ctx.fillEllipse(in: CGRect(x: barRect.minX + 12 * s + CGFloat(idx * 16) * s, y: barRect.midY - d * 0.5, width: d, height: d))
            }
            ctx.setFillColor(cgColor(hex: "#ffffff", alpha: 0.06, space: colorSpace))
            ctx.fill(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: max(1, 1 * s)))
        }

        let imgRect = CGRect(x: cardRect.minX, y: cardRect.minY, width: CGFloat(drawW), height: CGFloat(drawH))
        ctx.draw(workingSource, in: imgRect)

        // 3. Vector annotations (normalized top-left coordinates relative to image rect)
        for ann in annotations {
            let rawX = imgRect.minX + CGFloat(ann.x) * imgRect.width
            let rawY = imgRect.maxY - CGFloat(ann.y + ann.height) * imgRect.height
            let rw = max(12 * s, CGFloat(abs(ann.width)) * imgRect.width)
            let rh = max(12 * s, CGFloat(abs(ann.height)) * imgRect.height)
            let rect = CGRect(x: rawX, y: rawY, width: rw, height: rh)
            let accent = cgColor(hex: ann.hexColor, alpha: 1.0, space: colorSpace)

            switch ann.kind {
            case .rectangle:
                let boxPath = CGPath(roundedRect: rect, cornerWidth: 4 * s, cornerHeight: 4 * s, transform: nil)
                ctx.setFillColor(cgColor(hex: ann.hexColor, alpha: 0.08, space: colorSpace))
                ctx.addPath(boxPath)
                ctx.fillPath()
                ctx.setStrokeColor(accent)
                ctx.setLineWidth(2.5 * s)
                ctx.addPath(boxPath)
                ctx.strokePath()

            case .arrow:
                let start = CGPoint(
                    x: imgRect.minX + CGFloat(ann.x) * imgRect.width,
                    y: imgRect.maxY - CGFloat(ann.y) * imgRect.height
                )
                let end = CGPoint(
                    x: imgRect.minX + CGFloat(ann.x + ann.width) * imgRect.width,
                    y: imgRect.maxY - CGFloat(ann.y + ann.height) * imgRect.height
                )
                drawArrow(ctx: ctx, from: start, to: end, color: accent, scale: s)

            case .stepBadge:
                let d: CGFloat = 26 * s
                let badgeRect = CGRect(x: rect.minX, y: rect.maxY - d, width: d, height: d)
                ctx.setFillColor(accent)
                ctx.fillEllipse(in: badgeRect)
                ctx.setStrokeColor(cgColor(hex: "#ffffff", alpha: 0.92, space: colorSpace))
                ctx.setLineWidth(1.8 * s)
                ctx.strokeEllipse(in: badgeRect)
                let badgeText = ann.text.isEmpty ? "1" : ann.text
                drawCenteredText(
                    ctx: ctx,
                    text: badgeText,
                    in: badgeRect,
                    fontSize: 12 * s,
                    color: cgColor(hex: "#ffffff", alpha: 1.0, space: colorSpace),
                    bold: true
                )

            case .blurRedact:
                drawPixelatedRedact(
                    ctx: ctx,
                    source: workingSource,
                    normRect: CGRect(x: ann.x, y: ann.y, width: max(0.02, abs(ann.width)), height: max(0.02, abs(ann.height))),
                    destRect: rect,
                    space: colorSpace,
                    scale: s
                )

            case .spotlight:
                ctx.saveGState()
                let cutout = CGMutablePath()
                cutout.addRect(imgRect)
                cutout.addRoundedRect(in: rect, cornerWidth: 6 * s, cornerHeight: 6 * s)
                ctx.addPath(cutout)
                ctx.setFillColor(cgColor(hex: "#000000", alpha: 0.42, space: colorSpace))
                ctx.fillPath(using: .evenOdd)
                ctx.restoreGState()
                let borderPath = CGPath(roundedRect: rect, cornerWidth: 6 * s, cornerHeight: 6 * s, transform: nil)
                ctx.setStrokeColor(accent)
                ctx.setLineWidth(2.0 * s)
                ctx.addPath(borderPath)
                ctx.strokePath()

            case .crop:
                ctx.saveGState()
                let outer = CGMutablePath()
                outer.addRect(imgRect)
                outer.addRect(rect)
                ctx.addPath(outer)
                ctx.setFillColor(cgColor(hex: "#000000", alpha: 0.35, space: colorSpace))
                ctx.fillPath(using: .evenOdd)
                ctx.setStrokeColor(cgColor(hex: "#f1f5f9", alpha: 0.9, space: colorSpace))
                ctx.setLineWidth(1.5 * s)
                ctx.setLineDash(phase: 0, lengths: [6 * s, 4 * s])
                ctx.stroke(rect)
                ctx.restoreGState()

            case .demoSanitize:
                let pillPath = CGPath(roundedRect: rect, cornerWidth: 4 * s, cornerHeight: 4 * s, transform: nil)
                ctx.setFillColor(cgColor(hex: "#172033", alpha: 0.98, space: colorSpace))
                ctx.addPath(pillPath)
                ctx.fillPath()
                ctx.setStrokeColor(cgColor(hex: "#34d399", alpha: 0.92, space: colorSpace))
                ctx.setLineWidth(1.5 * s)
                ctx.addPath(pillPath)
                ctx.strokePath()
                let replacement = ann.text.isEmpty ? "alex@example.dev" : ann.text
                drawCenteredText(
                    ctx: ctx,
                    text: replacement,
                    in: rect.insetBy(dx: 6 * s, dy: 2 * s),
                    fontSize: max(9 * s, min(12 * s, rect.height * 0.45)),
                    color: cgColor(hex: "#34d399", alpha: 1.0, space: colorSpace),
                    bold: false
                )

            case .text:
                let label = ann.text.isEmpty ? "Callout" : ann.text
                let fontSize = CGFloat(ann.fontSize ?? 11.5) * s
                let pillH = max(24 * s, min(rect.height, max(34 * s, fontSize * 2.2)))
                let estW = max(72 * s, CGFloat(label.count) * fontSize * 0.65 + 20 * s)
                let pillW = min(imgRect.maxX - rect.minX, max(min(rect.width, estW), min(estW, imgRect.width * 0.65)))
                let pillRect = CGRect(x: rect.minX, y: rect.maxY - pillH, width: pillW, height: pillH)
                let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 5 * s, cornerHeight: 5 * s, transform: nil)
                ctx.setFillColor(accent)
                ctx.addPath(pillPath)
                ctx.fillPath()
                drawCenteredText(
                    ctx: ctx,
                    text: label,
                    in: pillRect.insetBy(dx: 8 * s, dy: 2 * s),
                    fontSize: fontSize,
                    color: cgColor(hex: "#ffffff", alpha: 1.0, space: colorSpace),
                    bold: true
                )

            case .magnifyLoupe:
                let zoom = max(1.25, min(6.0, ann.magnifyZoom ?? 2.0))
                let diameter = min(rect.width, rect.height)
                let loupeRect = CGRect(
                    x: rect.midX - diameter * 0.5,
                    y: rect.midY - diameter * 0.5,
                    width: diameter,
                    height: diameter
                )
                let cxNorm = ann.x + abs(ann.width) * 0.5
                let cyNorm = ann.y + abs(ann.height) * 0.5
                let sampleWNorm = max(0.02, abs(ann.width) / zoom)
                let sampleHNorm = max(0.02, abs(ann.height) / zoom)
                let sx = max(0, min(workingSource.width - 2, Int(((cxNorm - sampleWNorm * 0.5) * Double(workingSource.width)).rounded())))
                let sy = max(0, min(workingSource.height - 2, Int(((cyNorm - sampleHNorm * 0.5) * Double(workingSource.height)).rounded())))
                let sw = max(2, min(workingSource.width - sx, Int((sampleWNorm * Double(workingSource.width)).rounded())))
                let sh = max(2, min(workingSource.height - sy, Int((sampleHNorm * Double(workingSource.height)).rounded())))

                ctx.saveGState()
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -4 * s),
                    blur: 12 * s,
                    color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.45])
                )
                ctx.setFillColor(cgColor(hex: "#0f172a", alpha: 1.0, space: colorSpace))
                ctx.fillEllipse(in: loupeRect)
                ctx.restoreGState()

                ctx.saveGState()
                ctx.addEllipse(in: loupeRect)
                ctx.clip()
                if let magnified = workingSource.cropping(to: CGRect(x: sx, y: sy, width: sw, height: sh)) {
                    ctx.draw(magnified, in: loupeRect)
                }
                ctx.restoreGState()

                let strokeHex = ann.strokeColorHex ?? ann.hexColor
                let strokeW = CGFloat(ann.strokeWidth ?? 2.5) * s
                ctx.setStrokeColor(cgColor(hex: strokeHex, alpha: 0.95, space: colorSpace))
                ctx.setLineWidth(strokeW)
                ctx.strokeEllipse(in: loupeRect)
            }
        }

        // Crisp card hairline border
        ctx.addPath(cardPath)
        ctx.setStrokeColor(cgColor(hex: "#ffffff", alpha: 0.08, space: colorSpace))
        ctx.setLineWidth(max(1, 1 * s))
        ctx.strokePath()
        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// Backwards-compatible raw Data encoder.
    public static func encode(_ image: CGImage, format: ExportFormat) -> Data? {
        encodeWithMetadata(image, format: format)?.data
    }

    /// Encodes image returning exact data, file extension, UTI, and fallback indicator.
    public static func encodeWithMetadata(
        _ image: CGImage,
        format: ExportFormat,
        compressionQuality: Double = 0.90
    ) -> EncodedImage? {
        let data = NSMutableData()
        switch format {
        case .png:
            let uti = UTType.png.identifier
            guard let dest = CGImageDestinationCreateWithData(data, uti as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return EncodedImage(data: data as Data, fileExtension: "png", utiIdentifier: uti, isFallback: false)

        case .pngOptimized:
            if let opt = PngOptimizer.optimize(image) {
                return EncodedImage(data: opt, fileExtension: "png", utiIdentifier: UTType.png.identifier, isFallback: false)
            }
            return encodeWithMetadata(image, format: .png, compressionQuality: compressionQuality)

        case .jpeg:
            let uti = UTType.jpeg.identifier
            guard let dest = CGImageDestinationCreateWithData(data, uti as CFString, 1, nil) else { return nil }
            let opts = [kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, compressionQuality))] as CFDictionary
            CGImageDestinationAddImage(dest, image, opts)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return EncodedImage(data: data as Data, fileExtension: "jpg", utiIdentifier: uti, isFallback: false)

        case .webp:
            if let webpData = WebPEncoder.encodeLossless(image) {
                return EncodedImage(data: webpData, fileExtension: "webp", utiIdentifier: "org.webmproject.webp", isFallback: false)
            }
            return encodeWithMetadata(image, format: .heic, compressionQuality: compressionQuality)

        case .heic:
            let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
            let heicUti = UTType.heic.identifier
            if supported.contains(heicUti) {
                let heicData = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(heicData, heicUti as CFString, 1, nil) {
                    let opts = [kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, compressionQuality))] as CFDictionary
                    CGImageDestinationAddImage(dest, image, opts)
                    if CGImageDestinationFinalize(dest) {
                        return EncodedImage(data: heicData as Data, fileExtension: "heic", utiIdentifier: heicUti, isFallback: false)
                    }
                }
            }
            guard let jpeg = encodeWithMetadata(image, format: .jpeg, compressionQuality: compressionQuality) else { return nil }
            return EncodedImage(data: jpeg.data, fileExtension: "jpg", utiIdentifier: jpeg.utiIdentifier, isFallback: true)

        case .pdf:
            var mediaBox = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let pdf = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
            pdf.beginPDFPage(nil)
            pdf.draw(image, in: mediaBox)
            pdf.endPDFPage()
            pdf.closePDF()
            return EncodedImage(data: data as Data, fileExtension: "pdf", utiIdentifier: UTType.pdf.identifier, isFallback: false)
        }
    }

    private static func drawArrow(ctx: CGContext, from start: CGPoint, to end: CGPoint, color: CGColor, scale s: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        guard len > 2 else { return }
        let angle = atan2(dy, dx)
        let headLen = min(len * 0.45, 13 * s)
        let headWidth = 6.5 * s
        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLen * 0.72, y: end.y - sin(angle) * headLen * 0.72)

        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(3.0 * s)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let p1 = CGPoint(
            x: end.x - headLen * cos(angle) + headWidth * sin(angle),
            y: end.y - headLen * sin(angle) - headWidth * cos(angle)
        )
        let p2 = CGPoint(
            x: end.x - headLen * cos(angle) - headWidth * sin(angle),
            y: end.y - headLen * sin(angle) + headWidth * cos(angle)
        )
        ctx.setFillColor(color)
        ctx.move(to: end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawPixelatedRedact(
        ctx: CGContext,
        source: CGImage,
        normRect: CGRect,
        destRect: CGRect,
        space: CGColorSpace,
        scale s: CGFloat
    ) {
        let sx = max(0, min(source.width - 1, Int((normRect.origin.x * Double(source.width)).rounded())))
        let sy = max(0, min(source.height - 1, Int((normRect.origin.y * Double(source.height)).rounded())))
        let sw = max(4, min(source.width - sx, Int((normRect.size.width * Double(source.width)).rounded())))
        let sh = max(4, min(source.height - sy, Int((normRect.size.height * Double(source.height)).rounded())))

        var drewPixels = false
        if let crop = source.cropping(to: CGRect(x: sx, y: sy, width: sw, height: sh)),
           let filter = CIFilter(name: "CIPixellate") {
            let inputCI = CIImage(cgImage: crop)
            filter.setValue(inputCI, forKey: kCIInputImageKey)
            filter.setValue(max(6.0, Double(min(sw, sh)) * 0.24), forKey: kCIInputScaleKey)
            if let outCI = filter.outputImage,
               let pixelated = sharedCIContext().createCGImage(outCI, from: inputCI.extent) {
                ctx.saveGState()
                let clipPath = CGPath(roundedRect: destRect, cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil)
                ctx.addPath(clipPath)
                ctx.clip()
                ctx.draw(pixelated, in: destRect)
                ctx.restoreGState()
                drewPixels = true
            }
        }
        if !drewPixels {
            ctx.setFillColor(cgColor(hex: "#1e293b", alpha: 0.96, space: space))
            ctx.fill(destRect)
        }
        let border = CGPath(roundedRect: destRect, cornerWidth: 3 * s, cornerHeight: 3 * s, transform: nil)
        ctx.setStrokeColor(cgColor(hex: "#fbbf24", alpha: 0.85, space: space))
        ctx.setLineWidth(1.5 * s)
        ctx.addPath(border)
        ctx.strokePath()
    }

    private static func drawCenteredText(ctx: CGContext, text: String, in rect: CGRect, fontSize: CGFloat, color: CGColor, bold: Bool) {
        let fontName = bold ? "HelveticaNeue-Bold" : "Menlo-Regular"
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ]
        guard let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let x = rect.midX - width * 0.5
        let y = rect.midY - (ascent - descent) * 0.5
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawLeftText(ctx: CGContext, text: String, at origin: CGPoint, fontSize: CGFloat, color: CGColor, bold: Bool) {
        let fontName = bold ? "HelveticaNeue-Bold" : "Menlo-Regular"
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ]
        guard let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = origin
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Combines multiple images vertically or horizontally with zero external deps.
    public static func stitch(_ images: [CGImage], vertical: Bool = true, spacing: Int = 8) -> CGImage? {
        guard !images.isEmpty else { return nil }
        if images.count == 1 { return images[0] }
        let outW: Int
        let outH: Int
        if vertical {
            outW = images.map(\.width).max() ?? 1
            outH = images.reduce(0) { $0 + $1.height } + spacing * (images.count - 1)
        } else {
            outW = images.reduce(0) { $0 + $1.width } + spacing * (images.count - 1)
            outH = images.map(\.height).max() ?? 1
        }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.setFillColor(cgColor(hex: "#0b0d12", alpha: 1.0, space: cs))
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

        var cursor = vertical ? outH : 0
        for img in images {
            if vertical {
                cursor -= img.height
                ctx.draw(img, in: CGRect(x: 0, y: cursor, width: img.width, height: img.height))
                cursor -= spacing
            } else {
                ctx.draw(img, in: CGRect(x: cursor, y: 0, width: img.width, height: img.height))
                cursor += img.width + spacing
            }
        }
        return ctx.makeImage()
    }

    public static func makeSolidTestImage(width: Int, height: Int, hex: String = "#1c212e") -> CGImage? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.setFillColor(cgColor(hex: hex, alpha: 1.0, space: cs))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func cgColor(hex: String, alpha: CGFloat, space: CGColorSpace) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&v)
        let r = CGFloat((v >> 16) & 0xFF) / 255.0
        let g = CGFloat((v >> 8) & 0xFF) / 255.0
        let b = CGFloat(v & 0xFF) / 255.0
        return CGColor(colorSpace: space, components: [r, g, b, alpha]) ?? CGColor(gray: 0.1, alpha: alpha)
    }
}

// MARK: - Lossless WebP (VP8L) Encoder (ImageIO -> allowlisted cwebp -> Pure Swift RIFF/VP8L)

public enum WebPEncoder {
    private static let allowlistedCwebpPaths = [
        "/opt/homebrew/bin/cwebp",
        "/usr/local/bin/cwebp",
        "/usr/bin/cwebp",
    ]

    private static let codeLengthOrder: [Int] = [
        17, 18, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ]

    public static func encodeLossless(_ image: CGImage) -> Data? {
        // 1. Native ImageIO WebP destination if available on this OS
        let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        if let webpUTI = ["org.webmproject.webp", "public.webp"].first(where: { supported.contains($0) }) {
            let out = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(out, webpUTI as CFString, 1, nil) {
                let opts = [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary
                CGImageDestinationAddImage(dest, image, opts)
                if CGImageDestinationFinalize(dest) {
                    return out as Data
                }
            }
        }
        // 2. Allowlisted external cwebp binary (lossless)
        if let cwebpData = encodeViaAllowlistedCwebp(image) {
            return cwebpData
        }
        // 3. Zero-dependency pure-Swift RIFF/VP8L lossless encoder
        return encodeLosslessPureSwift(image)
    }

    private static func encodeViaAllowlistedCwebp(_ image: CGImage) -> Data? {
        guard let cwebpPath = allowlistedCwebpPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let pngData = ImageStudioRenderer.encode(image, format: .png) else {
            return nil
        }
        let id = UUID().uuidString
        let inURL = FileManager.default.temporaryDirectory.appendingPathComponent("fc-webp-in-\(id).png")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("fc-webp-out-\(id).webp")
        defer {
            try? FileManager.default.removeItem(at: inURL)
            try? FileManager.default.removeItem(at: outURL)
        }
        guard (try? pngData.write(to: inURL, options: .atomic)) != nil else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cwebpPath)
        proc.arguments = ["-lossless", "-q", "100", "-quiet", inURL.path, "-o", outURL.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return try Data(contentsOf: outURL)
        } catch {
            return nil
        }
    }

    /// Zero-dependency pure-Swift RIFF/VP8L lossless encoder (RFC 9649).
    public static func encodeLosslessPureSwift(_ image: CGImage) -> Data? {
        let width = image.width
        let height = image.height
        guard width >= 1, width <= 16384, height >= 1, height <= 16384 else { return nil }
        guard let rgba = ImagePixelIO.extractUnpremultipliedRGBA(image) else { return nil }

        let pixelCount = width * height
        var greens = [UInt8](repeating: 0, count: pixelCount)
        var reds = [UInt8](repeating: 0, count: pixelCount)
        var blues = [UInt8](repeating: 0, count: pixelCount)
        var alphas = [UInt8](repeating: 0, count: pixelCount)
        var hasAlpha = false
        for i in 0..<pixelCount {
            let o = i * 4
            reds[i] = rgba[o]
            greens[i] = rgba[o + 1]
            blues[i] = rgba[o + 2]
            let a = rgba[o + 3]
            alphas[i] = a
            if a != 255 { hasAlpha = true }
        }

        var bw = LsbBitWriter()
        // VP8L 5-byte header
        bw.writeBits(0x2F, count: 8)
        bw.writeBits(UInt64(width - 1), count: 14)
        bw.writeBits(UInt64(height - 1), count: 14)
        bw.writeBits(hasAlpha ? 1 : 0, count: 1)
        bw.writeBits(0, count: 3) // version = 0

        // No transforms, no color cache, no meta prefix codes
        bw.writeBits(0, count: 1)
        bw.writeBits(0, count: 1)
        bw.writeBits(0, count: 1)

        // Emit 5 prefix code trees: Green (280), Red (256), Blue (256), Alpha (256), Distance (40)
        let gTree = ChannelTree.build(values: greens, alphabetSize: 280)
        let rTree = ChannelTree.build(values: reds, alphabetSize: 256)
        let bTree = ChannelTree.build(values: blues, alphabetSize: 256)
        let aTree = ChannelTree.build(values: alphas, alphabetSize: 256)
        let dTree = ChannelTree.singleSymbol(0)

        gTree.writeHeader(to: &bw)
        rTree.writeHeader(to: &bw)
        bTree.writeHeader(to: &bw)
        aTree.writeHeader(to: &bw)
        dTree.writeHeader(to: &bw)

        // Emit ARGB pixels in G, R, B, A order
        for i in 0..<pixelCount {
            gTree.writeSymbol(greens[i], to: &bw)
            rTree.writeSymbol(reds[i], to: &bw)
            bTree.writeSymbol(blues[i], to: &bw)
            aTree.writeSymbol(alphas[i], to: &bw)
        }

        let vp8lPayload = bw.finishBytes()
        let chunkSize = UInt32(vp8lPayload.count)
        let padByte = (vp8lPayload.count & 1) == 1
        let riffPayloadSize = UInt32(4 + 8 + vp8lPayload.count + (padByte ? 1 : 0))

        var out = Data()
        out.reserveCapacity(Int(riffPayloadSize) + 8)
        out.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        out.appendUInt32LE(riffPayloadSize)
        out.append(contentsOf: [0x57, 0x45, 0x42, 0x50]) // "WEBP"
        out.append(contentsOf: [0x56, 0x50, 0x38, 0x4C]) // "VP8L"
        out.appendUInt32LE(chunkSize)
        out.append(vp8lPayload)
        if padByte { out.append(0) }
        return out
    }

    private enum ChannelTree {
        case single(UInt8)
        case two(UInt8, UInt8)
        case flat8Bit

        static func singleSymbol(_ value: UInt8) -> ChannelTree {
            .single(value)
        }

        static func build(values: [UInt8], alphabetSize: Int) -> ChannelTree {
            _ = alphabetSize
            guard let first = values.first else { return .single(0) }
            var second: UInt8?
            for v in values {
                if v != first {
                    if let s = second {
                        if v != s { return .flat8Bit }
                    } else {
                        second = v
                    }
                }
            }
            if let second {
                return .two(first, second)
            }
            return .single(first)
        }

        func writeHeader(to bw: inout LsbBitWriter) {
            switch self {
            case .single(let sym):
                bw.writeBits(1, count: 1) // simple code
                bw.writeBits(0, count: 1) // 1 symbol
                bw.writeBits(1, count: 1) // 8-bit symbol
                bw.writeBits(UInt64(sym), count: 8)
            case .two(let s0, let s1):
                bw.writeBits(1, count: 1) // simple code
                bw.writeBits(1, count: 1) // 2 symbols
                bw.writeBits(1, count: 1) // first symbol is 8-bit
                bw.writeBits(UInt64(s0), count: 8)
                bw.writeBits(UInt64(s1), count: 8)
            case .flat8Bit:
                // Normal prefix code where symbols 0..<256 all have code length 8 (canonical, Kraft sum = 1.0)
                bw.writeBits(0, count: 1) // normal code
                // num_code_lengths = 11 -> covers through codeLengthOrder[10] == 8
                bw.writeBits(UInt64(11 - 4), count: 4)
                for idx in 0..<11 {
                    let sym = WebPEncoder.codeLengthOrder[idx]
                    let len: UInt64 = (sym == 0 || sym == 8) ? 1 : 0
                    bw.writeBits(len, count: 3)
                }
                // use_max_symbol = 1, max_symbol = 256 (0..<256 encoded)
                bw.writeBits(1, count: 1)
                bw.writeBits(3, count: 3) // length_nbits = 2 + 2*3 = 8 bits
                bw.writeBits(UInt64(256 - 2), count: 8)
                // Code length alphabet has {0 -> code 0, 8 -> code 1}
                for _ in 0..<256 {
                    bw.writeBits(1, count: 1) // length = 8
                }
            }
        }

        func writeSymbol(_ value: UInt8, to bw: inout LsbBitWriter) {
            switch self {
            case .single:
                break
            case .two(let s0, _):
                bw.writeBits(value == s0 ? 0 : 1, count: 1)
            case .flat8Bit:
                // Canonical MSB-first code for symbol `v` in flat 8-bit tree is `v`; VP8L writes bits LSB-first -> bit-reverse.
                var reversed: UInt64 = 0
                var v = UInt64(value)
                for _ in 0..<8 {
                    reversed = (reversed << 1) | (v & 1)
                    v >>= 1
                }
                bw.writeBits(reversed, count: 8)
            }
        }
    }

    private struct LsbBitWriter {
        private var bytes: [UInt8] = []
        private var accumulator: UInt64 = 0
        private var bitCount: Int = 0

        mutating func writeBits(_ value: UInt64, count: Int) {
            accumulator |= (value & ((UInt64(1) << count) - 1)) << bitCount
            bitCount += count
            while bitCount >= 8 {
                bytes.append(UInt8(accumulator & 0xFF))
                accumulator >>= 8
                bitCount -= 8
            }
        }

        mutating func finishBytes() -> Data {
            if bitCount > 0 {
                bytes.append(UInt8(accumulator & 0xFF))
                accumulator = 0
                bitCount = 0
            }
            return Data(bytes)
        }
    }
}

// MARK: - Lossless PNG Optimizer (Exact Palette Quantization + Ancillary Chunk Strip)

public enum PngOptimizer {
    public static func optimize(_ image: CGImage) -> Data? {
        guard let baseline = ImageStudioRenderer.encode(image, format: .png) else { return nil }
        guard let rgba = ImagePixelIO.extractUnpremultipliedRGBA(image) else { return baseline }

        let width = image.width
        let height = image.height
        let pixelCount = width * height

        // Build exact palette if image has <= 256 unique RGBA colors
        var colorToIndex: [UInt32: UInt8] = [:]
        var palette: [(UInt8, UInt8, UInt8, UInt8)] = []
        var indices = [UInt8](repeating: 0, count: pixelCount)
        var hasTransparency = false
        var canPalette = true

        for i in 0..<pixelCount {
            let o = i * 4
            let r = rgba[o]
            let g = rgba[o + 1]
            let b = rgba[o + 2]
            let a = rgba[o + 3]
            let key = (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | UInt32(a)
            if let existing = colorToIndex[key] {
                indices[i] = existing
            } else {
                if palette.count >= 256 {
                    canPalette = false
                    break
                }
                let idx = UInt8(palette.count)
                colorToIndex[key] = idx
                palette.append((r, g, b, a))
                indices[i] = idx
                if a < 255 { hasTransparency = true }
            }
        }

        if canPalette, !palette.isEmpty {
            var rawScanlines = Data()
            rawScanlines.reserveCapacity(height * (1 + width))
            for y in 0..<height {
                rawScanlines.append(0) // filter type 0 (None)
                let start = y * width
                rawScanlines.append(contentsOf: indices[start..<(start + width)])
            }
            if let idat = zlibCompress(rawScanlines) {
                var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
                var ihdr = Data()
                ihdr.appendUInt32BE(UInt32(width))
                ihdr.appendUInt32BE(UInt32(height))
                ihdr.append(contentsOf: [8, 3, 0, 0, 0]) // 8-bit indexed palette
                appendChunk(type: [0x49, 0x48, 0x44, 0x52], payload: ihdr, to: &png)

                var plte = Data()
                plte.reserveCapacity(palette.count * 3)
                for (r, g, b, _) in palette {
                    plte.append(contentsOf: [r, g, b])
                }
                appendChunk(type: [0x50, 0x4C, 0x54, 0x45], payload: plte, to: &png)

                if hasTransparency {
                    let trns = Data(palette.map { $0.3 })
                    appendChunk(type: [0x74, 0x52, 0x4E, 0x53], payload: trns, to: &png)
                }

                appendChunk(type: [0x49, 0x44, 0x41, 0x54], payload: idat, to: &png)
                appendChunk(type: [0x49, 0x45, 0x4E, 0x44], payload: Data(), to: &png)

                if png.count <= baseline.count {
                    return png
                }
            }
        }

        // Fall back to baseline PNG with ancillary chunks stripped
        let stripped = stripAncillaryChunks(from: baseline)
        return stripped.count <= baseline.count ? stripped : baseline
    }

    private static let criticalChunks: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND", "tRNS"]

    private static func stripAncillaryChunks(from png: Data) -> Data {
        let sig = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        guard png.count >= 8, png.prefix(8) == sig else { return png }
        var out = sig
        var offset = 8
        let bytes = [UInt8](png)
        while offset + 12 <= bytes.count {
            let length = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
            guard length >= 0, offset + 12 + length <= bytes.count else { return png }
            let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
            let typeStr = String(bytes: typeBytes, encoding: .ascii) ?? ""
            if criticalChunks.contains(typeStr) {
                out.append(contentsOf: bytes[offset..<(offset + 12 + length)])
            }
            offset += 12 + length
            if typeStr == "IEND" { break }
        }
        return out
    }

    private static func zlibCompress(_ input: Data) -> Data? {
        let srcBytes = [UInt8](input)
        let dstCap = max(128, srcBytes.count + 64)
        var dst = [UInt8](repeating: 0, count: dstCap)
        let compressedSize = srcBytes.withUnsafeBytes { srcPtr -> Int in
            guard let base = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return dst.withUnsafeMutableBufferPointer { dstBuf in
                guard let dstBase = dstBuf.baseAddress else { return 0 }
                return compression_encode_buffer(dstBase, dstCap, base, srcBytes.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard compressedSize > 0 else { return nil }
        var out = Data()
        out.reserveCapacity(compressedSize + 6)
        out.append(contentsOf: [0x78, 0x9C]) // zlib header (deflate, 32K window, default level)
        out.append(contentsOf: dst.prefix(compressedSize))
        out.appendUInt32BE(adler32(srcBytes))
        return out
    }

    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for b in bytes {
            s1 = (s1 + UInt32(b)) % 65521
            s2 = (s2 + s1) % 65521
        }
        return (s2 << 16) | s1
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { n in
            var c = UInt32(n)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in bytes {
            let idx = Int((c ^ UInt32(b)) & 0xFF)
            c = crcTable[idx] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }

    private static func appendChunk(type: [UInt8], payload: Data, to out: inout Data) {
        out.appendUInt32BE(UInt32(payload.count))
        var body = [UInt8]()
        body.reserveCapacity(4 + payload.count)
        body.append(contentsOf: type)
        body.append(contentsOf: payload)
        out.append(contentsOf: body)
        out.appendUInt32BE(crc32(body))
    }
}

private enum ImagePixelIO {
    static func extractUnpremultipliedRGBA(_ image: CGImage) -> [UInt8]? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &buf,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: w * 4,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Int(buf[i + 3])
            if a > 0 && a < 255 {
                buf[i] = UInt8(min(255, (Int(buf[i]) * 255 + a / 2) / a))
                buf[i + 1] = UInt8(min(255, (Int(buf[i + 1]) * 255 + a / 2) / a))
                buf[i + 2] = UInt8(min(255, (Int(buf[i + 2]) * 255 + a / 2) / a))
            }
        }
        return buf
    }
}

private extension Data {
    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }

    mutating func appendUInt32BE(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}

// MARK: - Color Space Converter (HEX / RGB / HSL / OKLCH)

public struct ColorFormats: Codable, Sendable, Equatable {
    public let hex: String
    public let rgb: String
    public let hsl: String
    public let oklch: String
}

public enum ColorSpaceConverter {
    public static func convert(r: Double, g: Double, b: Double) -> ColorFormats {
        let rc = min(1, max(0, r))
        let gc = min(1, max(0, g))
        let bc = min(1, max(0, b))
        let ri = Int((rc * 255).rounded())
        let gi = Int((gc * 255).rounded())
        let bi = Int((bc * 255).rounded())
        let hex = String(format: "#%02x%02x%02x", ri, gi, bi)
        let rgb = "rgb(\(ri), \(gi), \(bi))"

        // HSL
        let maxC = max(rc, gc, bc)
        let minC = min(rc, gc, bc)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        var h: Double = 0
        var s: Double = 0
        if delta > 1e-6 {
            s = l > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC)
            if maxC == rc {
                h = ((gc - bc) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == gc {
                h = (bc - rc) / delta + 2
            } else {
                h = (rc - gc) / delta + 4
            }
            h *= 60
            if h < 0 { h += 360 }
        }
        let hsl = String(format: "hsl(%.0f, %.0f%%, %.0f%%)", h, s * 100, l * 100)

        // sRGB -> Linear -> OKLab -> OKLCH
        let rl = linearize(rc)
        let gl = linearize(gc)
        let bl = linearize(bc)
        let l_ = cbrt(0.4122214708 * rl + 0.5363325363 * gl + 0.0514459929 * bl)
        let m_ = cbrt(0.2119034982 * rl + 0.6806995451 * gl + 0.1073969566 * bl)
        let s_ = cbrt(0.0883024619 * rl + 0.2817188376 * gl + 0.6299787005 * bl)
        let okL = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
        let okA = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
        let okB = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        let okC = sqrt(okA * okA + okB * okB)
        var okH = atan2(okB, okA) * 180.0 / .pi
        if okH < 0 { okH += 360 }
        let oklch = String(format: "oklch(%.3f %.3f %.1f)", okL, okC, okH)

        return ColorFormats(hex: hex, rgb: rgb, hsl: hsl, oklch: oklch)
    }

    private static func linearize(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}

// MARK: - POSIX BSD Loopback OAuth 2.0 Callback Server (127.0.0.1:<ephemeral>)

public final class OAuthLoopbackServer: @unchecked Sendable {
    private var listenFd: Int32 = -1
    public private(set) var port: Int = 0

    public init() {}

    public func start(preferredPort: UInt16? = nil) throws -> Int {
        if let preferred = preferredPort, preferred > 0 {
            if let boundFd = Self.bindAndListen(port: preferred) {
                return finalizeStart(fd: boundFd)
            }
            // Preferred port is busy or unavailable; fall back cleanly to an ephemeral port.
        }
        guard let ephemeralFd = Self.bindAndListen(port: 0) else {
            throw NSError(domain: "FerroCapture.OAuth", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to bind loopback socket"])
        }
        return finalizeStart(fd: ephemeralFd)
    }

    private static func bindAndListen(port: UInt16) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(fd, 4) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private func finalizeStart(fd: Int32) -> Int {
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        var bound = sockaddr_in()
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        self.listenFd = fd
        self.port = Int(UInt16(bigEndian: bound.sin_port))
        return self.port
    }

    /// Blocks for one HTTP callback request, validates `state`, replies with clean HTML, and returns `code`.
    public func awaitAuthorizationCode(expectedState: String) -> String? {
        guard listenFd >= 0 else { return nil }
        defer { stop() }
        let clientFd = accept(listenFd, nil, nil)
        guard clientFd >= 0 else { return nil }
        defer { close(clientFd) }

        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(clientFd, &buf, buf.count)
        guard n > 0, let raw = String(bytes: buf.prefix(n), encoding: .utf8),
              let firstLine = raw.split(separator: "\r\n").first else {
            return nil
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2,
              let comps = URLComponents(string: "http://127.0.0.1:\(port)\(parts[1])") else {
            return nil
        }
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let ok = (q["state"] == expectedState) && !(q["code"] ?? "").isEmpty
        let html = ok
            ? "<html><body style='font-family:-apple-system;background:#0b0d12;color:#f1f5f9;padding:40px'><h2>FerroCapture connected</h2><p>You can close this browser tab.</p></body></html>"
            : "<html><body style='font-family:-apple-system;background:#0b0d12;color:#f87171;padding:40px'><h2>Authorization state mismatch</h2></body></html>"
        let reply = "HTTP/1.1 \(ok ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
        _ = reply.withCString { ptr in write(clientFd, ptr, strlen(ptr)) }
        return ok ? q["code"] : nil
    }

    public func stop() {
        if listenFd >= 0 {
            close(listenFd)
            listenFd = -1
        }
    }
}
