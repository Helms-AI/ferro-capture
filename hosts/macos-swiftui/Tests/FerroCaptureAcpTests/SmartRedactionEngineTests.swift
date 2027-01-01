import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureAcp
@testable import FerroCaptureKit

final class SmartRedactionEngineTests: XCTestCase {

    private func makeBlankImage(width: Int = 400, height: Int = 300) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    func testDetectsPiiScannerHitsAndContextHeuristics() async {
        let image = makeBlankImage()
        let observations: [OcrBoxObservation] = [
            OcrBoxObservation(text: "API_KEY=sk-live-1234567890abcdef", boundingBox: CGRect(x: 0.05, y: 0.05, width: 0.5, height: 0.05)),
            OcrBoxObservation(text: "Total Balance: $12,450.00", boundingBox: CGRect(x: 0.05, y: 0.14, width: 0.35, height: 0.05)),
            OcrBoxObservation(text: "db-primary.prod.internal:5432", boundingBox: CGRect(x: 0.05, y: 0.22, width: 0.42, height: 0.05)),
            OcrBoxObservation(text: "From: Jordan Rivera <jordan@example.dev>", boundingBox: CGRect(x: 0.05, y: 0.30, width: 0.55, height: 0.05)),
            OcrBoxObservation(text: "SSN: 123-45-6789", boundingBox: CGRect(x: 0.05, y: 0.38, width: 0.25, height: 0.05)),
            OcrBoxObservation(text: "Card 4111 1111 1111 1111", boundingBox: CGRect(x: 0.05, y: 0.46, width: 0.35, height: 0.05)),
            OcrBoxObservation(text: "Regular heading with no secrets", boundingBox: CGRect(x: 0.05, y: 0.80, width: 0.40, height: 0.05)),
        ]

        let boxes = await SmartRedactionEngine.analyze(
            image: image,
            ocrObservations: observations,
            detectFaces: false,
            useLocalVisionModel: nil
        )

        let categories = Set(boxes.map(\.category))
        XCTAssertTrue(categories.contains(.apiSecret))
        XCTAssertTrue(categories.contains(.currencyBalance))
        XCTAssertTrue(categories.contains(.internalHostname))
        XCTAssertTrue(categories.contains(.senderHeader) || categories.contains(.email))
        XCTAssertTrue(categories.contains(.ssn))
        XCTAssertTrue(categories.contains(.creditCard))

        // Zero secret leakage in labels
        for box in boxes {
            XCTAssertFalse(box.label.contains("sk-live-1234567890abcdef"))
            XCTAssertFalse(box.label.contains("123-45-6789"))
            XCTAssertFalse(box.label.contains("4111 1111 1111 1111"))
            XCTAssertFalse(box.label.contains("jordan@example.dev"))
            XCTAssertGreaterThanOrEqual(box.rect.minX, 0)
            XCTAssertGreaterThanOrEqual(box.rect.minY, 0)
            XCTAssertLessThanOrEqual(box.rect.maxX, 1.0001)
            XCTAssertLessThanOrEqual(box.rect.maxY, 1.0001)

            // Must convert cleanly to blurRedact VectorAnnotation
            let ann = box.toVectorAnnotation()
            XCTAssertEqual(ann.kind, .blurRedact)
        }

        // Clean line should not produce a false-positive box
        let headingHit = boxes.contains { abs($0.rect.minY - 0.80) < 0.02 }
        XCTAssertFalse(headingHit)
    }

    func testDetectsCustomerTableColumns() async {
        let image = makeBlankImage()
        let observations: [OcrBoxObservation] = [
            // Header row
            OcrBoxObservation(text: "Customer", boundingBox: CGRect(x: 0.05, y: 0.10, width: 0.20, height: 0.04)),
            OcrBoxObservation(text: "Status", boundingBox: CGRect(x: 0.50, y: 0.10, width: 0.15, height: 0.04)),
            // Row 1
            OcrBoxObservation(text: "Northwind Corp", boundingBox: CGRect(x: 0.05, y: 0.18, width: 0.22, height: 0.04)),
            OcrBoxObservation(text: "Active", boundingBox: CGRect(x: 0.50, y: 0.18, width: 0.12, height: 0.04)),
            // Row 2
            OcrBoxObservation(text: "Contoso Labs", boundingBox: CGRect(x: 0.05, y: 0.26, width: 0.20, height: 0.04)),
            OcrBoxObservation(text: "Pending", boundingBox: CGRect(x: 0.50, y: 0.26, width: 0.12, height: 0.04)),
        ]

        let boxes = await SmartRedactionEngine.analyze(
            image: image,
            ocrObservations: observations,
            detectFaces: false,
            useLocalVisionModel: nil
        )

        let tableHits = boxes.filter { $0.category == .customerColumn }
        XCTAssertEqual(tableHits.count, 2, "Both cells under the 'Customer' column should be flagged")
        XCTAssertTrue(tableHits.allSatisfy { $0.rect.minX < 0.20 })
    }

    func testLuhnValidationFiltersRandomDigitStrings() {
        XCTAssertTrue(SmartRedactionEngine.passesLuhn("4111111111111111"))
        XCTAssertFalse(SmartRedactionEngine.passesLuhn("4111111111111112"))
        XCTAssertFalse(SmartRedactionEngine.passesLuhn("123456"))
    }
}
