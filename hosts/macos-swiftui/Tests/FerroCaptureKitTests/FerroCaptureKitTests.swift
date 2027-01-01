import AppKit
import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import FerroCaptureKit

final class FerroCaptureKitTests: XCTestCase {

    // MARK: - Hotkeys & Full Tray Menu (@ferro/hotkeys@1)

    func testHotkeyRegistryHasAll25ActionsWithZeroDefaultConflicts() {
        let registry = HotkeyRegistry()
        XCTAssertEqual(registry.bindings.count, 25)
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

    // MARK: - Expanded Live-Flow Coverage

    func testHotkeyRebindConflictsAndShortcutRoundTrip() throws {
        var registry = HotkeyRegistry()
        XCTAssertEqual(registry.bindings.count, 25)

        let parsed = try XCTUnwrap(HotkeyRegistry.parseShortcut("⇧⌘4"))
        let formatted = HotkeyRegistry.formatShortcut(modifiers: parsed.modifiers, keyToken: parsed.keyToken)
        XCTAssertEqual(formatted, "⇧⌘4")

        let prospectiveConflicts = registry.conflicts(ifSetting: .captureWindow, to: "⇧⌘4")
        XCTAssertTrue(prospectiveConflicts.contains(.captureRegion))

        registry.updateBinding(action: .captureWindow, shortcut: "⌃⌥W")
        XCTAssertEqual(registry.bindings.count, 25)
        XCTAssertEqual(registry.binding(for: .captureWindow)?.displayString, "⌃⌥W")
        XCTAssertTrue(registry.detectConflicts().isEmpty)

        // Reset back to default preset cleanly
        registry.applyPreset(.ferro)
        XCTAssertEqual(registry.bindings.count, 25)
        XCTAssertTrue(registry.detectConflicts().isEmpty)
    }

    func testImageStudioRenderAllAnnotationsCropScaleAndFormats() throws {
        let source = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 640, height: 360, hex: "#131926"))
        let allKinds: [VectorAnnotation] = [
            VectorAnnotation(kind: .arrow, x: 0.1, y: 0.2, width: 0.2, height: 0.15),
            VectorAnnotation(kind: .stepBadge, x: 0.05, y: 0.08, width: 0.06, height: 0.08, text: "1"),
            VectorAnnotation(kind: .rectangle, x: 0.3, y: 0.25, width: 0.2, height: 0.18),
            VectorAnnotation(kind: .text, x: 0.3, y: 0.5, width: 0.22, height: 0.08, text: "Key field"),
            VectorAnnotation(kind: .blurRedact, x: 0.5, y: 0.4, width: 0.3, height: 0.09),
            VectorAnnotation(kind: .spotlight, x: 0.2, y: 0.2, width: 0.5, height: 0.5),
            VectorAnnotation(kind: .crop, x: 0.05, y: 0.05, width: 0.9, height: 0.9),
            VectorAnnotation(kind: .demoSanitize, x: 0.1, y: 0.7, width: 0.28, height: 0.08, text: "demo@example.test"),
        ]

        let rendered2x = try XCTUnwrap(ImageStudioRenderer.render(
            source: source,
            annotations: allKinds,
            config: BeautifierConfig(padding: 20, cornerRadius: 10, shadowOpacity: 0.5, windowChrome: true),
            cropNormalized: CGRect(x: 0.0, y: 0.0, width: 0.5, height: 0.5),
            scale: 2.0
        ))
        // Cropped source: 320x180 -> 2x: 640x360; padding 20*2*2=80; chrome 28*2=56
        XCTAssertEqual(rendered2x.width, 720)
        XCTAssertEqual(rendered2x.height, 496)

        let png = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(rendered2x, format: .png))
        XCTAssertEqual(png.fileExtension, "png")
        XCTAssertFalse(png.isFallback)
        XCTAssertGreaterThan(png.data.count, 1000)

        let jpeg = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(rendered2x, format: .jpeg))
        XCTAssertEqual(jpeg.fileExtension, "jpg")
        XCTAssertFalse(jpeg.isFallback)
        // JPEG magic bytes FF D8
        XCTAssertEqual(jpeg.data.prefix(2), Data([0xFF, 0xD8]))

        let webp = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(rendered2x, format: .webp))
        XCTAssertTrue(["webp", "heic", "jpg"].contains(webp.fileExtension))
        XCTAssertGreaterThan(webp.data.count, 500)

        let pdf = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(rendered2x, format: .pdf))
        XCTAssertEqual(pdf.fileExtension, "pdf")
        XCTAssertEqual(String(decoding: pdf.data.prefix(5), as: UTF8.self), "%PDF-")
    }

    func testOAuthOrchestratorKeychainZeroSecretLeakAndHealth() async throws {
        final class MockHTTP: HTTPTransport, @unchecked Sendable {
            let handler: @Sendable (URLRequest) -> (Data, HTTPURLResponse)
            init(handler: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse)) { self.handler = handler }
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { handler(request) }
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-oauth-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let secrets = InMemorySecretStore()
        let connections = ProviderConnectionStore(stateDirectory: tmpDir)
        let http = MockHTTP { req in
            let body: String
            if req.url?.host == "oauth2.googleapis.com" {
                body = #"{"access_token":"ya29.secret_tok","refresh_token":"1//refresh_tok","token_type":"Bearer","expires_in":3600}"#
            } else {
                body = #"{"user":{"displayName":"Test User"}}"#
            }
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), resp)
        }
        let orch = OAuthPkceOrchestrator(
            secretStore: secrets,
            connectionStore: connections,
            http: http,
            browserOpener: { _ in true }
        )

        // Unsigned OAuth provider reports requiresSignIn
        let preHealth = await orch.testProviderHealth(providerId: .googleDrive, localVaultDirectory: tmpDir, vaultItemCount: 2)
        XCTAssertFalse(preHealth.isHealthy)
        XCTAssertTrue(preHealth.requiresSignIn)

        // Local vault reports healthy
        let localHealth = await orch.testProviderHealth(providerId: .local, localVaultDirectory: tmpDir, vaultItemCount: 2)
        XCTAssertTrue(localHealth.isHealthy)
        XCTAssertTrue(localHealth.detail.contains("2 items"))

        // PKCE token exchange + save + verify SecretStore holds token
        let tokenURL = try XCTUnwrap(URL(string: "https://oauth2.googleapis.com/token"))
        let bundle = try await orch.exchangeCodeForToken(
            tokenURL: tokenURL,
            clientId: "cid",
            code: "code123",
            redirectURI: "http://127.0.0.1:49000/callback",
            codeVerifier: PkceChallenge.generate().verifier
        )
        XCTAssertEqual(bundle.accessToken, "ya29.secret_tok")
        try orch.saveTokenBundle(bundle, for: .googleDrive)
        XCTAssertTrue(orch.connectedProviderIds().contains(.googleDrive))

        let postHealth = await orch.testProviderHealth(providerId: .googleDrive, localVaultDirectory: tmpDir, vaultItemCount: 2)
        XCTAssertTrue(postHealth.isHealthy)

        // Custom credentials never leak secret into provider-connections.json
        let s3Secret = "SUPER_SECRET_KEY_VALUE_98765"
        _ = try orch.saveCustomCredentials(
            providerId: .s3,
            endpointURL: "https://r2.example.dev",
            destinationOrBucket: "captures",
            region: "auto",
            cdnBaseURL: "https://cdn.example.dev",
            identity: "AKIA_TEST_KEY",
            secret: s3Secret
        )
        let connJSON = try String(contentsOf: tmpDir.appendingPathComponent("provider-connections.json"), encoding: .utf8)
        XCTAssertFalse(connJSON.contains(s3Secret), "Secrets must NEVER be written to provider-connections.json")
        XCTAssertEqual(orch.readCustomCredentials(for: .s3)?.secret, s3Secret)

        orch.disconnect(providerId: .s3)
        XCTAssertNil(orch.readCustomCredentials(for: .s3))
    }

    func testStorageUploadServiceLocalGooglePhotosAndPersistentDlq() async throws {
        final class MockUploadHTTP: HTTPTransport, @unchecked Sendable {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let url = request.url!
                let body: String
                if url.path.contains("/uploads") {
                    body = "upload-token-123"
                } else {
                    body = #"{"newMediaItemResults":[{"mediaItem":{"id":"m1"}}]}"#
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), resp)
            }
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-upload-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let srcFile = tmpDir.appendingPathComponent("shot.png")
        try Data("fake-png-bytes".utf8).write(to: srcFile)

        let secrets = InMemorySecretStore()
        let connections = ProviderConnectionStore(stateDirectory: tmpDir)
        let orch = OAuthPkceOrchestrator(
            secretStore: secrets,
            connectionStore: connections,
            http: MockUploadHTTP(),
            browserOpener: { _ in true }
        )
        try orch.saveTokenBundle(OAuthTokenBundle(accessToken: "gp-tok"), for: .googlePhotos)

        let svc = StorageUploadService(orchestrator: orch, stateDirectory: tmpDir, http: MockUploadHTTP())

        // Offline enqueue persists to upload-queue.json
        let offlineEnv = UploadEnvelope(
            correlationId: "c-off",
            vaultEntryId: "v-off",
            providerId: .dropbox,
            fileName: "offline.png",
            sha256: "sha-off",
            byteCount: 14
        )
        let queued = await svc.upload(envelope: offlineEnv, fileURL: srcFile, isOnline: false)
        XCTAssertEqual(queued.receipt.status, .queuedOffline)
        XCTAssertEqual(svc.queuedCount(), 1)

        let reloaded = IdempotentUploadRouter.load(from: tmpDir.appendingPathComponent("upload-queue.json"))
        XCTAssertEqual(reloaded.dlq.count, 1)
        XCTAssertEqual(reloaded.dlq.first?.sha256, "sha-off")

        // Google Photos upload returns nil shareLink (2025 API policy)
        let gpEnv = UploadEnvelope(
            correlationId: "c-gp",
            vaultEntryId: "v-gp",
            providerId: .googlePhotos,
            fileName: "shot.png",
            sha256: "sha-gp",
            byteCount: 14
        )
        let gpOut = await svc.upload(envelope: gpEnv, fileURL: srcFile, isOnline: true)
        XCTAssertEqual(gpOut.receipt.status, .uploaded)
        XCTAssertNil(gpOut.shareLink)
        XCTAssertNil(gpOut.errorMessage)

        // Duplicate upload deduplicates cleanly
        let dupOut = await svc.upload(envelope: gpEnv, fileURL: srcFile, isOnline: true)
        XCTAssertEqual(dupOut.receipt.status, .deduplicated)

        // Retry offline DLQ
        let retried = svc.retryPendingQueue(isOnline: true)
        XCTAssertEqual(retried.count, 1)
        XCTAssertEqual(retried.first?.status, .uploaded)
        XCTAssertEqual(svc.queuedCount(), 0)
    }

    func testOAuthRefreshTokenIfNeededPersistsNewBundle() async throws {
        final class RefreshMockHTTP: HTTPTransport, @unchecked Sendable {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let bodyStr = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                XCTAssertTrue(bodyStr.contains("grant_type=refresh_token"))
                XCTAssertTrue(bodyStr.contains("refresh_token=orig-refresh"))
                let json = #"{"access_token":"refreshed-tok-99","token_type":"Bearer","expires_in":3600}"#
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(json.utf8), resp)
            }
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-refresh-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let secrets = InMemorySecretStore()
        let orch = OAuthPkceOrchestrator(
            secretStore: secrets,
            connectionStore: ProviderConnectionStore(stateDirectory: tmpDir),
            http: RefreshMockHTTP(),
            browserOpener: { _ in true },
            plistApps: [:],
            environment: ["FERRO_OAUTH_GOOGLE_CLIENT_ID": "test-google-client-id"]
        )

        let now = Date(timeIntervalSince1970: 1_798_560_000)
        let expiredISO = FastTimestamp.iso8601UTC(now.addingTimeInterval(30)) // within 60s skew
        XCTAssertNotNil(FastTimestamp.parseISO8601UTC(expiredISO))
        let expiringBundle = OAuthTokenBundle(
            accessToken: "old-tok",
            refreshToken: "orig-refresh",
            tokenType: "Bearer",
            expiresAtISO: expiredISO
        )
        XCTAssertTrue(orch.isTokenExpiring(expiringBundle, withinSeconds: 60, now: now))
        try orch.saveTokenBundle(expiringBundle, for: .googleDrive)

        let refreshed = try await orch.refreshTokenIfNeeded(for: .googleDrive, skewSeconds: 60, now: now)
        XCTAssertEqual(refreshed.accessToken, "refreshed-tok-99")
        XCTAssertEqual(refreshed.refreshToken, "orig-refresh", "Must retain existing refresh_token if omitted by server")
        XCTAssertFalse(orch.isTokenExpiring(refreshed, withinSeconds: 60, now: now))
        XCTAssertEqual(orch.readTokenBundle(for: .googleDrive)?.accessToken, "refreshed-tok-99")
    }

    func testVisionImageDimensionsAndPiiRegionDetection() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-vision-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Render a crisp image containing an API key and email so Vision can read it
        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 900, height: 220, hex: "#0f172a"))
        let anns = [
            VectorAnnotation(kind: .text, x: 0.05, y: 0.30, width: 0.85, height: 0.35, text: "sk-live-1234567890abcdef", hexColor: "#0f172a"),
        ]
        let rendered = try XCTUnwrap(ImageStudioRenderer.render(
            source: src,
            annotations: anns,
            config: BeautifierConfig(padding: 0, cornerRadius: 0, shadowOpacity: 0, windowChrome: false)
        ))
        let pngData = try XCTUnwrap(ImageStudioRenderer.encode(rendered, format: .png))
        let imgURL = tmpDir.appendingPathComponent("secret.png")
        try pngData.write(to: imgURL)

        let dims = try XCTUnwrap(CaptureEngine.imageDimensions(at: imgURL))
        XCTAssertEqual(dims.width, rendered.width)
        XCTAssertEqual(dims.height, rendered.height)

        let regions = try CaptureEngine.detectPiiRegions(inCGImage: rendered)
        XCTAssertFalse(regions.isEmpty, "Vision must detect rendered sk-live secret bounding box")
        if let first = regions.first {
            XCTAssertGreaterThanOrEqual(first.x, 0.0)
            XCTAssertLessThanOrEqual(first.x + first.width, 1.001)
            XCTAssertGreaterThanOrEqual(first.y, 0.0)
            XCTAssertLessThanOrEqual(first.y + first.height, 1.001)
            XCTAssertGreaterThan(first.width, 0.05)
            XCTAssertGreaterThan(first.height, 0.02)
        }
    }

    // MARK: - Slice 02: AppSettingsStore & Capture Defaults

    func testAppSettingsStoreRoundTripDefaultsAndPartialFallback() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-settings-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = AppSettingsStore(stateDirectory: tmpDir)
        XCTAssertEqual(store.fileURL.lastPathComponent, "settings.json")

        // Missing file returns defaults cleanly
        let initial = store.load()
        XCTAssertEqual(initial, AppSettings.default)
        XCTAssertEqual(initial.defaultImageFormat, "PNG")
        XCTAssertEqual(initial.defaultRetinaScale, "2×")
        XCTAssertTrue(initial.includeWindowShadow)
        XCTAssertTrue(initial.autoCopyToClipboard)
        XCTAssertEqual(initial.filenameTemplate, "{date}_{time}_{app}.{ext}")
        XCTAssertEqual(initial.videoCodec, "H.264 Hardware")
        XCTAssertEqual(initial.videoFps, "60 fps")
        XCTAssertTrue(initial.separateAudioTracks)
        XCTAssertTrue(initial.launchAtLogin)
        XCTAssertTrue(initial.keepInTray)
        XCTAssertTrue(initial.showTrayShortcuts)
        XCTAssertEqual(initial.themeId, "ferro")

        // Round-trip every persisted setting field
        var custom = AppSettings.default
        custom.launchAtLogin = false
        custom.keepInTray = false
        custom.showTrayShortcuts = false
        custom.defaultImageFormat = "JPEG"
        custom.defaultRetinaScale = "1×"
        custom.includeWindowShadow = false
        custom.autoCopyToClipboard = false
        custom.filenameTemplate = "{app}-{date}.{ext}"
        custom.videoCodec = "ProRes 422"
        custom.videoFps = "30 fps"
        custom.separateAudioTracks = false
        custom.systemAudioOn = false
        custom.micOn = false
        custom.replaySeconds = 120
        custom.countdownSeconds = 5
        custom.hideDesktopIcons = false
        custom.themeId = "nord"
        custom.defaultProviderId = StorageProviderId.googleDrive.rawValue
        custom.localVaultPath = "/tmp/custom-vault"
        custom.aiOfflineOnly = false
        custom.aiProposeMode = false
        custom.videoAutoZoom = false
        custom.videoMotionBlur = false
        custom.videoClickRipples = true
        custom.videoCursorSmoothing = 0.42
        custom.videoWebcamLayout = "Hidden"
        custom.videoExportFormat = "MOV · HEVC"
        custom.videoSizeTarget = "Slack ≤ 8 MB"

        try store.save(custom)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL.path))
        let reloaded = store.load()
        XCTAssertEqual(reloaded, custom)

        // Partial legacy JSON falls back missing keys to defaults
        try Data(#"{"defaultImageFormat":"WebP","replaySeconds":30}"#.utf8).write(to: store.fileURL, options: .atomic)
        let partial = store.load()
        XCTAssertEqual(partial.defaultImageFormat, "WebP")
        XCTAssertEqual(partial.replaySeconds, 30)
        XCTAssertEqual(partial.videoCodec, "H.264 Hardware")
        XCTAssertTrue(partial.includeWindowShadow)

        // Corrupt JSON falls back safely to defaults
        try Data("{not valid json".utf8).write(to: store.fileURL, options: .atomic)
        XCTAssertEqual(store.load(), AppSettings.default)

        // Reset restores and persists defaults
        try store.save(custom)
        let reset = try store.reset()
        XCTAssertEqual(reset, AppSettings.default)
        XCTAssertEqual(store.load(), AppSettings.default)
    }

    func testCaptureEngineWindowShadowArguments() {
        let outURL = URL(fileURLWithPath: "/tmp/test-window.png")
        let withShadow = CaptureEngine.screenCaptureArguments(
            outputURL: outURL,
            mode: "window",
            windowId: 42,
            includeWindowShadow: true
        )
        XCTAssertFalse(withShadow.contains("-o"))
        XCTAssertTrue(withShadow.contains("-l"))
        XCTAssertTrue(withShadow.contains("42"))
        XCTAssertEqual(withShadow.last, "/tmp/test-window.png")

        let noShadow = CaptureEngine.screenCaptureArguments(
            outputURL: outURL,
            mode: "window",
            windowId: 42,
            includeWindowShadow: false
        )
        XCTAssertTrue(noShadow.contains("-o"))
        XCTAssertTrue(noShadow.contains("-l"))

        let regionArgs = CaptureEngine.screenCaptureArguments(
            outputURL: outURL,
            mode: "region",
            region: "10,20,300,200",
            includeWindowShadow: false
        )
        XCTAssertFalse(regionArgs.contains("-o"))
        XCTAssertTrue(regionArgs.contains("-R"))
        XCTAssertTrue(regionArgs.contains("10,20,300,200"))
    }

    func testScreenCaptureArgumentsIncludeCursorAndPlaySoundFlags() {
        let outURL = URL(fileURLWithPath: "/tmp/test-flags.png")

        let defaults = CaptureEngine.screenCaptureArguments(outputURL: outURL, mode: "display")
        XCTAssertTrue(defaults.contains("-x"))
        XCTAssertFalse(defaults.contains("-C"))

        let withCursor = CaptureEngine.screenCaptureArguments(
            outputURL: outURL,
            mode: "region",
            region: "0,0,100,100",
            includeCursor: true
        )
        XCTAssertTrue(withCursor.contains("-x"))
        XCTAssertTrue(withCursor.contains("-C"))

        let withSound = CaptureEngine.screenCaptureArguments(
            outputURL: outURL,
            mode: "display",
            playSound: true
        )
        XCTAssertFalse(withSound.contains("-x"))
        XCTAssertFalse(withSound.contains("-C"))
    }

    func testCaptureDefaultsProcessorFormatsScaleAndTemplate() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-defaults-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 400, height: 200, hex: "#334155"))
        let pngBytes = try XCTUnwrap(ImageStudioRenderer.encode(src, format: .png))
        let fixedDate = Date(timeIntervalSince1970: 1_798_560_000)

        // 1. JPEG with 1x scale from 2x backing display
        let tempJpegSrc = tmpDir.appendingPathComponent(".tmp-jpeg.png")
        try pngBytes.write(to: tempJpegSrc)
        let jpegOut = try CaptureDefaultsProcessor.finalizeCapture(
            tempPNGURL: tempJpegSrc,
            targetDirectory: tmpDir,
            filenameTemplate: "{app}_shot.{ext}",
            appSlug: "region",
            formatLabel: "JPEG",
            retinaScaleLabel: "1×",
            sourceBackingScale: 2.0,
            date: fixedDate
        )
        XCTAssertEqual(jpegOut.fileExtension, "jpg")
        XCTAssertEqual(jpegOut.finalURL.lastPathComponent, "region_shot.jpg")
        XCTAssertEqual(jpegOut.width, 200)
        XCTAssertEqual(jpegOut.height, 100)
        XCTAssertEqual(jpegOut.data.prefix(2), Data([0xFF, 0xD8]))
        XCTAssertFalse(jpegOut.isFallback)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempJpegSrc.path))

        // 2. PNG with 2x scale preserves original dimensions
        let tempPngSrc = tmpDir.appendingPathComponent(".tmp-png.png")
        try pngBytes.write(to: tempPngSrc)
        let pngOut = try CaptureDefaultsProcessor.finalizeCapture(
            tempPNGURL: tempPngSrc,
            targetDirectory: tmpDir,
            filenameTemplate: "{app}_2x.{ext}",
            appSlug: "window",
            formatLabel: "PNG",
            retinaScaleLabel: "2×",
            sourceBackingScale: 2.0,
            date: fixedDate
        )
        XCTAssertEqual(pngOut.fileExtension, "png")
        XCTAssertEqual(pngOut.finalURL.lastPathComponent, "window_2x.png")
        XCTAssertEqual(pngOut.width, 400)
        XCTAssertEqual(pngOut.height, 200)
        XCTAssertFalse(pngOut.isFallback)

        // 3. WebP encodes honestly (webp or fallback heic/jpg with matching extension)
        let tempWebpSrc = tmpDir.appendingPathComponent(".tmp-webp.png")
        try pngBytes.write(to: tempWebpSrc)
        let webpOut = try CaptureDefaultsProcessor.finalizeCapture(
            tempPNGURL: tempWebpSrc,
            targetDirectory: tmpDir,
            filenameTemplate: "{app}_web.{ext}",
            appSlug: "region",
            formatLabel: "WebP",
            retinaScaleLabel: "2×",
            sourceBackingScale: 2.0,
            date: fixedDate
        )
        XCTAssertEqual(webpOut.fileExtension, "webp")
        XCTAssertFalse(webpOut.isFallback)
        XCTAssertTrue(webpOut.finalURL.lastPathComponent.hasSuffix(".webp"))
        XCTAssertTrue(webpOut.data.starts(with: Data("RIFF".utf8)))
        XCTAssertGreaterThan(webpOut.data.count, 20)
    }

    // MARK: - Slice 03: Zero-Config OAuth Foundation

    func testNoFakeOAuthPlaceholderClientIdsRemain() {
        let forbidden: Set<String> = [
            "ferro-capture-google.apps.googleusercontent.com",
            "ferro-capture-msgraph-app-id",
            "ferro-capture-dropbox-app-key",
            "ferro-capture-box-client-id",
        ]
        for provider in StorageProviderCatalog.defaultProviders(isAppleOS: true) {
            if let cid = provider.defaultClientId {
                XCTAssertFalse(forbidden.contains(cid), "Fake placeholder client ID remains on \(provider.id.rawValue)")
                XCTAssertTrue(cid.isEmpty, "OAuth providers must not ship hardcoded client IDs")
            }
        }
        // Unconfigured provider must not produce a broken authorization URL
        let gdrive = StorageProviderCatalog.provider(for: .googleDrive)!
        let resolved = OAuthAppConfig.resolve(
            for: .googleDrive,
            customClientId: nil,
            customClientSecret: nil,
            plistApps: [:],
            environment: [:]
        )
        XCTAssertNil(resolved)
        let missingErr = OAuthAppConfig.missingConfigError(for: gdrive)
        XCTAssertTrue(missingErr.localizedDescription.contains("FERRO_OAUTH_GOOGLE_CLIENT_ID"))
        XCTAssertTrue(missingErr.localizedDescription.contains("OAUTH_APP_REGISTRATION.md"))
    }

    func testOAuthAppConfigPriorityResolution() {
        let plistApps: [String: OAuthAppEntry] = [
            "google": OAuthAppEntry(clientId: "plist-google-id", clientSecret: "plist-google-sec"),
            "onedrive": OAuthAppEntry(clientId: "plist-od-id", clientSecret: nil),
        ]
        let env: [String: String] = [
            "FERRO_OAUTH_GOOGLE_CLIENT_ID": "env-google-id",
            "FERRO_OAUTH_GOOGLE_CLIENT_SECRET": "env-google-sec",
            "FERRO_OAUTH_DROPBOX_CLIENT_ID": "env-db-id",
            "FERRO_OAUTH_DROPBOX_CLIENT_SECRET": "env-db-sec",
            "FERRO_OAUTH_BOX_CLIENT_ID": "   ",
        ]

        // 1. User BYO override wins over plist & env
        let overrideCreds = OAuthAppConfig.resolve(
            for: .googleDrive,
            customClientId: "  user-google-id  ",
            customClientSecret: "  user-google-sec  ",
            plistApps: plistApps,
            environment: env
        )
        XCTAssertEqual(overrideCreds?.clientId, "user-google-id")
        XCTAssertEqual(overrideCreds?.clientSecret, "user-google-sec")
        XCTAssertEqual(overrideCreds?.source, .userOverride)

        // 2. Bundle Info.plist wins over env (and Google Photos shares Google key)
        let plistCreds = OAuthAppConfig.resolve(
            for: .googlePhotos,
            customClientId: "   ",
            customClientSecret: nil,
            plistApps: plistApps,
            environment: env
        )
        XCTAssertEqual(plistCreds?.clientId, "plist-google-id")
        XCTAssertEqual(plistCreds?.clientSecret, "plist-google-sec")
        XCTAssertEqual(plistCreds?.source, .bundleInfoPlist)

        // 3. Env fallback when neither override nor plist is present
        let envCreds = OAuthAppConfig.resolve(
            for: .dropbox,
            customClientId: nil,
            customClientSecret: nil,
            plistApps: plistApps,
            environment: env
        )
        XCTAssertEqual(envCreds?.clientId, "env-db-id")
        XCTAssertEqual(envCreds?.clientSecret, "env-db-sec")
        XCTAssertEqual(envCreds?.source, .environment)

        // 4. Whitespace-only env value resolves to nil
        let boxCreds = OAuthAppConfig.resolve(
            for: .box,
            customClientId: nil,
            customClientSecret: nil,
            plistApps: plistApps,
            environment: env
        )
        XCTAssertNil(boxCreds)

        // 5. extractPlistApps parses nested Info.plist dictionary safely
        let extracted = OAuthAppConfig.extractPlistApps(from: [
            OAuthAppConfig.infoPlistKey: [
                "box": ["clientId": "plist-box-id", "clientSecret": "plist-box-sec"],
                "onedrive": ["clientId": "plist-od-id", "clientSecret": "   "],
            ]
        ])
        XCTAssertEqual(extracted["box"]?.clientId, "plist-box-id")
        XCTAssertEqual(extracted["box"]?.clientSecret, "plist-box-sec")
        XCTAssertEqual(extracted["onedrive"]?.clientId, "plist-od-id")
        XCTAssertNil(extracted["onedrive"]?.clientSecret)
    }

    func testOAuthLoopbackServerPreferredPortAndFallback() throws {
        // Bind an ephemeral port first to learn a free port, then test preferredPort binding + busy fallback
        let probe = OAuthLoopbackServer()
        let freePort = try probe.start(preferredPort: nil)
        XCTAssertGreaterThan(freePort, 0)
        probe.stop()

        let primary = OAuthLoopbackServer()
        let boundPreferred = try primary.start(preferredPort: UInt16(freePort))
        defer { primary.stop() }
        XCTAssertEqual(boundPreferred, freePort)

        // Busy preferred port falls back cleanly to a different ephemeral port
        let fallback = OAuthLoopbackServer()
        let fallbackPort = try fallback.start(preferredPort: UInt16(freePort))
        defer { fallback.stop() }
        XCTAssertGreaterThan(fallbackPort, 0)
        XCTAssertNotEqual(fallbackPort, freePort)
    }

    func testOAuthClientSecretInTokenExchangeAndRefresh() async throws {
        final class RecordingHTTP: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _bodies: [String] = []
            var bodies: [String] { lock.withLock { _bodies } }

            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                lock.withLock { _bodies.append(body) }
                let json = #"{"access_token":"tok-abc","refresh_token":"ref-abc","token_type":"Bearer","expires_in":3600}"#
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(json.utf8), resp)
            }
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-secret-oauth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let secrets = InMemorySecretStore()
        let connections = ProviderConnectionStore(stateDirectory: tmpDir)
        let http = RecordingHTTP()
        let orch = OAuthPkceOrchestrator(
            secretStore: secrets,
            connectionStore: connections,
            http: http,
            browserOpener: { _ in true },
            plistApps: [:],
            environment: [
                "FERRO_OAUTH_GOOGLE_CLIENT_ID": "env-gid",
                "FERRO_OAUTH_GOOGLE_CLIENT_SECRET": "env-gsecret-42",
            ]
        )

        let tokenURL = try XCTUnwrap(URL(string: "https://oauth2.googleapis.com/token"))
        // Without clientSecret: body must NOT contain client_secret
        _ = try await orch.exchangeCodeForToken(
            tokenURL: tokenURL,
            clientId: "cid-public",
            code: "code-1",
            redirectURI: "http://127.0.0.1:49001/callback",
            codeVerifier: "verifier-1",
            clientSecret: nil
        )
        XCTAssertFalse(http.bodies[0].contains("client_secret="))

        // With clientSecret: body MUST contain client_secret
        _ = try await orch.exchangeCodeForToken(
            tokenURL: tokenURL,
            clientId: "cid-conf",
            code: "code-2",
            redirectURI: "http://127.0.0.1:49001/callback",
            codeVerifier: "verifier-2",
            clientSecret: "sec-value-99"
        )
        XCTAssertTrue(http.bodies[1].contains("client_secret=sec-value-99"))

        // Refresh picks up env client_secret
        let now = Date(timeIntervalSince1970: 1_798_560_000)
        try orch.saveTokenBundle(
            OAuthTokenBundle(
                accessToken: "old",
                refreshToken: "ref-old",
                expiresAtISO: FastTimestamp.iso8601UTC(now.addingTimeInterval(-10))
            ),
            for: .googleDrive
        )
        _ = try await orch.refreshTokenIfNeeded(for: .googleDrive, skewSeconds: 60, now: now)
        XCTAssertTrue(http.bodies[2].contains("client_id=env-gid"))
        XCTAssertTrue(http.bodies[2].contains("client_secret=env-gsecret-42"))

        // Custom OAuth override keeps client secret strictly in SecretStore (never in provider-connections.json)
        let byoSecret = "BYO_OAUTH_SECRET_NEVER_IN_JSON"
        try orch.saveCustomOAuthOverride(for: .box, clientId: "byo-box-id", clientSecret: byoSecret)
        XCTAssertEqual(orch.readCustomOAuthClientId(for: .box), "byo-box-id")
        XCTAssertEqual(orch.readCustomOAuthClientSecret(for: .box), byoSecret)
        let connFile = tmpDir.appendingPathComponent("provider-connections.json")
        if let json = try? String(contentsOf: connFile, encoding: .utf8) {
            XCTAssertFalse(json.contains(byoSecret))
        }
        orch.clearCustomOAuthOverride(for: .box)
        XCTAssertNil(orch.readCustomOAuthClientId(for: .box))
        XCTAssertNil(orch.readCustomOAuthClientSecret(for: .box))
    }

    func testOAuthRealAccountIdentityParsingAndFallback() async throws {
        // Direct parser checks across all 5 OAuth providers
        let gdData = Data(#"{"user":{"displayName":"Ada Lovelace","emailAddress":"ada@helms.ai"}}"#.utf8)
        XCTAssertEqual(OAuthPkceOrchestrator.parseAccountIdentity(providerId: .googleDrive, data: gdData), "Ada Lovelace (ada@helms.ai)")

        let gpData = Data(#"{"name":"Ada L","email":"ada@gmail.com"}"#.utf8)
        XCTAssertEqual(OAuthPkceOrchestrator.parseAccountIdentity(providerId: .googlePhotos, data: gpData), "Ada L (ada@gmail.com)")

        let odData = Data(#"{"displayName":"Grace Hopper","userPrincipalName":"grace@contoso.com"}"#.utf8)
        XCTAssertEqual(OAuthPkceOrchestrator.parseAccountIdentity(providerId: .oneDrive, data: odData), "Grace Hopper (grace@contoso.com)")

        let dbData = Data(#"{"email":"alan@example.org","name":{"display_name":"Alan Turing"}}"#.utf8)
        XCTAssertEqual(OAuthPkceOrchestrator.parseAccountIdentity(providerId: .dropbox, data: dbData), "Alan Turing (alan@example.org)")

        let boxData = Data(#"{"name":"Katherine Johnson","login":"kj@nasa.gov"}"#.utf8)
        XCTAssertEqual(OAuthPkceOrchestrator.parseAccountIdentity(providerId: .box, data: boxData), "Katherine Johnson (kj@nasa.gov)")

        // Mocked HTTP fetch: success vs offline error fallback
        final class ProfileMockHTTP: HTTPTransport, @unchecked Sendable {
            let status: Int
            let body: String
            init(status: Int, body: String) { self.status = status; self.body = body }
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), resp)
            }
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-identity-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let okOrch = OAuthPkceOrchestrator(
            secretStore: InMemorySecretStore(),
            connectionStore: ProviderConnectionStore(stateDirectory: tmpDir),
            http: ProfileMockHTTP(status: 200, body: #"{"user":{"displayName":"Ryan","emailAddress":"ryan@helms.ai"}}"#),
            browserOpener: { _ in true },
            plistApps: [:],
            environment: [:]
        )
        let okIdentity = await okOrch.fetchAccountIdentity(
            providerId: .googleDrive,
            token: OAuthTokenBundle(accessToken: "tok")
        )
        XCTAssertEqual(okIdentity, "Ryan (ryan@helms.ai)")

        let failOrch = OAuthPkceOrchestrator(
            secretStore: InMemorySecretStore(),
            connectionStore: ProviderConnectionStore(stateDirectory: tmpDir),
            http: ProfileMockHTTP(status: 503, body: ""),
            browserOpener: { _ in true },
            plistApps: [:],
            environment: [:]
        )
        let failIdentity = await failOrch.fetchAccountIdentity(
            providerId: .googleDrive,
            token: OAuthTokenBundle(accessToken: "tok")
        )
        XCTAssertNil(failIdentity)
    }

    // MARK: - Slice 04: Full Storage Provider Parity

    private final class ScriptedHTTPTransport: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [URLRequest] = []
        private let handler: @Sendable (URLRequest, Int) -> (Data, HTTPURLResponse)

        init(handler: @escaping @Sendable (URLRequest, Int) -> (Data, HTTPURLResponse)) {
            self.handler = handler
        }

        var requests: [URLRequest] {
            lock.withLock { _requests }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let index = lock.withLock { () -> Int in
                let i = _requests.count
                _requests.append(request)
                return i
            }
            return handler(request, index)
        }
    }

    private func makeTestOrchestrator(
        stateDir: URL,
        http: HTTPTransport,
        oauthTokens: [StorageProviderId: OAuthTokenBundle] = [:]
    ) throws -> OAuthPkceOrchestrator {
        let orch = OAuthPkceOrchestrator(
            secretStore: InMemorySecretStore(),
            connectionStore: ProviderConnectionStore(stateDirectory: stateDir),
            http: http,
            browserOpener: { _ in true },
            plistApps: [:],
            environment: [:]
        )
        for (provider, token) in oauthTokens {
            try orch.saveTokenBundle(token, for: provider)
        }
        return orch
    }

    func testOneDriveSinglePutAtAndBelow4MiB() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-od-single-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let http = ScriptedHTTPTransport { req, _ in
            let json = #"{"id":"item-1","webUrl":"https://1drv.ms/u/s!single"}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), resp)
        }
        let orch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: http,
            oauthTokens: [.oneDrive: OAuthTokenBundle(accessToken: "od-tok")]
        )
        let adapter = RemoteProviderUploadAdapter(providerId: .oneDrive, orchestrator: orch, http: http)
        let exactLimit = Data(repeating: 0xAB, count: 4 * 1024 * 1024)
        let env = UploadEnvelope(
            correlationId: "od-1",
            vaultEntryId: "v-od-1",
            providerId: .oneDrive,
            fileName: "shot.png",
            sha256: "sha-od-1",
            byteCount: exactLimit.count
        )
        let outcome = try await adapter.upload(envelope: env, data: exactLimit)

        XCTAssertEqual(outcome.remotePath, "/Apps/FerroCapture/shot.png")
        XCTAssertEqual(outcome.shareLink, "https://1drv.ms/u/s!single")
        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(http.requests[0].httpMethod, "PUT")
        XCTAssertTrue(http.requests[0].url!.path.contains("special/approot:/shot.png:/content"))
        XCTAssertFalse(http.requests[0].url!.path.contains("createUploadSession"))
    }

    func testOneDriveChunkedUploadAbove4MiB() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-od-chunked-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let totalBytes = 7_000_000
        let payload = Data((0..<totalBytes).map { UInt8($0 & 0xFF) })
        let http = ScriptedHTTPTransport { req, idx in
            let url = req.url!
            if idx == 0 {
                let json = #"{"uploadUrl":"https://sn3302.up.1drv.com/up/session-xyz?tempauth=abc"}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            } else if idx < 3 {
                let json = #"{"nextExpectedRanges":["next"]}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!)
            } else {
                let json = #"{"id":"chunked-item","webUrl":"https://1drv.ms/u/s!chunked"}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
        }
        let orch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: http,
            oauthTokens: [.oneDrive: OAuthTokenBundle(accessToken: "od-tok")]
        )
        let adapter = RemoteProviderUploadAdapter(providerId: .oneDrive, orchestrator: orch, http: http)
        let env = UploadEnvelope(
            correlationId: "od-2",
            vaultEntryId: "v-od-2",
            providerId: .oneDrive,
            fileName: "recording.mp4",
            sha256: "sha-od-2",
            byteCount: payload.count
        )
        let outcome = try await adapter.upload(envelope: env, data: payload)

        XCTAssertEqual(outcome.remotePath, "/Apps/FerroCapture/recording.mp4")
        XCTAssertEqual(outcome.shareLink, "https://1drv.ms/u/s!chunked")
        XCTAssertEqual(http.requests.count, 4)

        // Request 0: createUploadSession
        XCTAssertEqual(http.requests[0].httpMethod, "POST")
        XCTAssertTrue(http.requests[0].url!.path.contains("special/approot:/recording.mp4:/createUploadSession"))
        XCTAssertEqual(http.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer od-tok")

        // Requests 1..3: sequential 3,276,800-byte PUT chunks without Authorization leak
        let expectedRanges = [
            "bytes 0-3276799/7000000",
            "bytes 3276800-6553599/7000000",
            "bytes 6553600-6999999/7000000",
        ]
        var reassembled = Data()
        for (i, expectedRange) in expectedRanges.enumerated() {
            let chunkReq = http.requests[i + 1]
            XCTAssertEqual(chunkReq.httpMethod, "PUT")
            XCTAssertEqual(chunkReq.url?.host, "sn3302.up.1drv.com")
            XCTAssertEqual(chunkReq.value(forHTTPHeaderField: "Content-Range"), expectedRange)
            XCTAssertNil(chunkReq.value(forHTTPHeaderField: "Authorization"), "Must not forward Bearer token to pre-auth uploadUrl")
            reassembled.append(try XCTUnwrap(chunkReq.httpBody))
        }
        XCTAssertEqual(reassembled, payload)
    }

    func testDropboxShareLinkCreation409FallbackAndFailureGrace() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. Happy path: upload + create_shared_link_with_settings
        let okHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if url.path == "/2/files/upload" {
                let json = #"{"id":"id:1","path_display":"/Apps/FerroCapture/db.png"}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let json = #"{"url":"https://www.dropbox.com/s/new123/db.png?dl=0"}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let okOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: okHTTP,
            oauthTokens: [.dropbox: OAuthTokenBundle(accessToken: "db-tok")]
        )
        let okAdapter = RemoteProviderUploadAdapter(providerId: .dropbox, orchestrator: okOrch, http: okHTTP)
        let env = UploadEnvelope(
            correlationId: "db-1",
            vaultEntryId: "v-db-1",
            providerId: .dropbox,
            fileName: "db.png",
            sha256: "sha-db-1",
            byteCount: 4
        )
        let okOutcome = try await okAdapter.upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(okOutcome.remotePath, "/Apps/FerroCapture/db.png")
        XCTAssertEqual(okOutcome.shareLink, "https://www.dropbox.com/s/new123/db.png?dl=0")
        XCTAssertEqual(okHTTP.requests.count, 2)
        XCTAssertEqual(okHTTP.requests[1].url?.absoluteString, "https://api.dropboxapi.com/2/sharing/create_shared_link_with_settings")
        let shareBody = try XCTUnwrap(okHTTP.requests[1].httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(shareBody.contains(#""requested_visibility":"public""#))
        XCTAssertTrue(shareBody.contains("/Apps/FerroCapture/db.png"))

        // 2. 409 shared_link_already_exists with embedded metadata.url
        let conflictMetaHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if url.path == "/2/files/upload" {
                return (Data(#"{"path_display":"/Apps/FerroCapture/db.png"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let json = #"{"error":{"shared_link_already_exists":{"metadata":{"url":"https://www.dropbox.com/s/existing99/db.png?dl=0"}}}}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 409, httpVersion: nil, headerFields: nil)!)
        }
        let conflictMetaOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: conflictMetaHTTP,
            oauthTokens: [.dropbox: OAuthTokenBundle(accessToken: "db-tok")]
        )
        let conflictMetaOut = try await RemoteProviderUploadAdapter(providerId: .dropbox, orchestrator: conflictMetaOrch, http: conflictMetaHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(conflictMetaOut.shareLink, "https://www.dropbox.com/s/existing99/db.png?dl=0")

        // 3. 409 without metadata falls back to list_shared_links
        let listFallbackHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            switch url.path {
            case "/2/files/upload":
                return (Data(#"{"path_display":"/Apps/FerroCapture/db.png"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            case "/2/sharing/create_shared_link_with_settings":
                return (Data(#"{"error":{".tag":"shared_link_already_exists"}}"#.utf8), HTTPURLResponse(url: url, statusCode: 409, httpVersion: nil, headerFields: nil)!)
            case "/2/sharing/list_shared_links":
                return (Data(#"{"links":[{"url":"https://www.dropbox.com/s/listed77/db.png?dl=0"}]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            default:
                return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
        }
        let listFallbackOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: listFallbackHTTP,
            oauthTokens: [.dropbox: OAuthTokenBundle(accessToken: "db-tok")]
        )
        let listFallbackOut = try await RemoteProviderUploadAdapter(providerId: .dropbox, orchestrator: listFallbackOrch, http: listFallbackHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(listFallbackOut.shareLink, "https://www.dropbox.com/s/listed77/db.png?dl=0")

        // 4. Share link creation error (500) does NOT fail upload
        let failLinkHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if url.path == "/2/files/upload" {
                return (Data(#"{"path_display":"/Apps/FerroCapture/db.png"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            return (Data("err".utf8), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let failLinkOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: failLinkHTTP,
            oauthTokens: [.dropbox: OAuthTokenBundle(accessToken: "db-tok")]
        )
        let failLinkOut = try await RemoteProviderUploadAdapter(providerId: .dropbox, orchestrator: failLinkOrch, http: failLinkHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(failLinkOut.remotePath, "/Apps/FerroCapture/db.png")
        XCTAssertNil(failLinkOut.shareLink)
    }

    func testBoxFolderCreateCacheUploadAndSharedLink() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-box-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let http = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "GET" && url.path == "/2.0/folders/0/items" {
                return (Data(#"{"entries":[]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.path == "/2.0/folders" {
                return (Data(#"{"id":"folder-42","name":"FerroCapture"}"#.utf8), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.host == "upload.box.com" {
                return (Data(#"{"entries":[{"id":"file-99","name":"b.png"}]}"#.utf8), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "PUT" && url.path == "/2.0/files/file-99" {
                return (Data(#"{"id":"file-99","shared_link":{"url":"https://app.box.com/s/openlink99"}}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let orch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: http,
            oauthTokens: [.box: OAuthTokenBundle(accessToken: "box-tok")]
        )
        let adapter = RemoteProviderUploadAdapter(providerId: .box, orchestrator: orch, http: http)
        let env1 = UploadEnvelope(correlationId: "bx-1", vaultEntryId: "v-1", providerId: .box, fileName: "b.png", sha256: "s1", byteCount: 4)
        let out1 = try await adapter.upload(envelope: env1, data: Data([1, 2, 3, 4]))

        XCTAssertEqual(out1.remotePath, "/FerroCapture/b.png")
        XCTAssertEqual(out1.shareLink, "https://app.box.com/s/openlink99")
        XCTAssertEqual(http.requests.count, 4)

        let uploadBody = try XCTUnwrap(http.requests[2].httpBody.flatMap { String(data: $0, encoding: .isoLatin1) })
        XCTAssertTrue(uploadBody.contains(#""parent":{"id":"folder-42"}"#))
        let shareBody = try XCTUnwrap(http.requests[3].httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(shareBody.contains(#""shared_link":{"access":"open"}"#))

        // Second upload reuses cached folder ID (only upload + shared_link = +2 requests)
        let env2 = UploadEnvelope(correlationId: "bx-2", vaultEntryId: "v-2", providerId: .box, fileName: "b2.png", sha256: "s2", byteCount: 4)
        let out2 = try await adapter.upload(envelope: env2, data: Data([5, 6, 7, 8]))
        XCTAssertEqual(out2.remotePath, "/FerroCapture/b2.png")
        XCTAssertEqual(http.requests.count, 6)

        // Enterprise policy denial (403 on shared_link PUT) returns nil shareLink without throwing
        let deniedHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "GET" && url.path == "/2.0/folders/0/items" {
                return (Data(#"{"entries":[{"id":"folder-7","name":"FerroCapture","type":"folder"}]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.host == "upload.box.com" {
                return (Data(#"{"entries":[{"id":"file-77"}]}"#.utf8), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
            return (Data("policy denied".utf8), HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!)
        }
        let deniedOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: deniedHTTP,
            oauthTokens: [.box: OAuthTokenBundle(accessToken: "box-tok")]
        )
        let deniedOut = try await RemoteProviderUploadAdapter(providerId: .box, orchestrator: deniedOrch, http: deniedHTTP)
            .upload(envelope: env1, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(deniedOut.remotePath, "/FerroCapture/b.png")
        XCTAssertNil(deniedOut.shareLink)
    }

    func testGoogleDriveFolderLookupCreateCacheAndRootFallback() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-gd-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. Folder missing -> create -> multipart upload with parents -> cache reused on 2nd upload
        let createHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "GET" && url.path == "/drive/v3/files" {
                return (Data(#"{"files":[]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.path == "/drive/v3/files" {
                return (Data(#"{"id":"gd-folder-9"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.path == "/upload/drive/v3/files" {
                return (Data(#"{"id":"gd-file-1","webViewLink":"https://drive.google.com/file/d/gd-file-1/view"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let createOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: createHTTP,
            oauthTokens: [.googleDrive: OAuthTokenBundle(accessToken: "gd-tok")]
        )
        let adapter = RemoteProviderUploadAdapter(providerId: .googleDrive, orchestrator: createOrch, http: createHTTP)
        let env = UploadEnvelope(correlationId: "gd-1", vaultEntryId: "v-1", providerId: .googleDrive, fileName: "gd.png", sha256: "s1", byteCount: 4)
        let out = try await adapter.upload(envelope: env, data: Data([1, 2, 3, 4]))

        XCTAssertEqual(out.remotePath, "google-drive://gd-file-1")
        XCTAssertEqual(out.shareLink, "https://drive.google.com/file/d/gd-file-1/view")
        XCTAssertEqual(createHTTP.requests.count, 3)

        let query = createHTTP.requests[0].url!.query ?? ""
        XCTAssertTrue(query.contains("application%2Fvnd.google-apps.folder") || query.contains("application/vnd.google-apps.folder"))
        XCTAssertTrue(query.contains("trashed"))

        let multipartBody = try XCTUnwrap(createHTTP.requests[2].httpBody.flatMap { String(data: $0, encoding: .isoLatin1) })
        XCTAssertTrue(multipartBody.contains(#""parents":["gd-folder-9"]"#))

        // Second upload reuses cached folder ID (1 request only)
        _ = try await adapter.upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(createHTTP.requests.count, 4)

        // 2. Folder lookup fails (500) -> gracefully falls back to uploading to root (no parents key)
        let fallbackHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "GET" && url.path == "/drive/v3/files" {
                return (Data("err".utf8), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(#"{"id":"gd-root-file","webViewLink":"https://drive.google.com/file/d/gd-root-file/view"}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let fallbackOrch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: fallbackHTTP,
            oauthTokens: [.googleDrive: OAuthTokenBundle(accessToken: "gd-tok")]
        )
        let fallbackOut = try await RemoteProviderUploadAdapter(providerId: .googleDrive, orchestrator: fallbackOrch, http: fallbackHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(fallbackOut.remotePath, "google-drive://gd-root-file")
        let fallbackBody = try XCTUnwrap(fallbackHTTP.requests[1].httpBody.flatMap { String(data: $0, encoding: .isoLatin1) })
        XCTAssertFalse(fallbackBody.contains(#""parents""#))
    }

    func testNextcloudMkcol201And405PutAndOcsShareLink() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-nc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. MKCOL 201 + PUT 201 + OCS 200 returns OCS public link
        let ocsHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "MKCOL" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "PUT" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "POST" && url.path.contains("/ocs/v2.php/apps/files_sharing/api/v1/shares") {
                let json = #"{"ocs":{"data":{"url":"https://cloud.example.dev/s/PublicToken123"}}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let orch1 = try makeTestOrchestrator(stateDir: tmpDir, http: ocsHTTP)
        _ = try orch1.saveCustomCredentials(
            providerId: .nextcloud,
            endpointURL: "https://cloud.example.dev",
            destinationOrBucket: "/FerroCapture",
            identity: "ryan",
            secret: "app-password-secret"
        )
        let env = UploadEnvelope(correlationId: "nc-1", vaultEntryId: "v-1", providerId: .nextcloud, fileName: "nc.png", sha256: "s1", byteCount: 4)
        let out1 = try await RemoteProviderUploadAdapter(providerId: .nextcloud, orchestrator: orch1, http: ocsHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))

        XCTAssertEqual(out1.remotePath, "https://cloud.example.dev/remote.php/dav/files/ryan/FerroCapture/nc.png")
        XCTAssertEqual(out1.shareLink, "https://cloud.example.dev/s/PublicToken123")
        XCTAssertEqual(ocsHTTP.requests.count, 3)
        XCTAssertEqual(ocsHTTP.requests[0].httpMethod, "MKCOL")
        XCTAssertEqual(ocsHTTP.requests[0].url?.absoluteString, "https://cloud.example.dev/remote.php/dav/files/ryan/FerroCapture/")
        XCTAssertEqual(ocsHTTP.requests[1].httpMethod, "PUT")
        XCTAssertEqual(ocsHTTP.requests[2].value(forHTTPHeaderField: "OCS-APIRequest"), "true")
        XCTAssertEqual(ocsHTTP.requests[2].url?.query, "format=json")
        let ocsBody = try XCTUnwrap(ocsHTTP.requests[2].httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(ocsBody.contains("shareType=3"))
        XCTAssertTrue(ocsBody.contains("FerroCapture"))

        // 2. MKCOL 405 (folder already exists) + PUT 204 + OCS disabled (404) falls back to WebDAV URL
        let fallbackHTTP = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if req.httpMethod == "MKCOL" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 405, httpVersion: nil, headerFields: nil)!)
            }
            if req.httpMethod == "PUT" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!)
            }
            return (Data("disabled".utf8), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
        let orch2 = try makeTestOrchestrator(stateDir: tmpDir, http: fallbackHTTP)
        _ = try orch2.saveCustomCredentials(
            providerId: .nextcloud,
            endpointURL: "https://cloud.example.dev/",
            destinationOrBucket: "/FerroCapture",
            identity: "ryan",
            secret: "app-password-secret"
        )
        let out2 = try await RemoteProviderUploadAdapter(providerId: .nextcloud, orchestrator: orch2, http: fallbackHTTP)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(out2.remotePath, "https://cloud.example.dev/remote.php/dav/files/ryan/FerroCapture/nc.png")
        XCTAssertEqual(out2.shareLink, "https://cloud.example.dev/remote.php/dav/files/ryan/FerroCapture/nc.png")
    }

    func testGooglePhotosAlwaysReturnsNilShareLink() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-gp-nil-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let http = ScriptedHTTPTransport { req, _ in
            let url = req.url!
            if url.path.contains("/uploads") {
                return (Data("tok-raw-1".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            // Even if response included a productUrl, adapter must ALWAYS return shareLink == nil.
            let json = #"{"newMediaItemResults":[{"mediaItem":{"id":"m9","productUrl":"https://photos.google.com/should-not-leak"}}]}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let orch = try makeTestOrchestrator(
            stateDir: tmpDir,
            http: http,
            oauthTokens: [.googlePhotos: OAuthTokenBundle(accessToken: "gp-tok")]
        )
        let desc = try XCTUnwrap(StorageProviderCatalog.provider(for: .googlePhotos))
        XCTAssertFalse(desc.supportsShareLink)

        let env = UploadEnvelope(correlationId: "gp-1", vaultEntryId: "v-1", providerId: .googlePhotos, fileName: "gp.png", sha256: "s1", byteCount: 4)
        let out = try await RemoteProviderUploadAdapter(providerId: .googlePhotos, orchestrator: orch, http: http)
            .upload(envelope: env, data: Data([1, 2, 3, 4]))
        XCTAssertEqual(out.remotePath, "google-photos://FerroCapture/gp.png")
        XCTAssertNil(out.shareLink)
    }

    // MARK: - Slice 05: Capture Hub Live Actions & Countdown State

    func testCaptureModeHubRoutesDistinguishOcrRulerAndGif() {
        XCTAssertEqual(CaptureMode.region.hubRoute, .captureRegion)
        XCTAssertEqual(CaptureMode.window.hubRoute, .captureWindow)
        XCTAssertEqual(CaptureMode.display.hubRoute, .captureDisplay)
        XCTAssertEqual(CaptureMode.scroll2d.hubRoute, .scrollStitch)
        XCTAssertEqual(CaptureMode.video4k.hubRoute, .openVideoStudio)
        XCTAssertEqual(CaptureMode.gifWebp.hubRoute, .captureGif)
        XCTAssertEqual(CaptureMode.replaySave.hubRoute, .saveReplay)
        XCTAssertEqual(CaptureMode.ocrDirect.hubRoute, .directOcrQr)
        XCTAssertEqual(CaptureMode.rulerEyedropper.hubRoute, .pixelRuler)
    }

    func testCountdownStateTicksCompletesAndCancels() {
        var state = CountdownState(seconds: 3)
        XCTAssertEqual(state.totalSeconds, 3)
        XCTAssertEqual(state.remainingSeconds, 3)
        XCTAssertEqual(state.displayLabel, "3")
        XCTAssertTrue(state.shouldShowOverlay)
        XCTAssertEqual(state.progress, 1.0, accuracy: 0.0001)

        XCTAssertEqual(state.tick(), .remaining(2))
        XCTAssertEqual(state.displayLabel, "2")
        XCTAssertEqual(state.progress, 2.0 / 3.0, accuracy: 0.0001)

        XCTAssertEqual(state.tick(), .remaining(1))
        XCTAssertEqual(state.displayLabel, "1")
        XCTAssertEqual(state.tick(), .complete)
        XCTAssertTrue(state.isFinished)
        XCTAssertFalse(state.shouldShowOverlay)
        XCTAssertEqual(state.progress, 0.0, accuracy: 0.0001)

        // Further ticks remain complete
        XCTAssertEqual(state.tick(), .complete)

        // Cancellation prevents completion
        var cancelled = CountdownState(seconds: 5)
        XCTAssertEqual(cancelled.tick(), .remaining(4))
        cancelled.cancel()
        XCTAssertTrue(cancelled.isCancelled)
        XCTAssertFalse(cancelled.isFinished)
        XCTAssertFalse(cancelled.shouldShowOverlay)
        XCTAssertEqual(cancelled.tick(), .cancelled)

        // Non-positive countdown skips overlay immediately
        let zero = CountdownState(seconds: 0)
        XCTAssertFalse(zero.shouldShowOverlay)
        XCTAssertTrue(zero.isFinished)
        XCTAssertEqual(zero.progress, 0.0, accuracy: 0.0001)
    }

    func testCountdownDelayPolicySkipsInteractiveRegionOverlay() {
        XCTAssertFalse(CountdownState.shouldDelayCapture(mode: "region", countdownSeconds: 3))
        XCTAssertTrue(CountdownState.shouldDelayCapture(mode: "window", countdownSeconds: 3))
        XCTAssertTrue(CountdownState.shouldDelayCapture(mode: "display", countdownSeconds: 3))
        XCTAssertTrue(CountdownState.shouldDelayCapture(mode: "recording", countdownSeconds: 3))
        XCTAssertFalse(CountdownState.shouldDelayCapture(mode: "display", countdownSeconds: 0))
    }

    // MARK: - Slice 06: Image Studio Complete (Drop Shadow, Aspect Ratio, Crop, Text)

    private func rgbaBytes(of image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    func testImageStudioRendererAppliesDropShadowAndLegacyDecode() throws {
        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 240, height: 160, hex: "#1e293b"))
        let noShadowCfg = BeautifierConfig(
            backdrop: .frostSilver,
            padding: 48,
            cornerRadius: 12,
            windowChrome: false,
            dropShadow: 0.0
        )
        let shadowCfg = BeautifierConfig(
            backdrop: .frostSilver,
            padding: 48,
            cornerRadius: 12,
            windowChrome: false,
            dropShadow: 0.9
        )
        let imgNoShadow = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [], config: noShadowCfg))
        let imgWithShadow = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [], config: shadowCfg))
        XCTAssertEqual(imgNoShadow.width, imgWithShadow.width)
        XCTAssertEqual(imgNoShadow.height, imgWithShadow.height)

        let bytesNone = try rgbaBytes(of: imgNoShadow)
        let bytesShadow = try rgbaBytes(of: imgWithShadow)
        // Sample a pixel in the bottom padding directly beneath the centered card where shadow falls.
        let sampleX = imgNoShadow.width / 2
        let sampleY = imgNoShadow.height - 34
        let offset = (sampleY * imgNoShadow.width + sampleX) * 4
        let lumNone = Int(bytesNone[offset]) + Int(bytesNone[offset + 1]) + Int(bytesNone[offset + 2])
        let lumShadow = Int(bytesShadow[offset]) + Int(bytesShadow[offset + 1]) + Int(bytesShadow[offset + 2])
        XCTAssertLessThan(lumShadow, lumNone, "Drop shadow must darken backdrop beneath the rounded card")

        // Verify backward-compatible JSON decode without dropShadow / aspectRatio fields.
        let legacyJSON = #"{"backdrop":"midnight_blue","padding":24,"cornerRadius":8,"shadowOpacity":0.42,"windowChrome":false}"#
        let decoded = try JSONDecoder().decode(BeautifierConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.backdrop, .midnightBlue)
        XCTAssertEqual(decoded.dropShadow, 0.42, accuracy: 0.0001)
        XCTAssertNil(decoded.aspectRatio)
    }

    func testImageStudioRendererHonorsAspectRatios() throws {
        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 320, height: 200, hex: "#141923"))
        let autoCfg = BeautifierConfig(padding: 20, cornerRadius: 8, windowChrome: false, dropShadow: 0, aspectRatio: .auto)
        let autoImg = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [], config: autoCfg))
        XCTAssertEqual(autoImg.width, 360)
        XCTAssertEqual(autoImg.height, 240)

        let cases: [(StudioAspectRatio, Double, String)] = [
            (.r16x9, 16.0 / 9.0, "16 : 9 · Landscape"),
            (.r4x3, 4.0 / 3.0, "4 : 3 · Docs"),
            (.r1x1, 1.0, "1 : 1 · Square"),
            (.r9x16, 9.0 / 16.0, "9 : 16 · Social"),
        ]
        for (ratio, expected, label) in cases {
            XCTAssertEqual(StudioAspectRatio.from(displayLabel: label), ratio)
            let cfg = BeautifierConfig(padding: 20, cornerRadius: 8, windowChrome: false, dropShadow: 0, aspectRatio: ratio)
            let out = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [], config: cfg))
            XCTAssertGreaterThanOrEqual(out.width, 360)
            XCTAssertGreaterThanOrEqual(out.height, 240)
            let actual = Double(out.width) / Double(out.height)
            XCTAssertEqual(actual, expected, accuracy: 0.02, "Unexpected ratio for \(ratio.rawValue): \(out.width)x\(out.height)")
        }
        XCTAssertEqual(StudioAspectRatio.from(displayLabel: "Auto · Source"), .auto)
    }

    func testImageStudioRendererCropsNormalizedRect() throws {
        let width = 200
        let height = 100
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.86, 0.15, 0.15, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.15, 0.39, 0.92, 1.0])!)
        ctx.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let splitImg = try XCTUnwrap(ctx.makeImage())

        let cfg = BeautifierConfig(padding: 0, cornerRadius: 0, windowChrome: false, dropShadow: 0, aspectRatio: nil)
        let cropped = try XCTUnwrap(ImageStudioRenderer.render(
            source: splitImg,
            annotations: [],
            config: cfg,
            cropNormalized: CGRect(x: 0.5, y: 0.0, width: 0.5, height: 1.0),
            scale: 1.0
        ))
        XCTAssertEqual(cropped.width, 100)
        XCTAssertEqual(cropped.height, 100)
        let bytes = try rgbaBytes(of: cropped)
        let centerOffset = ((cropped.height / 2) * cropped.width + (cropped.width / 2)) * 4
        let r = bytes[centerOffset]
        let b = bytes[centerOffset + 2]
        XCTAssertGreaterThan(b, r, "Cropped right half must contain blue pixels, not red")
    }

    func testImageStudioRendererDrawsVisibleTextAnnotationPixels() throws {
        let src = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 400, height: 200, hex: "#0f172a"))
        let cfg = BeautifierConfig(padding: 0, cornerRadius: 0, windowChrome: false, dropShadow: 0, aspectRatio: nil)
        let textAnn = VectorAnnotation(
            kind: .text,
            x: 0.2,
            y: 0.3,
            width: 0.4,
            height: 0.16,
            text: "Hello Studio",
            hexColor: "#dc2626"
        )
        let baseline = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [], config: cfg))
        let annotated = try XCTUnwrap(ImageStudioRenderer.render(source: src, annotations: [textAnn], config: cfg))

        let baseBytes = try rgbaBytes(of: baseline)
        let annBytes = try rgbaBytes(of: annotated)
        var changedPixels = 0
        var brightTextPixels = 0
        let pixelCount = annotated.width * annotated.height
        for i in 0..<pixelCount {
            let o = i * 4
            if baseBytes[o] != annBytes[o] || baseBytes[o + 1] != annBytes[o + 1] || baseBytes[o + 2] != annBytes[o + 2] {
                changedPixels += 1
            }
            if annBytes[o] > 210 && annBytes[o + 1] > 210 && annBytes[o + 2] > 210 {
                brightTextPixels += 1
            }
        }
        XCTAssertGreaterThan(changedPixels, 500, "Text annotation pill must render visible pixels")
        XCTAssertGreaterThan(brightTextPixels, 20, "Text annotation must render legible white glyph pixels")
    }

    // MARK: - Slice 09: Vault Delete, Pipeline Builder CRUD & Empty Audit Log

    func testLocalVaultStoreRemoveEntryDbOnlyAndDeleteFile() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-vault-delete-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let vault = try LocalVaultStore(rootDirectory: tmpDir)
        let fileA = tmpDir.appendingPathComponent("keep-on-disk.png")
        let fileB = tmpDir.appendingPathComponent("delete-from-disk.png")
        try Data("png-a".utf8).write(to: fileA)
        try Data("png-b".utf8).write(to: fileB)

        let entryA = try vault.recordEntry(
            fileName: fileA.lastPathComponent,
            filePath: fileA.path,
            mediaType: .image,
            width: 100,
            height: 80,
            byteCount: 5,
            appName: "Finder",
            ocrText: "keep"
        )
        let entryB = try vault.recordEntry(
            fileName: fileB.lastPathComponent,
            filePath: fileB.path,
            mediaType: .image,
            width: 120,
            height: 90,
            byteCount: 5,
            appName: "Safari",
            ocrText: "remove"
        )

        // Removing an unknown id returns false
        XCTAssertFalse(try vault.removeEntry(withId: "does-not-exist", deleteFile: false))

        // DB-only removal keeps fileA on disk
        XCTAssertTrue(try vault.removeEntry(withId: entryA.id, deleteFile: false))
        XCTAssertNil(vault.entry(withId: entryA.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileA.path), "DB-only removal must leave file on disk")

        // Full removal deletes fileB from disk
        XCTAssertTrue(try vault.removeEntry(withId: entryB.id, deleteFile: true, permanent: true))
        XCTAssertNil(vault.entry(withId: entryB.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileB.path), "Delete with deleteFile=true must remove file")

        // Reloading from disk reflects empty index
        let reloaded = try LocalVaultStore(rootDirectory: tmpDir)
        XCTAssertTrue(reloaded.allEntries().isEmpty)
    }

    func testPipelineBuilderCrudAndPersistenceRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-pipeline-builder-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Missing file falls back to defaults
        XCTAssertEqual(PipelineStore.load(from: tmpDir), PipelineDefinition.defaultPipelines)

        var list = PipelineDefinition.defaultPipelines
        let firstId = list[0].id
        let secondId = list[1].id

        // Rename (ignores blank)
        list = PipelineStore.rename(list, id: firstId, name: "   ")
        XCTAssertEqual(list[0].name, "Share Safe Capture")
        list = PipelineStore.rename(list, id: firstId, name: "  PR Safe Screenshot  ")
        XCTAssertEqual(list[0].name, "PR Safe Screenshot")

        // Toggle enabled
        list = PipelineStore.toggleEnabled(list, id: firstId)
        XCTAssertFalse(list[0].enabled)

        // Set destination provider
        list = PipelineStore.setDestination(
            list,
            id: firstId,
            providerId: .googleDrive,
            providerDisplayName: "Google Drive"
        )
        XCTAssertEqual(list[0].destinationProviderId, StorageProviderId.googleDrive.rawValue)
        XCTAssertEqual(
            PipelineStepCatalog.resolveDestinationProvider(for: list[0], defaultProvider: .local),
            .googleDrive
        )
        XCTAssertTrue(list[0].steps.contains("Upload to Google Drive"))

        // Add / Move / Remove steps
        let beforeCount = list[0].steps.count
        list = PipelineStore.addStep(list, pipelineId: firstId, step: "   ")
        XCTAssertEqual(list[0].steps.count, beforeCount)
        list = PipelineStore.addStep(list, pipelineId: firstId, step: "Dark Frame 40px")
        XCTAssertEqual(list[0].steps.count, beforeCount + 1)
        XCTAssertEqual(list[0].steps.last, "Dark Frame 40px")

        let lastIndex = list[0].steps.count - 1
        list = PipelineStore.moveStep(list, pipelineId: firstId, from: lastIndex, to: 1)
        XCTAssertEqual(list[0].steps[1], "Dark Frame 40px")

        list = PipelineStore.moveStep(list, pipelineId: firstId, from: -1, to: 0)
        list = PipelineStore.moveStep(list, pipelineId: firstId, from: 0, to: 99)
        XCTAssertEqual(list[0].steps.count, beforeCount + 1)

        list = PipelineStore.removeStep(list, pipelineId: firstId, index: 99)
        XCTAssertEqual(list[0].steps.count, beforeCount + 1)
        list = PipelineStore.removeStep(list, pipelineId: firstId, index: 1)
        XCTAssertEqual(list[0].steps.count, beforeCount)
        XCTAssertFalse(list[0].steps.contains("Dark Frame 40px"))

        // Delete second pipeline
        list = PipelineStore.delete(list, id: secondId)
        XCTAssertEqual(list.count, 1)
        XCTAssertFalse(list.contains { $0.id == secondId })

        // Atomic JSON round-trip
        try PipelineStore.save(list, to: tmpDir)
        let loaded = PipelineStore.load(from: tmpDir)
        XCTAssertEqual(loaded, list)
    }

    func testAuditLogReaderReturnsEmptyArrayWhenMissingOrEmpty() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-audit-empty-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Missing file -> []
        XCTAssertTrue(AuditLogReader.load(from: tmpDir).isEmpty)

        // Empty file -> []
        let auditURL = tmpDir.appendingPathComponent("audit.jsonl")
        try Data().write(to: auditURL)
        XCTAssertTrue(AuditLogReader.load(from: tmpDir).isEmpty)

        // Corrupt / whitespace only -> []
        try Data("   \nnot-json\n".utf8).write(to: auditURL)
        XCTAssertTrue(AuditLogReader.load(from: tmpDir).isEmpty)

        // Valid JSONL rows return newest-first up to limit
        let e1 = AuditLogEntry(id: "1", timeLabel: "10:00:01", harness: "CLI", tool: "capture_region", target: "a.png", status: "OK")
        let e2 = AuditLogEntry(id: "2", timeLabel: "10:00:02", harness: "MCP", tool: "ocr_extract", target: "b.png", status: "Allowed")
        let enc = JSONEncoder()
        let line1 = try String(decoding: enc.encode(e1), as: UTF8.self)
        let line2 = try String(decoding: enc.encode(e2), as: UTF8.self)
        try Data((line1 + "\n" + line2 + "\n").utf8).write(to: auditURL)

        let rows = AuditLogReader.load(from: tmpDir, limit: 10)
        XCTAssertEqual(rows.map(\.id), ["2", "1"])

        let limited = AuditLogReader.load(from: tmpDir, limit: 1)
        XCTAssertEqual(limited.map(\.id), ["2"])
    }

    func testStorageProviderAvailabilityGoogleReadyAndOthersComingSoonUntilConfigured() throws {
        // Local, Apple iCloud, Nextcloud, S3, and both Google providers are always available
        for id: StorageProviderId in [.local, .icloud, .nextcloud, .s3, .googleDrive, .googlePhotos] {
            XCTAssertEqual(
                OAuthAppConfig.availability(for: id, plistApps: [:], environment: [:]),
                .available,
                "\(id.rawValue) should be available without pre-configured OAuth"
            )
        }

        // OneDrive, Dropbox, and Box show Coming Soon when unconfigured
        for id: StorageProviderId in [.oneDrive, .dropbox, .box] {
            XCTAssertEqual(
                OAuthAppConfig.availability(for: id, plistApps: [:], environment: [:]),
                .comingSoon,
                "\(id.rawValue) should be comingSoon when unconfigured"
            )
        }

        // Configuring via customClientId, plistApps, or environment unlocks them immediately
        XCTAssertEqual(
            OAuthAppConfig.availability(for: .oneDrive, customClientId: "od-123", plistApps: [:], environment: [:]),
            .available
        )
        XCTAssertEqual(
            OAuthAppConfig.availability(
                for: .dropbox,
                plistApps: ["dropbox": OAuthAppEntry(clientId: "db-123")],
                environment: [:]
            ),
            .available
        )
        XCTAssertEqual(
            OAuthAppConfig.availability(
                for: .box,
                plistApps: [:],
                environment: ["FERRO_OAUTH_BOX_CLIENT_ID": "box-123"]
            ),
            .available
        )

        // Orchestrator respects BYO Keychain override and flips availability immediately
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-avail-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let orch = OAuthPkceOrchestrator(
            secretStore: InMemorySecretStore(),
            connectionStore: ProviderConnectionStore(stateDirectory: tmpDir),
            plistApps: [:],
            environment: [:]
        )
        XCTAssertEqual(orch.availability(for: .googleDrive), .available)
        XCTAssertEqual(orch.availability(for: .googlePhotos), .available)
        XCTAssertEqual(orch.availability(for: .oneDrive), .comingSoon)
        XCTAssertEqual(orch.availability(for: .dropbox), .comingSoon)
        XCTAssertEqual(orch.availability(for: .box), .comingSoon)

        try orch.saveCustomOAuthOverride(for: .oneDrive, clientId: "od-byo-id", clientSecret: nil)
        XCTAssertEqual(orch.availability(for: .oneDrive), .available)

        orch.clearCustomOAuthOverride(for: .oneDrive)
        XCTAssertEqual(orch.availability(for: .oneDrive), .comingSoon)

        // Default storage provider is Local Folder rather than OneDrive
        XCTAssertEqual(AppSettings.default.defaultProviderId, StorageProviderId.local.rawValue)
    }

    // MARK: - Stage 1A: Default Image Editor, Auto-Open & Dual Clipboard

    func testAppSettingsPostCaptureOpenAndAutoCopyVideoDefaultsAndRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-stage1a-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = AppSettingsStore(stateDirectory: tmpDir)
        let defaults = store.load()
        XCTAssertTrue(defaults.openInEditorAfterCapture)
        XCTAssertTrue(defaults.autoCopyToClipboard)
        XCTAssertTrue(defaults.autoCopyVideoToClipboard)

        var custom = AppSettings.default
        custom.openInEditorAfterCapture = false
        custom.autoCopyToClipboard = false
        custom.autoCopyVideoToClipboard = false
        try store.save(custom)

        let reloaded = store.load()
        XCTAssertFalse(reloaded.openInEditorAfterCapture)
        XCTAssertFalse(reloaded.autoCopyToClipboard)
        XCTAssertFalse(reloaded.autoCopyVideoToClipboard)

        // Legacy partial JSON without Stage 1A keys falls back to true
        try Data(#"{"defaultImageFormat":"PNG"}"#.utf8).write(to: store.fileURL, options: .atomic)
        let legacy = store.load()
        XCTAssertTrue(legacy.openInEditorAfterCapture)
        XCTAssertTrue(legacy.autoCopyToClipboard)
        XCTAssertTrue(legacy.autoCopyVideoToClipboard)
    }

    func testAppSettingsIndependentEditorAndNewCaptureOptionsRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-capture-opts-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = AppSettingsStore(stateDirectory: tmpDir)
        let defaults = store.load()
        XCTAssertTrue(defaults.openInEditorAfterCapture)
        XCTAssertTrue(defaults.openVideoInEditorAfterRecording)
        XCTAssertTrue(defaults.showQuickShelfAfterCapture)
        XCTAssertEqual(defaults.quickShelfAutoDismissSeconds, 6)
        XCTAssertFalse(defaults.autoUploadAfterCapture)
        XCTAssertFalse(defaults.includeCursorInStillCapture)
        XCTAssertFalse(defaults.playCaptureSound)
        XCTAssertTrue(defaults.showCursorInVideo)

        var custom = AppSettings.default
        custom.openInEditorAfterCapture = true
        custom.openVideoInEditorAfterRecording = false
        custom.showQuickShelfAfterCapture = false
        custom.quickShelfAutoDismissSeconds = 10
        custom.autoUploadAfterCapture = true
        custom.includeCursorInStillCapture = true
        custom.playCaptureSound = true
        custom.showCursorInVideo = false
        try store.save(custom)

        let reloaded = store.load()
        XCTAssertTrue(reloaded.openInEditorAfterCapture)
        XCTAssertFalse(reloaded.openVideoInEditorAfterRecording)
        XCTAssertFalse(reloaded.showQuickShelfAfterCapture)
        XCTAssertEqual(reloaded.quickShelfAutoDismissSeconds, 10)
        XCTAssertTrue(reloaded.autoUploadAfterCapture)
        XCTAssertTrue(reloaded.includeCursorInStillCapture)
        XCTAssertTrue(reloaded.playCaptureSound)
        XCTAssertFalse(reloaded.showCursorInVideo)

        custom.quickShelfAutoDismissSeconds = 0
        try store.save(custom)
        XCTAssertEqual(store.load().quickShelfAutoDismissSeconds, 0)

        // Legacy JSON missing openVideoInEditorAfterRecording inherits openInEditorAfterCapture
        try Data(#"{"openInEditorAfterCapture":false}"#.utf8).write(to: store.fileURL, options: .atomic)
        let legacyInheritedFalse = store.load()
        XCTAssertFalse(legacyInheritedFalse.openInEditorAfterCapture)
        XCTAssertFalse(legacyInheritedFalse.openVideoInEditorAfterRecording)
        XCTAssertTrue(legacyInheritedFalse.showQuickShelfAfterCapture)
        XCTAssertEqual(legacyInheritedFalse.quickShelfAutoDismissSeconds, 6)
        XCTAssertFalse(legacyInheritedFalse.autoUploadAfterCapture)
        XCTAssertFalse(legacyInheritedFalse.includeCursorInStillCapture)
        XCTAssertFalse(legacyInheritedFalse.playCaptureSound)
        XCTAssertTrue(legacyInheritedFalse.showCursorInVideo)
    }

    func testDefaultImageEditorServiceTypesRoutingAndStatus() {
        let expected: [UTType] = [.png, .jpeg, .webP, .gif, .tiff, .heic]
        XCTAssertEqual(DefaultImageEditorService.supportedImageTypes, expected)

        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/shot.png")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/photo.HEIC")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/anim.webp")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/anim.gif")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/scan.tiff")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/img.jpeg")))
        XCTAssertTrue(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/old.bmp")))
        XCTAssertFalse(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/clip.mp4")))
        XCTAssertFalse(DefaultImageEditorService.isImageURL(URL(fileURLWithPath: "/tmp/readme.md")))

        XCTAssertTrue(DefaultImageEditorService.isVideoURL(URL(fileURLWithPath: "/tmp/clip.mp4")))
        XCTAssertTrue(DefaultImageEditorService.isVideoURL(URL(fileURLWithPath: "/tmp/clip.MOV")))
        XCTAssertTrue(DefaultImageEditorService.isVideoURL(URL(fileURLWithPath: "/tmp/clip.m4v")))
        XCTAssertFalse(DefaultImageEditorService.isVideoURL(URL(fileURLWithPath: "/tmp/shot.png")))
        XCTAssertFalse(DefaultImageEditorService.isVideoURL(URL(fileURLWithPath: "/tmp/notes.txt")))

        let status = DefaultImageEditorService.currentStatus(appBundleURL: URL(fileURLWithPath: "/Applications/NonExistentFerroCapture.app"))
        XCTAssertEqual(status.totalTypes, expected.count)
        XCTAssertFalse(status.isDefaultForAll)
        XCTAssertTrue(status.defaultedTypes.isEmpty)
        XCTAssertFalse(status.statusSummary.isEmpty)
    }

    func testCaptureClipboardWritesImageDataAndFileURLForStillsAndFileURLForVideos() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-stage1a-pb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let img = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 48, height: 32, hex: "#dc2626"))
        let png = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(img, format: .png))
        let imgURL = tmpDir.appendingPathComponent("capture.png")
        try png.data.write(to: imgURL, options: .atomic)

        let pbName = NSPasteboard.Name("ai.helms.ferrocapture.test.\(UUID().uuidString)")
        let pb = NSPasteboard(name: pbName)
        defer { pb.releaseGlobally() }

        CaptureClipboard.writeImageCapture(url: imgURL, data: png.data, fileExtension: "png", to: pb)
        let readPng = pb.data(forType: .png)
        XCTAssertEqual(readPng, png.data)
        let readURLs = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        XCTAssertEqual(readURLs?.first?.standardizedFileURL, imgURL.standardizedFileURL)

        let jpg = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(img, format: .jpeg))
        let jpgURL = tmpDir.appendingPathComponent("capture.jpg")
        try jpg.data.write(to: jpgURL, options: .atomic)
        CaptureClipboard.writeImageCapture(url: jpgURL, data: jpg.data, fileExtension: "jpg", to: pb)
        XCTAssertNotNil(pb.data(forType: .tiff))
        let readJpgURLs = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        XCTAssertEqual(readJpgURLs?.first?.standardizedFileURL, jpgURL.standardizedFileURL)

        let vidURL = tmpDir.appendingPathComponent("recording.mp4")
        try Data([0x00, 0x00, 0x00, 0x18]).write(to: vidURL, options: .atomic)
        CaptureClipboard.writeVideoFile(url: vidURL, to: pb)
        let readVidURLs = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        XCTAssertEqual(readVidURLs?.first?.standardizedFileURL, vidURL.standardizedFileURL)
    }

    func testClipTimelineEmptyInitHasZeroDurationAndNoSegments() {
        let empty = ClipTimeline(sourceDurationSec: 0, segments: [])
        XCTAssertEqual(empty.sourceDurationSec, 0)
        XCTAssertEqual(empty.totalEffectiveDurationSec, 0)
        XCTAssertTrue(empty.segments.isEmpty)
    }
}
