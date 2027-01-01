import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import FerroCaptureKit

final class PrACloseoutTests: XCTestCase {

    func testAppSettingsPersistsLivePrivacyRulesAndDefaultsLegacyJson() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-pra-privacy-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = AppSettingsStore(stateDirectory: tmpDir)
        let initial = store.load()
        XCTAssertEqual(initial.livePrivacyRules, LivePrivacyEngine.defaultRules)

        var custom = AppSettings.default
        custom.livePrivacyRules = [
            LivePrivacyRule(id: "env-secrets", label: ".env buffers", matchPattern: ".env", enabled: false),
            LivePrivacyRule(id: "custom-bank", label: "Banking", matchPattern: "bank", enabled: true),
        ]
        try store.save(custom)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.livePrivacyRules, custom.livePrivacyRules)

        // Legacy partial JSON without livePrivacyRules defaults to LivePrivacyEngine.defaultRules
        try Data(#"{"defaultImageFormat":"PNG"}"#.utf8).write(to: store.fileURL, options: .atomic)
        let legacy = store.load()
        XCTAssertEqual(legacy.livePrivacyRules, LivePrivacyEngine.defaultRules)
    }

    func testCaptureEngineMatchingPrivacyWindowIDsHonorsEnabledRules() {
        let windows = [
            WindowDescriptor(id: 101, ownerName: "Terminal", title: "vim .env.local", x: 0, y: 0, width: 800, height: 600),
            WindowDescriptor(id: 102, ownerName: "Slack", title: "Direct Message", x: 0, y: 0, width: 800, height: 600),
            WindowDescriptor(id: 103, ownerName: "Xcode", title: "ContentView.swift", x: 0, y: 0, width: 1200, height: 800),
            WindowDescriptor(id: 104, ownerName: "NotificationCenter", title: "Alert", x: 0, y: 0, width: 320, height: 80),
        ]
        let allEnabled = LivePrivacyEngine.defaultRules
        XCTAssertEqual(CaptureEngine.matchingPrivacyWindowIDs(windows: windows, rules: allEnabled), [101, 102, 104])

        var slackDisabled = allEnabled
        if let idx = slackDisabled.firstIndex(where: { $0.id == "slack-dms" }) {
            slackDisabled[idx].enabled = false
        }
        XCTAssertEqual(CaptureEngine.matchingPrivacyWindowIDs(windows: windows, rules: slackDisabled), [101, 104])

        let noneEnabled = allEnabled.map { rule -> LivePrivacyRule in
            var copy = rule
            copy.enabled = false
            return copy
        }
        XCTAssertTrue(CaptureEngine.matchingPrivacyWindowIDs(windows: windows, rules: noneEnabled).isEmpty)
    }

    func testRecorderConfigExcludedWindowIDsAlias() {
        var cfg = RecorderConfig(excludedWindowIDs: [42, 99])
        XCTAssertEqual(cfg.excludedWindowIDs, [42, 99])
        XCTAssertEqual(cfg.excludedWindowNumbers, [42, 99])

        cfg.excludedWindowIDs = [7]
        XCTAssertEqual(cfg.excludedWindowNumbers, [7])
    }

    func testWebcamCornerParsesAllFourCornersFromLayoutLabels() {
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "Circle · Bottom Right"), .bottomRight)
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "Rounded · Bottom Left"), .bottomLeft)
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "Circle · Top Right"), .topRight)
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "Rounded · Top Left"), .topLeft)
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "Hidden"), .bottomRight)
        XCTAssertEqual(WebcamCorner.from(layoutLabel: "unknown"), .bottomRight)
    }

    func testImageStudioSmallFormatLabelHonestWebPAndHeicMapping() throws {
        let supported = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        let expectedNative = supported.contains("org.webmproject.webp") || supported.contains("public.webp")
        XCTAssertEqual(ImageStudioRenderer.supportsNativeWebPEncoding, expectedNative)
        XCTAssertEqual(
            ImageStudioRenderer.smallFormatDisplayLabel,
            expectedNative ? "WebP" : "HEIC (Small)"
        )
        XCTAssertEqual(ImageStudioRenderer.ExportFormat.from(displayLabel: "HEIC (Small)"), .webp)
        XCTAssertEqual(ImageStudioRenderer.ExportFormat.from(displayLabel: "WebP"), .webp)

        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 64, height: 64, hex: "#1e293b"))
        let encoded = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(
            src,
            format: ImageStudioRenderer.ExportFormat.from(displayLabel: "HEIC (Small)")
        ))
        XCTAssertGreaterThan(encoded.data.count, 100)
        XCTAssertTrue(["webp", "heic", "jpg"].contains(encoded.fileExtension))
    }

    func testCaptureEngineSampleDominantHexReturnsAccurateHexAndNilOnMissing() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-pra-hex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let red = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 64, height: 64, hex: "#dc2626"))
        let png = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(red, format: .png))
        let redURL = tmpDir.appendingPathComponent("red.png")
        try png.data.write(to: redURL, options: .atomic)

        let sampled = try XCTUnwrap(CaptureEngine.sampleDominantHex(at: redURL))
        XCTAssertTrue(sampled.hasPrefix("#"))
        XCTAssertEqual(sampled.count, 7)
        // Allow ±2 per channel for sRGB conversion
        let r = Int(sampled.dropFirst(1).prefix(2), radix: 16) ?? 0
        let g = Int(sampled.dropFirst(3).prefix(2), radix: 16) ?? 0
        let b = Int(sampled.dropFirst(5).prefix(2), radix: 16) ?? 0
        XCTAssertEqual(r, 0xdc, accuracy: 3)
        XCTAssertEqual(g, 0x26, accuracy: 3)
        XCTAssertEqual(b, 0x26, accuracy: 3)

        XCTAssertNil(CaptureEngine.sampleDominantHex(at: tmpDir.appendingPathComponent("missing.png")))
    }

    func testReplaySaveIpcContractRoundTrip() throws {
        XCTAssertEqual(ReplaySaveIpcContract.notificationName.rawValue, "ai.helms.ferrocapture.saveReplay")
        let req = ReplaySaveIpcRequest(
            requestId: "req-123",
            responsePath: "/tmp/resp.json",
            outputPath: "/tmp/out.mp4",
            lastSeconds: 30
        )
        let reqData = try JSONEncoder().encode(req)
        let reqDecoded = try JSONDecoder().decode(ReplaySaveIpcRequest.self, from: reqData)
        XCTAssertEqual(reqDecoded, req)

        let resp = ReplaySaveIpcResponse(
            requestId: "req-123",
            ok: true,
            filePath: "/tmp/out.mp4",
            byteCount: 12345,
            durationSec: 12.5,
            width: 1920,
            height: 1080,
            error: nil
        )
        let respData = try JSONEncoder().encode(resp)
        let respDecoded = try JSONDecoder().decode(ReplaySaveIpcResponse.self, from: respData)
        XCTAssertEqual(respDecoded, resp)
        XCTAssertEqual(respDecoded.schemaVersion, 1)
    }

    func testStudioUploadResolverPrefersActiveImageOverLatestVaultEntry() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-studio-upload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let latestURL = tmpDir.appendingPathComponent("latest.png")
        let olderURL = tmpDir.appendingPathComponent("older.png")
        let externalURL = tmpDir.appendingPathComponent("external.png")
        try Data([0x89, 0x50]).write(to: latestURL)
        try Data([0x89, 0x50]).write(to: olderURL)
        try Data([0x89, 0x50]).write(to: externalURL)

        let latestEntry = VaultEntry(
            id: "v-latest",
            fileName: "latest.png",
            filePath: latestURL.path,
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 2,
            appName: "Test",
            ocrText: "",
            providerId: .local,
            createdAtISO: "2027-01-01T00:00:02Z"
        )
        let olderEntry = VaultEntry(
            id: "v-older",
            fileName: "older.png",
            filePath: olderURL.path,
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 2,
            appName: "Test",
            ocrText: "",
            providerId: .local,
            createdAtISO: "2027-01-01T00:00:01Z"
        )
        let entries = [latestEntry, olderEntry]

        // Existing non-first vault entry matches itself, not latest
        XCTAssertEqual(
            StudioUploadResolver.resolve(activeStudioImagePath: olderURL.path, vaultEntries: entries),
            .existingVaultEntry(olderEntry)
        )

        // External file resolves as .externalFile, never vaultEntries.first
        XCTAssertEqual(
            StudioUploadResolver.resolve(activeStudioImagePath: externalURL.path, vaultEntries: entries),
            .externalFile(externalURL.standardizedFileURL)
        )

        // Missing or nil path returns .none, never silently falling back to latest
        XCTAssertEqual(
            StudioUploadResolver.resolve(activeStudioImagePath: nil, vaultEntries: entries),
            .none
        )
        XCTAssertEqual(
            StudioUploadResolver.resolve(activeStudioImagePath: tmpDir.appendingPathComponent("missing.png").path, vaultEntries: entries),
            .none
        )
    }
}
