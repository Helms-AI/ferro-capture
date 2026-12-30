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

    public init(
        id: String = UUID().uuidString,
        kind: AnnotationKind,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        text: String = "",
        hexColor: String = "#dc2626"
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.text = text
        self.hexColor = hexColor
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
    public enum ExportFormat: String, Sendable, CaseIterable {
        case png
        case webp
        case jpeg
        case pdf

        public static func from(displayLabel: String) -> ExportFormat {
            let lower = displayLabel.lowercased()
            if lower.contains("webp") { return .webp }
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
                let pillH = max(24 * s, min(rect.height, 34 * s))
                let estW = max(72 * s, CGFloat(label.count) * 7.4 * s + 20 * s)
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
                    fontSize: 11.5 * s,
                    color: cgColor(hex: "#ffffff", alpha: 1.0, space: colorSpace),
                    bold: true
                )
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

        case .jpeg:
            let uti = UTType.jpeg.identifier
            guard let dest = CGImageDestinationCreateWithData(data, uti as CFString, 1, nil) else { return nil }
            let opts = [kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, compressionQuality))] as CFDictionary
            CGImageDestinationAddImage(dest, image, opts)
            guard CGImageDestinationFinalize(dest) else { return nil }
            return EncodedImage(data: data as Data, fileExtension: "jpg", utiIdentifier: uti, isFallback: false)

        case .webp:
            let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
            let webpCandidates = ["org.webmproject.webp", "public.webp"]
            if let webpUti = webpCandidates.first(where: { supported.contains($0) }),
               let dest = CGImageDestinationCreateWithData(data, webpUti as CFString, 1, nil) {
                let opts = [kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, compressionQuality))] as CFDictionary
                CGImageDestinationAddImage(dest, image, opts)
                if CGImageDestinationFinalize(dest) {
                    return EncodedImage(data: data as Data, fileExtension: "webp", utiIdentifier: webpUti, isFallback: false)
                }
            }
            // ImageIO on macOS lacks built-in WebP encoding; fall back to HEIC (modern lossless/lossy) then JPEG with accurate extension.
            let heicUti = UTType.heic.identifier
            if supported.contains(heicUti) {
                let heicData = NSMutableData()
                if let dest = CGImageDestinationCreateWithData(heicData, heicUti as CFString, 1, nil) {
                    let opts = [kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, compressionQuality))] as CFDictionary
                    CGImageDestinationAddImage(dest, image, opts)
                    if CGImageDestinationFinalize(dest) {
                        return EncodedImage(data: heicData as Data, fileExtension: "heic", utiIdentifier: heicUti, isFallback: true)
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

    /// Generates a crisp preview card fallback when no Local Vault capture is loaded.
    public static func makePreviewCardImage(width: Int = 960, height: Int = 540) -> CGImage? {
        guard width > 0, height > 0,
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        let w = CGFloat(width)
        let h = CGFloat(height)
        ctx.setFillColor(cgColor(hex: "#0f141e", alpha: 1.0, space: cs))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let pad = w * 0.055
        drawLeftText(ctx: ctx, text: "OneDrive & R2 Upload Pipeline", at: CGPoint(x: pad + w * 0.05, y: h * 0.80), fontSize: h * 0.044, color: cgColor(hex: "#f1f5f9", alpha: 1.0, space: cs), bold: true)
        drawLeftText(ctx: ctx, text: "● Keychain protected", at: CGPoint(x: w - pad - w * 0.22, y: h * 0.805), fontSize: h * 0.030, color: cgColor(hex: "#34d399", alpha: 1.0, space: cs), bold: false)

        let panelRect = CGRect(x: pad, y: h * 0.34, width: w - pad * 2, height: h * 0.38)
        let panelPath = CGPath(roundedRect: panelRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setFillColor(cgColor(hex: "#131926", alpha: 1.0, space: cs))
        ctx.addPath(panelPath)
        ctx.fillPath()
        ctx.setStrokeColor(cgColor(hex: "#272e3f", alpha: 1.0, space: cs))
        ctx.setLineWidth(1.5)
        ctx.addPath(panelPath)
        ctx.strokePath()

        let rows: [(String, String, CGFloat)] = [
            ("Endpoint", "https://r2.example.dev/captures", 0.62),
            ("Access Token", "sk-live-••••••••••", 0.50),
            ("Default Folder", "/Apps/FerroCapture", 0.39),
        ]
        for (k, v, yf) in rows {
            drawLeftText(ctx: ctx, text: k, at: CGPoint(x: panelRect.minX + 24, y: h * yf), fontSize: h * 0.031, color: cgColor(hex: "#94a3b8", alpha: 1.0, space: cs), bold: false)
            drawLeftText(ctx: ctx, text: v, at: CGPoint(x: panelRect.maxX - w * 0.34, y: h * yf), fontSize: h * 0.031, color: cgColor(hex: "#e2e8f0", alpha: 1.0, space: cs), bold: false)
        }

        let tileGap: CGFloat = 18
        let tileW = (panelRect.width - tileGap) * 0.5
        let tileH = h * 0.16
        let tileY = h * 0.12
        for (idx, item) in [("Auto-Redact", "1 secret masked"), ("Upload Target", "Local + OneDrive")].enumerated() {
            let tx = panelRect.minX + CGFloat(idx) * (tileW + tileGap)
            let tileRect = CGRect(x: tx, y: tileY, width: tileW, height: tileH)
            let tp = CGPath(roundedRect: tileRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
            ctx.setFillColor(cgColor(hex: "#151c29", alpha: 1.0, space: cs))
            ctx.addPath(tp)
            ctx.fillPath()
            ctx.setStrokeColor(cgColor(hex: "#272e3f", alpha: 1.0, space: cs))
            ctx.addPath(tp)
            ctx.strokePath()
            drawLeftText(ctx: ctx, text: item.0, at: CGPoint(x: tx + 18, y: tileY + tileH * 0.58), fontSize: h * 0.025, color: cgColor(hex: "#94a3b8", alpha: 1.0, space: cs), bold: false)
            drawLeftText(ctx: ctx, text: item.1, at: CGPoint(x: tx + 18, y: tileY + tileH * 0.25), fontSize: h * 0.034, color: cgColor(hex: "#f1f5f9", alpha: 1.0, space: cs), bold: true)
        }

        return ctx.makeImage()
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
