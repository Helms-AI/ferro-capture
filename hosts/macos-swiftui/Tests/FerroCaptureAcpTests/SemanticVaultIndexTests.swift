import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureAcp
@testable import FerroCaptureKit

final class SemanticVaultIndexTests: XCTestCase {

    private func makeSolidImage(width: Int = 64, height: Int = 64, r: UInt8, g: UInt8, b: UInt8) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = r
            pixels[i + 1] = g
            pixels[i + 2] = b
            pixels[i + 3] = 255
        }
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func makePatternedImage(width: Int = 128, height: Int = 128, primaryRed: Bool) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let checker = ((x / 16) + (y / 16)) % 2 == 0
                if primaryRed {
                    pixels[idx] = checker ? 220 : 80
                    pixels[idx + 1] = checker ? 30 : 20
                    pixels[idx + 2] = checker ? 35 : 25
                } else {
                    pixels[idx] = checker ? 25 : 40
                    pixels[idx + 1] = checker ? 110 : 60
                    pixels[idx + 2] = checker ? 225 : 150
                }
                pixels[idx + 3] = 255
            }
        }
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func makeEntry(
        id: String,
        fileName: String,
        appName: String = "Safari",
        ocrText: String,
        tags: [String] = [],
        createdAtISO: String
    ) -> VaultEntry {
        VaultEntry(
            id: id,
            fileName: fileName,
            filePath: nil,
            mediaType: .image,
            width: 1280,
            height: 720,
            byteCount: 1024,
            appName: appName,
            ocrText: ocrText,
            providerId: .local,
            uploadStatus: "Local Only",
            tags: tags,
            createdAtISO: createdAtISO
        )
    }

    func testIndexPersistsAtomicallyAndScrubsSecrets() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-semantic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let index = SemanticVaultIndex(stateDirectory: tmpDir)
        let entry = makeEntry(
            id: "e1",
            fileName: "oauth-error.png",
            appName: "Chrome",
            ocrText: "Fatal OAuth callback failure token=sk-live-1234567890abcdef",
            tags: ["auth", "bug"],
            createdAtISO: "2027-01-01T00:00:00Z"
        )
        let redImage = makePatternedImage(primaryRed: true)
        try index.index(entry: entry, image: redImage)

        let expectedFile = tmpDir.appendingPathComponent("semantic-index.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedFile.path))

        let rawJson = try String(contentsOf: expectedFile, encoding: .utf8)
        XCTAssertFalse(rawJson.contains("sk-live-1234567890abcdef"), "Semantic index must never persist raw secrets")

        // Reload from disk and verify feature print + color signature persisted.
        let reloaded = SemanticVaultIndex(stateDirectory: tmpDir)
        XCTAssertEqual(reloaded.recordCount, 1)
        let rec = try XCTUnwrap(reloaded.record(for: "e1"))
        XCTAssertNotNil(rec.colorSignature)
        XCTAssertEqual(rec.colorSignature?.dominantBuckets["red"] ?? 0 > 0.5, true)
        XCTAssertTrue(rec.tokens.contains("oauth"))
    }

    func testSearchCombinesSynonymsVisualColorAndRecency() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-semantic-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let index = SemanticVaultIndex(stateDirectory: tmpDir)
        let redError = makeEntry(
            id: "red-err",
            fileName: "crash-banner.png",
            appName: "Xcode",
            ocrText: "Fatal exception in build pipeline",
            tags: ["error"],
            createdAtISO: "2027-01-01T02:00:00Z"
        )
        let oauthScreen = makeEntry(
            id: "oauth",
            fileName: "login-preferences.png",
            appName: "FerroCapture",
            ocrText: "Sign in with PKCE redirect URI",
            tags: ["preferences"],
            createdAtISO: "2026-12-20T00:00:00Z"
        )
        let oldSettings = makeEntry(
            id: "old-settings",
            fileName: "prefs-old.png",
            appName: "System Settings",
            ocrText: "Notifications and privacy controls",
            tags: [],
            createdAtISO: "2025-01-01T00:00:00Z"
        )
        let newSettings = makeEntry(
            id: "new-settings",
            fileName: "prefs-new.png",
            appName: "System Settings",
            ocrText: "Notifications and privacy controls",
            tags: [],
            createdAtISO: "2027-01-01T02:30:00Z"
        )

        try index.index(entry: redError, image: makeSolidImage(r: 220, g: 25, b: 30))
        try index.index(entry: oauthScreen, image: makeSolidImage(r: 20, g: 90, b: 220))
        try index.index(entry: oldSettings, image: makeSolidImage(r: 120, g: 120, b: 120))
        try index.index(entry: newSettings, image: makeSolidImage(r: 120, g: 120, b: 120))

        let entries = [oauthScreen, oldSettings, redError, newSettings]
        let refNow = ISO8601DateFormatter().date(from: "2027-01-01T03:00:00Z")!

        let redHits = index.search(query: "red error", entries: entries, limit: 5, now: refNow)
        XCTAssertEqual(redHits.first?.entry.id, "red-err")
        XCTAssertTrue(redHits.first?.reasons.contains(.visualColor) == true)

        let oauthHits = index.search(query: "oauth", entries: entries, limit: 5, now: refNow)
        XCTAssertEqual(oauthHits.first?.entry.id, "oauth")
        XCTAssertTrue(oauthHits.first?.reasons.contains(.conceptSynonym) == true || oauthHits.first?.reasons.contains(.textBm25) == true)

        let settingsHits = index.search(query: "settings", entries: entries, limit: 5, now: refNow)
        XCTAssertEqual(settingsHits.first?.entry.id, "new-settings", "More recent match should outrank older identical match")
        XCTAssertGreaterThan(settingsHits.first?.recencyScore ?? 0, settingsHits.dropFirst().first?.recencyScore ?? 0)
    }

    func testVisualFeaturePrintSimilarityFavorsIdenticalPattern() throws {
        let imgA1 = makePatternedImage(primaryRed: true)
        let imgA2 = makePatternedImage(primaryRed: true)
        let imgB = makePatternedImage(primaryRed: false)

        let fpA1 = SemanticVaultIndex.extractFeaturePrintData(from: imgA1)
        let fpA2 = SemanticVaultIndex.extractFeaturePrintData(from: imgA2)
        let fpB = SemanticVaultIndex.extractFeaturePrintData(from: imgB)

        // Vision feature prints run locally with zero network.
        if let a1 = fpA1, let a2 = fpA2, let b = fpB {
            let sameSim = SemanticVaultIndex.featurePrintSimilarity(dataA: a1, dataB: a2) ?? 0
            let diffSim = SemanticVaultIndex.featurePrintSimilarity(dataA: a1, dataB: b) ?? 0
            XCTAssertGreaterThan(sameSim, diffSim)
            XCTAssertEqual(sameSim, 1.0, accuracy: 0.01)
        } else {
            // Even in headless environments without VN feature print support, color signatures must work.
            let cA = SemanticVaultIndex.extractColorSignature(from: imgA1)
            let cB = SemanticVaultIndex.extractColorSignature(from: imgB)
            XCTAssertGreaterThan(cA.dominantBuckets["red"] ?? 0, cB.dominantBuckets["red"] ?? 0)
        }
    }

    func testCosineSimilarityAndRemoveEntry() throws {
        XCTAssertEqual(SemanticVaultIndex.cosineSimilarity([1, 0, 0], [1, 0, 0]), 1.0, accuracy: 0.0001)
        XCTAssertEqual(SemanticVaultIndex.cosineSimilarity([1, 0], [0, 1]), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SemanticVaultIndex.cosineSimilarity([], [1, 2]), 0.0)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-semantic-rm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let index = SemanticVaultIndex(stateDirectory: tmpDir)
        let e = makeEntry(id: "rm1", fileName: "temp.png", ocrText: "temporary", createdAtISO: "2027-01-01T00:00:00Z")
        try index.index(entry: e, image: nil, embedding: [0.2, 0.8, 0.5])
        XCTAssertEqual(index.recordCount, 1)

        try index.remove(entryId: "rm1")
        XCTAssertEqual(index.recordCount, 0)
        XCTAssertNil(index.record(for: "rm1"))
    }
}
