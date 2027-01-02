import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class VaultPerfAutomationTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FerroCaptureV04Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
    }

    // MARK: - Helpers

    private func makeSolidImage(
        width: Int,
        height: Int,
        red: UInt8 = 220,
        green: UInt8 = 64,
        blue: UInt8 = 48
    ) -> CGImage {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = red
            pixels[i + 1] = green
            pixels[i + 2] = blue
            pixels[i + 3] = 255
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let data = Data(pixels)
        let provider = CGDataProvider(data: data as CFData)!
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    private func makeSplitPatternImage(width: Int = 64, height: Int = 64, invert: Bool = false) -> CGImage {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
        for y in 0..<height {
            let ny = Double(y) / Double(max(1, height - 1))
            for x in 0..<width {
                let nx = Double(x) / Double(max(1, width - 1))
                let raw = nx * 180.0 + ny * 60.0
                let v = UInt8(max(0, min(255, invert ? (255.0 - raw) : raw)))
                let idx = y * bytesPerRow + x * 4
                pixels[idx] = v
                pixels[idx + 1] = v
                pixels[idx + 2] = v
                pixels[idx + 3] = 255
            }
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    // MARK: - #6 TrayMemoryPurger & Resident Footprint

    func testTrayMemoryPurgerEvictsBuffersClearsDirectCacheAndReportsFootprint() {
        let resident = TrayMemoryPurger.currentResidentBytes()
        XCTAssertGreaterThan(resident, 0)

        let pool = CaptureMemoryPool(baseDirectory: tempDir.appendingPathComponent("pool"))
        defer { pool.cleanupCurrentSession() }

        let img = makeSolidImage(width: 256, height: 256)
        let buf = pool.store(img)
        pool.storeDirectImage(img, key: "latest")
        XCTAssertFalse(buf.isSpilled)
        XCTAssertEqual(pool.directImageCount, 1)
        XCTAssertGreaterThan(pool.usedMemoryBytes, 0)

        let report = pool.purgeForTrayIdle()
        XCTAssertEqual(report.evictedBufferCount, 1)
        XCTAssertEqual(report.clearedDirectImageCount, 1)
        XCTAssertGreaterThan(report.releasedTrackedBytes, 0)
        XCTAssertGreaterThan(report.residentBytesBefore, 0)
        XCTAssertGreaterThan(report.residentBytesAfter, 0)
        XCTAssertFalse(report.timestampISO.isEmpty)
        XCTAssertTrue(buf.isSpilled)
        XCTAssertEqual(pool.usedMemoryBytes, 0)
        XCTAssertNil(pool.fetchDirectImage(key: "latest"))
    }

    // MARK: - #7 Zero-Copy CGImage Pipeline (< 30 ms for 1080p)

    func testZeroCopyDirectImageHandoffAndClipboardUnder30ms() {
        let pool = CaptureMemoryPool(baseDirectory: tempDir.appendingPathComponent("zc"))
        defer { pool.cleanupCurrentSession() }

        let img1080p = makeSolidImage(width: 1920, height: 1080, red: 30, green: 144, blue: 255)
        let pbName = NSPasteboard.Name("ai.helms.ferrocapture.test.\(UUID().uuidString)")
        let pb = NSPasteboard(name: pbName)
        defer { pb.releaseGlobally() }

        let start = ContinuousClock.now
        pool.storeDirectImage(img1080p, key: "capture-1080p")
        let fetched = pool.fetchDirectImage(key: "capture-1080p")
        XCTAssertNotNil(fetched)
        CaptureClipboard.copyDirectImage(fetched!, to: pb)
        let elapsed = ContinuousClock.now - start

        XCTAssertEqual(fetched?.width, 1920)
        XCTAssertEqual(fetched?.height, 1080)
        XCTAssertLessThan(elapsed, .milliseconds(30), "1080p direct handoff + clipboard copy took \(elapsed)")
        XCTAssertTrue(pb.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.png.rawValue]))
        XCTAssertNotNil(pb.data(forType: .png))
    }

    // MARK: - #9 SQLite FTS5 + 64-bit dHash

    func testPerceptualHashAndNearDuplicateClustering() throws {
        let imgA = makeSplitPatternImage(width: 64, height: 64, invert: false)
        let imgB = makeSplitPatternImage(width: 96, height: 96, invert: false)
        let imgC = makeSplitPatternImage(width: 64, height: 64, invert: true)

        let hashA = PerceptualHash.dHash(of: imgA)
        let hashB = PerceptualHash.dHash(of: imgB)
        let hashC = PerceptualHash.dHash(of: imgC)

        XCTAssertLessThanOrEqual(PerceptualHash.hammingDistance(hashA, hashB), 6)
        XCTAssertGreaterThan(PerceptualHash.hammingDistance(hashA, hashC), 6)

        let dbURL = tempDir.appendingPathComponent("vault-index.sqlite")
        let index = try VaultIndexFts5(databaseURL: dbURL)
        try index.upsertDocument(
            id: "a",
            fileName: "login-modal.png",
            appName: "Safari",
            ocrText: "Sign in with passkey enterprise SSO",
            tags: ["ui", "auth"],
            windowTitle: "Workshop Login"
        )
        try index.upsertDocument(
            id: "b",
            fileName: "login-modal-copy.png",
            appName: "Chrome",
            ocrText: "Dashboard metrics overview latency",
            tags: ["perf"],
            windowTitle: "Grafana Latency"
        )
        try index.upsertDocument(
            id: "c",
            fileName: "inverted.png",
            appName: "Terminal",
            ocrText: "git status clean working tree",
            tags: ["cli"],
            windowTitle: "zsh"
        )

        try index.upsertHash(id: "a", dhash: hashA, width: 64, height: 64)
        try index.upsertHash(id: "b", dhash: hashB, width: 96, height: 96)
        try index.upsertHash(id: "c", dhash: hashC, width: 64, height: 64)

        XCTAssertEqual(index.searchIds(query: "passkey"), ["a"])
        XCTAssertEqual(index.searchIds(query: "Workshop"), ["a"])
        XCTAssertEqual(index.searchIds(query: "Grafana"), ["b"])
        XCTAssertEqual(index.searchIds(query: "bad:query-(syntax)\""), [])

        let clusters = index.findNearDuplicates(maxDistance: 6)
        XCTAssertEqual(clusters.count, 1)
        if let first = clusters.first {
            XCTAssertEqual(Set(first.memberIds), Set(["a", "b"]))
        }
    }

    func testLocalVaultStoreIndexesFts5AndDHashAndSupportsFallbackSearch() throws {
        let vaultDir = tempDir.appendingPathComponent("vault")
        let vault = try LocalVaultStore(rootDirectory: vaultDir)

        let imgA = makeSplitPatternImage(width: 64, height: 64, invert: false)
        let imgB = makeSplitPatternImage(width: 80, height: 80, invert: false)

        let entryA = try vault.recordEntry(
            fileName: "sso-screen.png",
            mediaType: .image,
            width: 64,
            height: 64,
            byteCount: 1024,
            appName: "Safari",
            ocrText: "Single Sign-On configuration token",
            providerId: .oneDrive,
            tags: ["security"],
            windowTitle: "Auth Console",
            imageForHash: imgA
        )
        let entryB = try vault.recordEntry(
            fileName: "sso-duplicate.png",
            mediaType: .image,
            width: 80,
            height: 80,
            byteCount: 1100,
            appName: "Safari",
            ocrText: "Duplicate frame",
            providerId: .local,
            windowTitle: "Auth Console",
            imageForHash: imgB
        )

        XCTAssertEqual(vault.search(query: "configuration", mediaType: nil, providerId: nil).first?.id, entryA.id)
        XCTAssertEqual(vault.search(query: "Auth Console", mediaType: nil, providerId: nil).count, 2)
        // Substring fallback check
        XCTAssertEqual(vault.search(query: "nfig", mediaType: nil, providerId: nil).first?.id, entryA.id)

        let clusters = vault.findNearDuplicates(maxDistance: 6)
        XCTAssertEqual(clusters.count, 1)
        if let first = clusters.first {
            XCTAssertEqual(Set(first.memberIds), Set([entryA.id, entryB.id]))
        }

        XCTAssertTrue(try vault.removeEntry(withId: entryB.id, deleteFile: false))
        XCTAssertTrue(vault.findNearDuplicates(maxDistance: 6).isEmpty)
    }

    // MARK: - #11 Context-Aware Auto-Pipelines

    func testAutoPipelineRouterMatchesByPriorityAndPersistsAtomically() throws {
        let rules = [
            PipelineTriggerRule(
                id: "pii-guard",
                name: "Auto Redact PII",
                enabled: true,
                priority: 100,
                requirePiiDetected: true,
                pipelineId: "share-safe-capture"
            ),
            PipelineTriggerRule(
                id: "xcode-logs",
                name: "Xcode OCR",
                enabled: true,
                priority: 50,
                appBundleIds: ["com.apple.dt.Xcode"],
                windowTitlePattern: "Build|Console",
                pipelineId: "quick-ocr-clipboard"
            ),
            PipelineTriggerRule(
                id: "disabled-rule",
                name: "Disabled",
                enabled: false,
                priority: 200,
                pipelineId: "never"
            ),
        ]

        try AutoPipelineRouter.saveRules(rules, to: tempDir)
        let loaded = AutoPipelineRouter.loadRules(from: tempDir)
        XCTAssertEqual(loaded, rules)

        let ctx = CaptureContext(
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode",
            windowTitle: "FerroCapture — Build Log",
            displayId: 1,
            mode: .window,
            detectedPii: true
        )
        let matches = AutoPipelineRouter.match(context: ctx, rules: loaded)
        XCTAssertEqual(matches.map(\.id), ["pii-guard", "xcode-logs"])
        XCTAssertEqual(AutoPipelineRouter.bestMatch(context: ctx, rules: loaded)?.pipelineId, "share-safe-capture")
    }

    // MARK: - #12 Smart Clipboard & OCR Table Formatter

    func testOcrTableDetectorFormatsMarkdownAndRfc4180Csv() {
        let blocks: [OcrTextBlock] = [
            OcrTextBlock(text: "Service", x: 0.05, y: 0.10, width: 0.20, height: 0.04),
            OcrTextBlock(text: "Status", x: 0.40, y: 0.10, width: 0.15, height: 0.04),
            OcrTextBlock(text: "Note", x: 0.65, y: 0.10, width: 0.25, height: 0.04),
            OcrTextBlock(text: "Vault", x: 0.05, y: 0.20, width: 0.18, height: 0.04),
            OcrTextBlock(text: "OK", x: 0.40, y: 0.20, width: 0.10, height: 0.04),
            OcrTextBlock(text: "Fast, \"FTS5\" ready", x: 0.65, y: 0.20, width: 0.28, height: 0.04),
        ]

        let table = OcrTableDetector.detectTable(blocks: blocks)
        XCTAssertNotNil(table)
        XCTAssertEqual(table?.columnCount, 3)
        XCTAssertEqual(table?.headers, ["Service", "Status", "Note"])

        let md = table?.toMarkdown() ?? ""
        XCTAssertTrue(md.contains("| Service | Status | Note |"))
        XCTAssertTrue(md.contains("| --- | --- | --- |"))
        XCTAssertTrue(md.contains("| Vault | OK | Fast, \"FTS5\" ready |"))

        let csv = table?.toCSV() ?? ""
        XCTAssertTrue(csv.contains("Service,Status,Note"))
        XCTAssertTrue(csv.contains("\"Fast, \"\"FTS5\"\" ready\""))

        let imgURL = tempDir.appendingPathComponent("shot.png")
        let mdImg = SmartClipboardFormatter.format(
            preset: .markdownImage,
            imageURL: imgURL,
            ocrText: "ignored",
            altText: "Build Status"
        )
        XCTAssertEqual(mdImg.text, "![Build Status](\(imgURL.path))")

        let mdTable = SmartClipboardFormatter.format(
            preset: .markdownTable,
            imageURL: imgURL,
            ocrText: "fallback text",
            blocks: blocks
        )
        XCTAssertTrue(mdTable.text?.contains("| Service | Status | Note |") == true)

        var settings = AppSettings.default
        settings.clipboardFormatPreset = .markdownTable
        let store = AppSettingsStore(stateDirectory: tempDir)
        XCTAssertNoThrow(try store.save(settings))
        XCTAssertEqual(store.load().clipboardFormatPreset, .markdownTable)
    }

    // MARK: - #13 Watch-Folder Auto-Ingest

    func testWatchFolderIngestorDedupesScansPiiIndexesVaultAndEmitsEvent() throws {
        let watchDir = tempDir.appendingPathComponent("watch")
        let vaultDir = tempDir.appendingPathComponent("vault")
        let stateDir = tempDir.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let vault = try LocalVaultStore(rootDirectory: vaultDir)
        let bus = CaptureEventBus(stateDirectory: stateDir)
        let imgURL = watchDir.appendingPathComponent("dropped.png")
        let img = makeSplitPatternImage(width: 64, height: 64)
        let pngData = ImageStudioRenderer.encodeWithMetadata(img, format: .png)!.data
        try pngData.write(to: imgURL)

        let fakeSecret = "sk-live-0123456789abcdef0123"
        let config = WatchFolderConfig(
            enabled: true,
            folderPath: watchDir.path,
            autoOcr: true,
            autoRedactPii: true
        )
        let ingestor = WatchFolderIngestor(
            config: config,
            vault: vault,
            eventBus: bus,
            stateDirectory: stateDir,
            ocrProvider: { _ in "token=\(fakeSecret) ready" }
        )

        let first = ingestor.scanOnce()
        XCTAssertEqual(first.ingestedEntryIds.count, 1)
        XCTAssertEqual(first.skippedDuplicateCount, 0)
        XCTAssertEqual(first.piiFindingCount, 1)

        // Ensure raw secret never lands in Vault OCR text or emitted event log.
        let stored = vault.allEntries().first
        XCTAssertNotNil(stored)
        XCTAssertFalse(stored!.ocrText.contains(fakeSecret))
        XCTAssertTrue(stored!.tags.contains("pii-detected"))

        let events = bus.readEvents()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].kind, .watchIngested)
        XCTAssertEqual(events[0].schemaVersion, 1)

        // Second scan must dedupe by SHA-256.
        let second = ingestor.scanOnce()
        XCTAssertEqual(second.ingestedEntryIds.count, 0)
        XCTAssertEqual(second.skippedDuplicateCount, 1)
    }

    // MARK: - #14 Vault Retention

    func testRetentionPlannerProtectsPinnedAndTaggedAndSupportsDryRun() throws {
        let vaultDir = tempDir.appendingPathComponent("retention-vault")
        let vault = try LocalVaultStore(rootDirectory: vaultDir)

        let oldDate = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -45 * 86_400))
        let freshDate = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -2 * 86_400))

        let oldPlain = VaultEntry(
            id: "old-plain",
            fileName: "old.png",
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 5_000,
            appName: "Finder",
            ocrText: "",
            providerId: .oneDrive,
            createdAtISO: oldDate
        )
        let oldPinned = VaultEntry(
            id: "old-pinned",
            fileName: "pinned.png",
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 5_000,
            appName: "Finder",
            ocrText: "",
            providerId: .oneDrive,
            tags: ["pinned"],
            createdAtISO: oldDate
        )
        let oldTagged = VaultEntry(
            id: "old-tagged",
            fileName: "tagged.png",
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 5_000,
            appName: "Finder",
            ocrText: "",
            providerId: .oneDrive,
            tags: ["design"],
            createdAtISO: oldDate
        )
        let freshEntry = VaultEntry(
            id: "fresh",
            fileName: "fresh.png",
            mediaType: .image,
            width: 100,
            height: 100,
            byteCount: 5_000,
            appName: "Finder",
            ocrText: "",
            providerId: .oneDrive,
            createdAtISO: freshDate
        )

        let policy = RetentionPolicy(
            enabled: true,
            maxAgeDays: 30,
            maxTotalBytes: nil,
            uploadedOnly: true,
            protectPinnedAndTagged: true,
            useTrash: false
        )
        let plan = RetentionPlanner.plan(
            entries: [oldPlain, oldPinned, oldTagged, freshEntry],
            uploadedEntryIds: ["old-plain", "old-pinned", "old-tagged", "fresh"],
            now: Date(),
            policy: policy
        )
        XCTAssertEqual(plan.candidates.map(\.entryId), ["old-plain"])
        XCTAssertEqual(plan.protectedCount, 2)
        XCTAssertEqual(plan.reclaimableBytes, 5_000)

        let dryResult = try RetentionPlanner.execute(plan: plan, dryRun: true, fileManager: .default, vault: vault)
        XCTAssertTrue(dryResult.dryRun)
        XCTAssertEqual(dryResult.deletedEntryIds, ["old-plain"])
    }

    // MARK: - #15 CaptureEventBus & Allowlisted Hooks

    func testCaptureEventBusAppendsJsonlSanitizesSecretsAndBlocksShellHooks() throws {
        let stateDir = tempDir.appendingPathComponent("events-state")
        let markerFile = tempDir.appendingPathComponent("hook-ran.txt")
        let hookScript = tempDir.appendingPathComponent("safe-hook.sh")
        try "#!/bin/sh\necho \"$FERRO_CAPTURE_EVENT_KIND\" > \"\(markerFile.path)\"\n".write(
            to: hookScript,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookScript.path)

        let bus = CaptureEventBus(
            stateDirectory: stateDir,
            allowedHookExecutables: [hookScript.path]
        )

        let secret = "ghp_0123456789abcdefghij012345"
        let event = CaptureLifecycleEvent(
            correlationId: "corr-1",
            kind: .captureCreated,
            entryId: "entry-1",
            filePath: "/tmp/a.png",
            summary: "Captured token \(secret)",
            metadata: ["note": "Bearer 1234567890abcdef123456"]
        )

        let blockedHook = EventHookConfig(
            id: "shell-hook",
            enabled: true,
            executablePath: "/bin/sh",
            eventKinds: [.captureCreated],
            extraArguments: ["-c", "echo pwned"]
        )
        let safeHook = EventHookConfig(
            id: "allowlisted",
            enabled: true,
            executablePath: hookScript.path,
            eventKinds: [.captureCreated]
        )

        let results = bus.emit(event, hooks: [blockedHook, safeHook])
        XCTAssertEqual(results.count, 2)
        XCTAssertFalse(results[0].executed)
        XCTAssertNotNil(results[0].rejectedReason)
        XCTAssertTrue(results[1].executed)
        XCTAssertEqual(results[1].exitCode, 0)

        let marker = try String(contentsOf: markerFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(marker, "capture.created")

        let rawLog = try String(contentsOf: bus.eventsFileURL, encoding: .utf8)
        XCTAssertTrue(rawLog.contains("\"schema_version\":1"))
        XCTAssertFalse(rawLog.contains(secret))

        let decoded = bus.readEvents()
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].kind, .captureCreated)
        XCTAssertEqual(decoded[0].schemaVersion, 1)
    }

    // MARK: - 26th Hotkey: Ask AI About Last 30s

    func testAskAiReplayHotkeyPresentAcrossAllPresetsWithZeroConflicts() {
        XCTAssertEqual(HotkeyAction.askAiReplay.rawValue, "ask_ai_replay")
        XCTAssertEqual(HotkeyAction.askAiReplay.title, "Ask AI about the last 30 seconds")
        XCTAssertEqual(HotkeyAction.askAiReplay.category, .tools)

        for preset in HotkeyPreset.allCases {
            let registry = HotkeyRegistry(preset: preset)
            XCTAssertEqual(registry.bindings.count, 26, "Expected 26 bindings in preset \(preset)")
            XCTAssertEqual(registry.binding(for: .askAiReplay)?.displayString, "⌥⌘A")
            XCTAssertTrue(registry.detectConflicts().isEmpty, "Unexpected conflict in preset \(preset)")
        }

        let sections = HotkeyRegistry(preset: .ferro).buildTrayMenu(
            defaultProviderName: "Local Vault",
            replaySeconds: 60,
            isRecording: false,
            hideDesktopIcons: false,
            recentCount: 0
        )
        let toolsSection = sections.first { $0.id == "tools" }
        XCTAssertNotNil(toolsSection?.items.first { $0.id == "ask_ai_replay" && $0.title == "Ask AI about the last 30 seconds" && $0.shortcut == "⌥⌘A" })
    }
}
