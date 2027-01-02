import CoreGraphics
import Foundation
import XCTest
@testable import FerroCaptureKit

final class VaultCatalogTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    @discardableResult
    private func record(in store: LocalVaultStore, url: URL? = nil) throws -> VaultEntry {
        try store.recordEntry(
            fileName: "test.png", filePath: url?.path, mediaType: .image,
            width: 100, height: 200, byteCount: 18, appName: "Safari",
            ocrText: "Payment pending", windowTitle: "Checkout window"
        )
    }

    func testIndependentWritersSeeChangesWithoutRestartAndNeverLoseTags() throws {
        let app = try LocalVaultStore(rootDirectory: root)
        let first = try record(in: app)
        let agent = try LocalVaultStore(rootDirectory: root)
        let second = try record(in: app)
        try app.addTags(["UI"], toEntryId: first.id)
        XCTAssertEqual(agent.allEntries().map(\.id), [second.id, first.id])
        XCTAssertEqual(agent.entry(withId: first.id)?.tags, ["ui"])
        try agent.addTags(["MCP"], toEntryId: first.id)
        XCTAssertEqual(app.entry(withId: first.id)?.tags, ["mcp", "ui"])
        let reopened = try LocalVaultStore(rootDirectory: root)
        XCTAssertEqual(reopened.allEntries().count, 2)
        XCTAssertEqual(reopened.entry(withId: first.id)?.tags, ["mcp", "ui"])
        XCTAssertEqual(reopened.search(query: "Checkout window", mediaType: nil, providerId: nil).count, 2)
        XCTAssertTrue(try agent.removeEntry(withId: second.id, deleteFile: false))
        XCTAssertNil(app.entry(withId: second.id))
        XCTAssertEqual(app.search(query: "payment", mediaType: nil, providerId: nil).count, 1)
    }

    func testConcurrentFirstLaunchMigratesOnceAndPreservesEveryWriter() throws {
        let root = self.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy = VaultEntry(id: "legacy", fileName: "original.png", mediaType: .image,
                                width: 1, height: 1, byteCount: 4, appName: "Safari", ocrText: "",
                                providerId: .local, createdAtISO: "2026-01-01T00:00:00Z")
        try JSONEncoder().encode([legacy]).write(to: root.appendingPathComponent("vault-index.json"))
        let writers = 8
        DispatchQueue.concurrentPerform(iterations: writers) { index in
            do {
                let store = try LocalVaultStore(rootDirectory: root)
                try store.addTags(["writer\(index)"], toEntryId: legacy.id)
                try store.recordEntry(fileName: "capture\(index).png", mediaType: .image,
                                      width: 1, height: 1, byteCount: 1, appName: "Finder", ocrText: "Visible")
            } catch {
                XCTFail("Failed to open and write concurrent Vault \(index) — \(error)")
            }
        }
        let vault = try LocalVaultStore(rootDirectory: root)
        XCTAssertEqual(vault.allEntries().count, writers + 1)
        XCTAssertEqual(vault.entry(withId: legacy.id)?.tags.count, writers)
        XCTAssertEqual(vault.search(query: "Visible", mediaType: nil, providerId: nil).count, writers)
    }

    func testMalformedCatalogCannotBeOverwrittenAsEmpty() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy = root.appendingPathComponent("vault-index.json")
        let bytes = Data("[{".utf8)
        try bytes.write(to: legacy)
        XCTAssertThrowsError(try LocalVaultStore(rootDirectory: root))
        XCTAssertEqual(try Data(contentsOf: legacy), bytes)
    }

    func testSameSecondCapturesNeverReplaceOriginals() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        func capture(_ gray: CGFloat) throws -> FinalizedCapture {
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            return try CaptureDefaultsProcessor.finalizeImage(
                XCTUnwrap(context.makeImage()), targetDirectory: root, filenameTemplate: "{time}.{ext}",
                appSlug: "Safari", formatLabel: "PNG", retinaScaleLabel: "2×",
                date: Date(timeIntervalSince1970: 0)
            )
        }
        let first = try capture(0)
        let second = try capture(1)
        XCTAssertNotEqual(first.finalURL, second.finalURL)
        XCTAssertEqual(try Data(contentsOf: first.finalURL), first.data)
        XCTAssertEqual(try Data(contentsOf: second.finalURL), second.data)
    }

    func testDistantCapturesFromSameAppFormDistinctChronologicalSessions() {
        func entry(id: String, minute: String) -> VaultEntry {
            VaultEntry(id: id, fileName: "a.png", mediaType: .image, width: 10, height: 10,
                       byteCount: 7, appName: "Safari", ocrText: "", providerId: .local,
                       createdAtISO: "2026-12-31T10:\(minute):00Z")
        }
        let captures = [entry(id: "new", minute: "45"), entry(id: "start", minute: "02"), entry(id: "end", minute: "03")]
        let groups = VaultAnalyticsEngine.groupSessions(entries: captures)
        XCTAssertEqual(groups.map(\.entryIds), [["new"], ["start", "end"]])
        XCTAssertEqual(Set(groups.map(\.id)).count, 2)
    }
}

extension VaultCatalogTests {
    func testTrashFailureLeavesCatalogAndFileInPlace() throws {
        let vault = try LocalVaultStore(rootDirectory: root, moveToTrash: { _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        let file = root.appendingPathComponent("test.png")
        let contents = Data("please preserve me".utf8)
        try contents.write(to: file)
        let entry = try record(in: vault, url: file)
        let before = vault.changeVersion
        XCTAssertThrowsError(try vault.removeEntry(withId: entry.id))
        XCTAssertEqual(try Data(contentsOf: file), contents)
        XCTAssertEqual(try LocalVaultStore(rootDirectory: root).allEntries(), [entry])
        XCTAssertEqual(vault.changeVersion, before)
    }

    func testLinkedImportsAndDuplicateFileReferencesCannotDeleteOriginals() throws {
        let vault = try LocalVaultStore(rootDirectory: root)
        let external = root.appendingPathComponent("source.png")
        try Data("example".utf8).write(to: external)
        let linked = try vault.recordEntry(
            fileName: "source.png", filePath: external.path, mediaType: .image, width: 1,
            height: 1, byteCount: 7, appName: "Watch Folder", ocrText: "", isLinked: true
        )
        XCTAssertThrowsError(try vault.removeEntry(withId: linked.id, permanent: true))
        XCTAssertTrue(try vault.removeEntry(withId: linked.id, deleteFile: false))
        let owned = try record(in: vault, url: external)
        try record(in: vault, url: external)
        XCTAssertThrowsError(try vault.removeEntry(withId: owned.id, permanent: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: external.path))
    }

    func testLegacyRowsMigrateOnceWithDefaultsAndRevisions() throws {
        let legacy = root.appendingPathComponent("vault-index.json")
        let data = Data(#"[{"id":"item-a","fileName":"rec.mov","mediaType":"video","width":4,"height":4,"byteCount":10,"appName":"Safari","ocrText":"","providerId":"local","uploadStatus":"Local Only","tags":[],"createdAtISO":"2026-12-31T10:00:00Z"}]"#.utf8)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: legacy)
        let vault = try LocalVaultStore(rootDirectory: root)
        let listener = try LocalVaultStore(rootDirectory: root)
        let version = listener.changeVersion
        let initial = try XCTUnwrap(vault.allEntries().first)
        XCTAssertEqual(initial.title, "rec.mov")
        XCTAssertEqual(initial.revision, 1)
        XCTAssertFalse(initial.isKept)
        let excerpt = VaultTranscriptCue(startSec: 18, endSec: 19, text: "Retry timed out")
        let updated = try vault.updateDetails(
            id: initial.id, expectedRevision: initial.revision, displayTitle: "Payment",
            notes: "First run", tags: [" Review ", "review"], isKept: true,
            sessionName: "Shopping", transcript: [excerpt], durationSec: 20,
            providerId: .googleDrive, uploadStatus: "Uploaded", shareLink: "https://example.org/file"
        )
        XCTAssertEqual(listener.changeVersion, version + 1)
        XCTAssertEqual(listener.entry(withId: initial.id), updated)
        XCTAssertEqual(updated.tags, ["review"])
        XCTAssertEqual(updated.title, "Payment")
        XCTAssertEqual(updated.revision, 2)
        XCTAssertEqual(updated.transcript, [excerpt])
        XCTAssertEqual(updated.durationSec, 20)
        XCTAssertEqual(updated.shareLink, "https://example.org/file")
        for q in ["payment", "first run", "shopping", "timed", "retry", "review"] {
            XCTAssertEqual(listener.search(query: q, mediaType: .video, providerId: .googleDrive), [updated], q)
        }
        XCTAssertThrowsError(try vault.updateDetails(id: initial.id, expectedRevision: 1, displayTitle: "Stale"))
        XCTAssertThrowsError(try vault.removeEntry(withId: initial.id, deleteFile: false, expectedRevision: 1))
        let cleared = try vault.updateDetails(id: initial.id, displayTitle: "", notes: "", sessionName: "", transcript: [])
        XCTAssertEqual(cleared.title, "rec.mov")
        XCTAssertNil(cleared.sessionName)
        XCTAssertTrue(listener.search(query: "retry", mediaType: nil, providerId: nil).isEmpty)
        XCTAssertTrue(try vault.removeEntry(withId: initial.id, deleteFile: false))
        XCTAssertTrue(try LocalVaultStore(rootDirectory: root).allEntries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: legacy), data)
    }

    func testManualGroupsOverrideApplicationAndTime() {
        func item(id: String) -> VaultEntry {
            VaultEntry(id: id, fileName: "capture.png", mediaType: .image, width: 1, height: 1,
                       byteCount: 7, appName: id, ocrText: "", providerId: .local,
                       createdAtISO: "2026-12-31T\(id):00:00Z", sessionName: "Retry flow")
        }
        let groups = VaultAnalyticsEngine.groupSessions(entries: [item(id: "11"), item(id: "01")])
        XCTAssertEqual(groups.map(\.entryIds), [["01", "11"]])
        XCTAssertEqual(groups.first?.sessionName, "Retry flow")
    }

    func testSavedRootAndExplicitOverride() throws {
        let custom = root.appendingPathComponent("Shared", isDirectory: true)
        let explicit = root.appendingPathComponent("Test", isDirectory: true)
        XCTAssertEqual(LocalVaultStore.resolvedRoot(stateDirectory: root), root)
        var settings = AppSettings.default
        settings.localVaultPath = custom.path
        try AppSettingsStore(stateDirectory: root).save(settings)
        XCTAssertEqual(LocalVaultStore.resolvedRoot(stateDirectory: root), custom)
        XCTAssertEqual(LocalVaultStore.resolvedRoot(explicit: explicit, stateDirectory: root), explicit)
    }

    func testRetentionRequiresFreshPlanAndSkipsKeptItems() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let item = try record(in: store)
        let policy = RetentionPolicy(enabled: true, maxAgeDays: 0, uploadedOnly: false)
        let plan = RetentionPlanner.plan(entries: store.allEntries(), now: Date.distantFuture, policy: policy)
        XCTAssertEqual(plan.candidates.count, 1)
        try store.updateDetails(id: item.id, isKept: true)
        XCTAssertThrowsError(try RetentionPlanner.execute(plan: plan, dryRun: false, vault: store))
        let refreshed = RetentionPlanner.plan(entries: store.allEntries(), now: Date.distantFuture, policy: policy)
        XCTAssertEqual(refreshed.protectedCount, 1)
        XCTAssertTrue(refreshed.candidates.isEmpty)
    }

    func testRetentionOnlyAcceptsSuccessfulUploadsForCurrentProvider() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let policy = RetentionPolicy(enabled: true, maxAgeDays: 0, uploadedOnly: true)
        let item = try record(in: store)
        func candidates() -> [String] {
            RetentionPlanner.plan(entries: store.allEntries(), now: .distantFuture, policy: policy)
                .candidates.map(\.entryId)
        }
        try store.updateDetails(id: item.id, providerId: .googleDrive, uploadStatus: "Pending")
        XCTAssertTrue(candidates().isEmpty)
        try store.updateDetails(id: item.id, uploadStatus: "Failed")
        XCTAssertTrue(candidates().isEmpty)
        try store.updateDetails(id: item.id, uploadStatus: "Uploaded")
        XCTAssertEqual(candidates(), [item.id])
        try store.updateDetails(id: item.id, providerId: .oneDrive)
        XCTAssertTrue(candidates().isEmpty)
    }

    func testLinkedOriginalsNeverCountTowardsLocalVaultSizeLimit() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        try record(in: store)
        try store.recordEntry(
            fileName: "external.mov", mediaType: .video, width: 100, height: 200, byteCount: 1_000_000,
            appName: "Camera", ocrText: "", isLinked: true
        )
        let policy = RetentionPolicy(enabled: true, maxAgeDays: nil, maxTotalBytes: 100, uploadedOnly: false)
        let plan = RetentionPlanner.plan(entries: store.allEntries(), policy: policy)
        XCTAssertTrue(plan.candidates.isEmpty)
        XCTAssertEqual(plan.reclaimableBytes, 0)
    }

    func testInvalidFilenameCannotEscapeVault() throws {
        let invalid = "../\(UUID().uuidString).png"
        XCTAssertThrowsError(try LocalVaultStore.saveUnique(Data("test".utf8), fileName: invalid, in: root))
    }

    func testMediaDestinationHonorsTemplateAndSafelyAvoidsExistingFiles() throws {
        let vault = try LocalVaultStore(rootDirectory: root)
        XCTAssertThrowsError(try vault.mediaURL(fileName: "../outside.mp4"))
        for name in ["recording.mov", "region.gif", "replay.mp4"] {
            let original = try vault.mediaURL(fileName: name)
            XCTAssertEqual(original.lastPathComponent, name)
            try Data("original".utf8).write(to: original)
            let second = try vault.mediaURL(fileName: name)
            XCTAssertEqual(second.deletingPathExtension().lastPathComponent,
                           original.deletingPathExtension().lastPathComponent + "-2")
            XCTAssertEqual(second.pathExtension, original.pathExtension)
            XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        }
    }

    func testRestrictedNearDuplicatesCannotBeBridgedByAnUnapprovedImage() throws {
        let vault = try LocalVaultStore(rootDirectory: root)
        let index = try VaultIndexFts5(databaseURL: vault.ftsIndexURL)
        try index.upsertHash(id: "a", dhash: 0, width: 8, height: 8)
        try index.upsertHash(id: "b", dhash: 1, width: 8, height: 8)
        try index.upsertHash(id: "c", dhash: 3, width: 8, height: 8)
        XCTAssertEqual(vault.findNearDuplicates(maxDistance: 1).first?.memberIds, ["a", "b", "c"])
        XCTAssertEqual(vault.findNearDuplicates(maxDistance: 1, restrictedTo: ["a", "b"]).first?.memberIds, ["a", "b"])
        XCTAssertTrue(vault.findNearDuplicates(maxDistance: 1, restrictedTo: ["a", "c"]).isEmpty)
        XCTAssertTrue(vault.findNearDuplicates(maxDistance: 1, restrictedTo: []).isEmpty)
    }
}

extension VaultCatalogTests {
    func testMigrationPreservesSearchableWindowAndRecoversMissingHashes() throws {
        let legacyIndex = try VaultIndexFts5(databaseURL: root.appendingPathComponent("vault-index.sqlite"))
        let file = root.appendingPathComponent("example.png")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let data = try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(XCTUnwrap(context.makeImage()), format: .png)?.data)
        try data.write(to: file)
        let original = VaultEntry(id: "example", fileName: "example.png", filePath: file.path, mediaType: .image,
                                  width: 4, height: 4, byteCount: data.count, appName: "Safari", ocrText: "visible",
                                  providerId: .local, createdAtISO: "2026-12-31T00:00:00Z")
        try JSONEncoder().encode([original]).write(to: root.appendingPathComponent("vault-index.json"))
        try legacyIndex.upsertDocument(id: original.id, fileName: original.fileName, appName: "Safari",
                                       ocrText: "obsolete", tags: [], windowTitle: "Cart history")
        let store = try LocalVaultStore(rootDirectory: root)
        XCTAssertNotNil(store.hashRecord(forEntryId: original.id))
        XCTAssertEqual(store.search(query: "Cart history", mediaType: nil, providerId: nil).first?.id, original.id)
        XCTAssertTrue(store.search(query: "obsolete", mediaType: nil, providerId: nil).isEmpty)
    }

    func testSameFileUnderTwoSpellingsIsProtected() throws {
        let vault = try LocalVaultStore(rootDirectory: root)
        let file = root.appendingPathComponent("test.png")
        try Data("preserve".utf8).write(to: file)
        let first = try record(in: vault, url: file)
        try record(in: vault, url: URL(fileURLWithPath: root.path + "/./test.png"))
        XCTAssertThrowsError(try vault.removeEntry(withId: first.id, permanent: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testEditedTextReplacesOriginalSearchAndRejectsInvalidCues() throws {
        let vault = try LocalVaultStore(rootDirectory: root)
        let entry = try record(in: vault)
        let edited = try vault.updateDetails(id: entry.id, ocrText: "Corrected")
        XCTAssertTrue(vault.search(query: "payment", mediaType: nil, providerId: nil).isEmpty)
        XCTAssertEqual(vault.search(query: "corrected", mediaType: nil, providerId: nil), [edited])
        let invalid = VaultTranscriptCue(startSec: 5, endSec: 1, text: "invalid")
        XCTAssertThrowsError(try vault.updateDetails(id: entry.id, transcript: [invalid]))
        XCTAssertEqual(vault.allEntries(), [edited])
    }
}
