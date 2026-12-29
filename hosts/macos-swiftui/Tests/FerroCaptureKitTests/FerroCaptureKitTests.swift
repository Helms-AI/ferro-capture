import Foundation
import XCTest
@testable import FerroCaptureKit

final class FerroCaptureKitTests: XCTestCase {

    // MARK: - Hotkeys & Full Tray Menu (@ferro/hotkeys@1)

    func testHotkeyRegistryHasAll23ActionsWithZeroDefaultConflicts() {
        let registry = HotkeyRegistry()
        XCTAssertEqual(registry.bindings.count, 23)
        XCTAssertTrue(registry.detectConflicts().isEmpty, "Default preset must have zero shortcut conflicts")
        XCTAssertNotNil(registry.binding(for: .askAiRegion))
        XCTAssertEqual(registry.binding(for: .askAiRegion)?.displayString, "⇧⌘A")
        XCTAssertEqual(registry.binding(for: .openMainApp)?.displayString, "⌘⌥F")
    }

    func testHotkeyConflictDetectionAndPresets() {
        var registry = HotkeyRegistry()
        registry.updateBinding(action: .captureWindow, shortcut: "⇧⌘4")
        let conflicts = registry.detectConflicts()
        XCTAssertFalse(conflicts.isEmpty)
        XCTAssertEqual(conflicts.first?.shortcut, "⇧⌘4")

        registry.applyPreset(.cleanShot)
        XCTAssertEqual(registry.preset, .cleanShot)
        XCTAssertTrue(registry.detectConflicts().isEmpty)

        registry.applyPreset(.shareX)
        XCTAssertEqual(registry.preset, .shareX)
        XCTAssertTrue(registry.detectConflicts().isEmpty)
    }

    func testTrayMenuIncludesOpenAppAndAllFeatureCategories() {
        let registry = HotkeyRegistry()
        let sections = registry.buildTrayMenu(
            defaultProviderName: "OneDrive",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: true,
            recentCount: 3
        )
        XCTAssertEqual(sections.count, 5)
        let titles = sections.flatMap { $0.items }.map(\.title)
        XCTAssertTrue(titles.contains("Open FerroCapture"))
        XCTAssertTrue(titles.contains("Capture Region"))
        XCTAssertTrue(titles.contains("Record Video 4K"))
        XCTAssertTrue(titles.contains("Save Rolling Replay (60s)"))
        XCTAssertTrue(titles.contains("Ask AI About Region"))
        XCTAssertTrue(titles.contains("Grab Text (Offline OCR)"))
        XCTAssertTrue(titles.contains("Hide Desktop Icons"))
        XCTAssertTrue(titles.contains("Save Target"))
        XCTAssertTrue(titles.contains("Quit"))
    }

    // MARK: - Storage Providers & PKCE (@ferro/storage@1)

    func testAll9StorageProvidersEnabledByDefault() {
        let providers = StorageProviderCatalog.defaultProviders(isAppleOS: true)
        XCTAssertEqual(providers.count, 9)
        XCTAssertTrue(providers.allSatisfy(\.enabledByDefault))

        let gphotos = providers.first { $0.id == .googlePhotos }
        XCTAssertNotNil(gphotos)
        XCTAssertEqual(gphotos?.supportsShareLink, false, "Google Photos removed API sharing in 2025")
        XCTAssertTrue(gphotos?.scopes.contains("https://www.googleapis.com/auth/photoslibrary.appendonly") == true)
        XCTAssertTrue(gphotos?.scopes.contains("https://www.googleapis.com/auth/photoslibrary.readonly.appcreateddata") == true)

        let gdrive = providers.first { $0.id == .googleDrive }
        XCTAssertEqual(gdrive?.supportsShareLink, true)
        XCTAssertEqual(gdrive?.scopes, ["https://www.googleapis.com/auth/drive.file"])
    }

    func testPkceAndCustomOAuthClientIdOverride() throws {
        let pkce = PkceChallenge.generate()
        XCTAssertGreaterThanOrEqual(pkce.verifier.count, 43)
        XCTAssertEqual(pkce.method, "S256")
        XCTAssertNotEqual(pkce.verifier, pkce.challenge)

        let gdrive = try XCTUnwrap(StorageProviderCatalog.provider(for: .googleDrive))
        let url = try XCTUnwrap(StorageProviderCatalog.authorizationURL(
            for: gdrive,
            customClientId: "custom-client-123.apps.googleusercontent.com",
            redirectPort: 49214,
            state: "state_xyz",
            pkce: pkce
        ))
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["client_id"], "custom-client-123.apps.googleusercontent.com")
        XCTAssertEqual(q["code_challenge_method"], "S256")
        XCTAssertEqual(q["redirect_uri"], "http://127.0.0.1:49214/callback")
        XCTAssertEqual(q["state"], "state_xyz")
    }

    func testIdempotentUploadRouterAndDlq() {
        let store = InMemorySecretStore()
        try? store.save(secret: "tok_secret", forAccount: "onedrive")
        XCTAssertEqual(store.read(forAccount: "onedrive"), "tok_secret")
        store.delete(forAccount: "onedrive")
        XCTAssertNil(store.read(forAccount: "onedrive"))

        var router = IdempotentUploadRouter()
        let env = UploadEnvelope(
            correlationId: "cid-1",
            vaultEntryId: "v-1",
            providerId: .oneDrive,
            fileName: "shot.png",
            sha256: "abc123",
            byteCount: 1024
        )
        let first = router.enqueue(env, isOnline: true)
        XCTAssertEqual(first.status, .uploaded)
        let dup = router.enqueue(env, isOnline: true)
        XCTAssertEqual(dup.status, .deduplicated)

        let offlineEnv = UploadEnvelope(
            correlationId: "cid-2",
            vaultEntryId: "v-2",
            providerId: .dropbox,
            fileName: "clip.mp4",
            sha256: "def456",
            byteCount: 4096
        )
        let queued = router.enqueue(offlineEnv, isOnline: false)
        XCTAssertEqual(queued.status, .queuedOffline)
        XCTAssertEqual(router.dlq.count, 1)

        let retried = router.retryDlq(isOnline: true)
        XCTAssertEqual(retried.count, 1)
        XCTAssertEqual(retried.first?.status, .uploaded)
        XCTAssertTrue(router.dlq.isEmpty)
    }

    // MARK: - PII Redaction Scanner

    func testPiiScannerDetectsAndRedactsSecretsAndEmails() {
        let sample = "token=sk-live-1234567890abcdef email=ryan@example.dev key=AKIA1234567890ABCDEF ip=10.20.30.40"
        let result = PiiScanner.scan(text: sample)
        XCTAssertGreaterThanOrEqual(result.findings.count, 4)
        XCTAssertFalse(result.redactedText.contains("sk-live-1234567890abcdef"))
        XCTAssertFalse(result.redactedText.contains("ryan@example.dev"))
        XCTAssertFalse(result.redactedText.contains("AKIA1234567890ABCDEF"))
        XCTAssertTrue(result.redactedText.contains("[REDACTED"))
    }

    // MARK: - Local Vault Store & Filename Templates

    func testLocalVaultSaveSearchTagAndTemplate() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-vault-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let vault = try LocalVaultStore(rootDirectory: tmpDir)
        let formatted = LocalVaultStore.formatFilename(
            template: "{date}_{time}_{app}.{ext}",
            app: "Xcode Beta",
            ext: "png",
            date: Date(timeIntervalSince1970: 1798560000)
        )
        XCTAssertTrue(formatted.hasSuffix("_xcode-beta.png"))

        let entry = try vault.recordEntry(
            fileName: "api_keys_settings.png",
            mediaType: .image,
            width: 1280,
            height: 760,
            byteCount: 284000,
            appName: "FerroCapture",
            ocrText: "OneDrive OAuth callback localhost",
            providerId: .oneDrive,
            tags: ["oauth", "docs"]
        )
        XCTAssertEqual(vault.allEntries().count, 1)
        XCTAssertEqual(vault.search(query: "onedrive", mediaType: nil, providerId: nil).first?.id, entry.id)
        XCTAssertEqual(vault.search(query: "nonexistent", mediaType: nil, providerId: nil).count, 0)

        try vault.addTags(["security"], toEntryId: entry.id)
        XCTAssertTrue(vault.entry(withId: entry.id)?.tags.contains("security") == true)
    }

    // MARK: - High-Performance Regression Checks

    func testHotPathPerformanceBudgets() {
        let clock = ContinuousClock()
        let sample = "token=sk-live-1234567890abcdef email=ryan@example.dev key=AKIA1234567890ABCDEF ip=10.20.30.40"

        let piiElapsed = clock.measure {
            for _ in 0..<500 {
                _ = PiiScanner.scan(text: sample)
            }
        }
        XCTAssertLessThan(piiElapsed, .milliseconds(150), "500 PII scans took \(piiElapsed)")

        let registry = HotkeyRegistry()
        let conflictElapsed = clock.measure {
            for _ in 0..<1000 {
                _ = registry.detectConflicts()
            }
        }
        XCTAssertLessThan(conflictElapsed, .milliseconds(150), "1000 hotkey conflict checks took \(conflictElapsed)")
    }

    // MARK: - Step 2: Image Studio Renderer, Color Converter & OAuth Loopback

    func testImageStudioRenderEncodeAndStitch() throws {
        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 640, height: 360, hex: "#141923"))
        let anns = [
            VectorAnnotation(kind: .stepBadge, x: 0.05, y: 0.08, width: 0.06, height: 0.08),
            VectorAnnotation(kind: .blurRedact, x: 0.45, y: 0.35, width: 0.32, height: 0.08),
            VectorAnnotation(kind: .arrow, x: 0.25, y: 0.65, width: 0.22, height: 0.16),
        ]
        let clock = ContinuousClock()
        var rendered: CGImage?
        let elapsed = clock.measure {
            rendered = ImageStudioRenderer.render(source: src, annotations: anns, config: BeautifierConfig())
        }
        let img = try XCTUnwrap(rendered)
        XCTAssertEqual(img.width, 720) // 640 + 40*2
        XCTAssertEqual(img.height, 468) // 360 + 40*2 + 28 chrome
        XCTAssertLessThan(elapsed, .milliseconds(250))

        let png = try XCTUnwrap(ImageStudioRenderer.encode(img, format: .png))
        XCTAssertGreaterThan(png.count, 1000)
        let pdf = try XCTUnwrap(ImageStudioRenderer.encode(img, format: .pdf))
        XCTAssertTrue(String(decoding: pdf.prefix(5), as: UTF8.self) == "%PDF-")

        let stitched = try XCTUnwrap(ImageStudioRenderer.stitch([src, src], vertical: true, spacing: 10))
        XCTAssertEqual(stitched.width, 640)
        XCTAssertEqual(stitched.height, 730)
    }

    func testColorSpaceConverterFormats() {
        let c = ColorSpaceConverter.convert(r: 220.0 / 255.0, g: 38.0 / 255.0, b: 38.0 / 255.0)
        XCTAssertEqual(c.hex, "#dc2626")
        XCTAssertEqual(c.rgb, "rgb(220, 38, 38)")
        XCTAssertTrue(c.hsl.hasPrefix("hsl("))
        XCTAssertTrue(c.oklch.hasPrefix("oklch("))
    }

    func testOAuthLoopbackServerRoundTrip() throws {
        let server = OAuthLoopbackServer()
        let port = try server.start()
        XCTAssertGreaterThan(port, 0)

        final class Box: @unchecked Sendable { var code: String? }
        let exp = expectation(description: "OAuth code received")
        let box = Box()
        DispatchQueue.global(qos: .userInitiated).async {
            box.code = server.awaitAuthorizationCode(expectedState: "st_abc")
            exp.fulfill()
        }

        let callbackURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/callback?code=pkce_code_99&state=st_abc"))
        let task = URLSession.shared.dataTask(with: callbackURL) { _, _, _ in }
        task.resume()

        wait(for: [exp], timeout: 3.0)
        XCTAssertEqual(box.code, "pkce_code_99")
    }

    // MARK: - Step 3 & 4: Video, Replay, Smart GIF, SOP, Scroll Stitch, Diff & Privacy

    func testCursorTelemetryReplayAndReframer() {
        let telemetry = CursorTelemetryLog()
        telemetry.record(CursorSample(timestampSec: 1.0, normX: 0.25, normY: 0.30, isClick: true))
        telemetry.record(CursorSample(timestampSec: 1.8, normX: 0.28, normY: 0.32, isClick: true)) // debounced
        telemetry.record(CursorSample(timestampSec: 5.0, normX: 0.80, normY: 0.70, isClick: true))
        let kfs = telemetry.generateAutoZoomKeyframes()
        XCTAssertEqual(kfs.count, 2)

        let sop = SopGuideGenerator.buildMarkdown(title: "Test SOP", keyframes: kfs, appName: "FerroCapture")
        XCTAssertTrue(sop.contains("# Test SOP"))
        XCTAssertTrue(sop.contains("1.6×"))

        let crop = DynamicReframer.cropRect(sourceWidth: 1920, sourceHeight: 1080, targetAspect: 9.0 / 16.0, focusX: 0.9, focusY: 0.5)
        XCTAssertEqual(crop.height, 1080)
        XCTAssertEqual(crop.width, 608)
        XCTAssertLessThanOrEqual(crop.x + crop.width, 1920)

        let ring = RollingReplayBuffer(maxWindowSec: 5, maxBytes: 1000)
        ring.push(ReplayFrameSlot(timestampSec: 1.0, byteCount: 400))
        ring.push(ReplayFrameSlot(timestampSec: 4.0, byteCount: 400, isAnomaly: true, note: "Crash dialog"))
        ring.push(ReplayFrameSlot(timestampSec: 7.0, byteCount: 400))
        XCTAssertEqual(ring.snapshotFrames().count, 2)
        XCTAssertEqual(ring.anomalyBookmarks().count, 1)
    }

    func testSmartGifEncoderAndScrollStitchDeduplication() throws {
        let f1 = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 120, height: 80, hex: "#1c212e"))
        let f2 = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 120, height: 80, hex: "#dc2626"))
        let gifData = try XCTUnwrap(SmartGifEncoder.encode(frames: [f1, f2], frameDelaySec: 0.1))
        let sig = String(decoding: gifData.prefix(6), as: UTF8.self)
        XCTAssertTrue(sig == "GIF89a" || sig == "GIF87a", "Unexpected GIF header: \(sig)")

        // Build two frames with an identical 16px sticky header and overlapping body
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return XCTFail() }
        func makeFrame(offset: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for row in 0..<80 {
                let isHeader = row < 16
                let logical = isHeader ? 255 : ((row + offset) * 5) % 250
                let v = CGFloat(logical) / 255.0
                ctx.setFillColor(CGColor(colorSpace: cs, components: [v, v * 0.6, 0.2, 1.0])!)
                ctx.fill(CGRect(x: 0, y: 79 - row, width: 100, height: 1))
            }
            return ctx.makeImage()!
        }
        let s1 = makeFrame(offset: 0)
        let s2 = makeFrame(offset: 20)
        let stitched = try XCTUnwrap(ScrollStitchEngine.stitchVertical(frames: [s1, s2]))
        XCTAssertGreaterThan(stitched.stickyHeaderRowsRemoved, 0)
        XCTAssertLessThan(stitched.image.height, s1.height + s2.height)
    }

    func testVaultAnalyticsLivePrivacyAndPipelineBuilder() {
        let a = VaultEntry(id: "1", fileName: "a.png", mediaType: .image, width: 800, height: 600, byteCount: 1000, appName: "Xcode", ocrText: "line1\nold_error", providerId: .local, createdAtISO: "2026-12-29T00:00:00Z")
        let b = VaultEntry(id: "2", fileName: "b.png", mediaType: .image, width: 800, height: 600, byteCount: 1400, appName: "Xcode", ocrText: "line1\nfixed_ok", providerId: .oneDrive, createdAtISO: "2026-12-29T00:01:00Z")
        let diff = VaultAnalyticsEngine.diff(left: a, right: b)
        XCTAssertEqual(diff.addedLines, ["fixed_ok"])
        XCTAssertEqual(diff.removedLines, ["old_error"])
        XCTAssertEqual(diff.sizeDeltaBytes, 400)

        let sessions = VaultAnalyticsEngine.groupSessions(entries: [a, b])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.entryIds.count, 2)

        let match = LivePrivacyEngine.shouldMaskWindow(title: "DM from Alex", ownerName: "Slack", rules: LivePrivacyEngine.defaultRules)
        XCTAssertNotNil(match)

        let pipe = PipelineBuilder.build(from: "Capture window, redact secrets, add dark frame, upload to OneDrive and copy link")
        XCTAssertTrue(pipe.steps.contains("Capture Window"))
        XCTAssertTrue(pipe.steps.contains("Auto-Redact Secrets"))
        XCTAssertTrue(pipe.steps.contains("Upload to OneDrive"))
        XCTAssertTrue(pipe.steps.contains("Copy Share Link"))
    }
}
