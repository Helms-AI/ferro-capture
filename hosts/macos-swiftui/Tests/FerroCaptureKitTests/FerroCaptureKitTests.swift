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

    // MARK: - Expanded Live-Flow Coverage

    func testHotkeyRebindConflictsAndShortcutRoundTrip() throws {
        var registry = HotkeyRegistry()
        XCTAssertEqual(registry.bindings.count, 23)

        let parsed = try XCTUnwrap(HotkeyRegistry.parseShortcut("⇧⌘4"))
        let formatted = HotkeyRegistry.formatShortcut(modifiers: parsed.modifiers, keyToken: parsed.keyToken)
        XCTAssertEqual(formatted, "⇧⌘4")

        let prospectiveConflicts = registry.conflicts(ifSetting: .captureWindow, to: "⇧⌘4")
        XCTAssertTrue(prospectiveConflicts.contains(.captureRegion))

        registry.updateBinding(action: .captureWindow, shortcut: "⌃⌥W")
        XCTAssertEqual(registry.bindings.count, 23)
        XCTAssertEqual(registry.binding(for: .captureWindow)?.displayString, "⌃⌥W")
        XCTAssertTrue(registry.detectConflicts().isEmpty)

        // Reset back to default preset cleanly
        registry.applyPreset(.ferro)
        XCTAssertEqual(registry.bindings.count, 23)
        XCTAssertTrue(registry.detectConflicts().isEmpty)
    }

    func testImageStudioRenderAllAnnotationsCropScaleAndFormats() throws {
        let preview = try XCTUnwrap(ImageStudioRenderer.makePreviewCardImage(width: 640, height: 360))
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
            source: preview,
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
        XCTAssertTrue(["webp", "heic", "jpg"].contains(webpOut.fileExtension))
        XCTAssertTrue(webpOut.finalURL.lastPathComponent.hasSuffix(".\(webpOut.fileExtension)"))
        XCTAssertGreaterThan(webpOut.data.count, 100)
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
}
