import CoreGraphics
import FerroCaptureKit
import Foundation
import ImageIO

enum VaultImageTransform {
    /// Every step writes a new file. The pipeline owns any catalog or upload decisions.
    nonisolated static func render(source: URL, in catalog: LocalVaultStore, frame: BeautifierConfig?) throws -> FinalizedCapture {
        guard source.isFileURL,
              let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(input, 0, nil),
              CGImageSourceGetStatusAtIndex(input, 0) == .statusComplete else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let result: CGImage
        if let frame {
            guard let framed = ImageStudioRenderer.render(source: image, annotations: [], config: frame) else {
                throw CocoaError(.fileWriteUnknown)
            }
            result = framed
        } else {
            result = try redact(image)
        }

        guard let png = ImageStudioRenderer.encode(result, format: .png) else { throw CocoaError(.fileWriteUnknown) }
        let name = frame == nil ? "Redacted capture.png" : "Framed capture.png"
        let url = try LocalVaultStore.saveUnique(png, fileName: name, in: catalog.rootDirectory)
        return FinalizedCapture(finalURL: url, data: png, width: result.width, height: result.height,
                                fileExtension: "png", isFallback: false)
    }

    /// Replace detected pixels with an opaque mask. Vision regions use a top-left origin.
    private nonisolated static func redact(_ image: CGImage) throws -> CGImage {
        let regions = try CaptureEngine.detectPiiRegions(inCGImage: image)
        guard !regions.isEmpty else { return image }
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }

        let width = Double(image.width)
        let height = Double(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 0.1, alpha: 1)
        for region in regions {
            let box = CGRect(x: region.x * width, y: (1 - region.y - region.height) * height,
                             width: region.width * width, height: region.height * height)
            context.fill(box.insetBy(dx: -2, dy: -2).integral)
        }
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
}
