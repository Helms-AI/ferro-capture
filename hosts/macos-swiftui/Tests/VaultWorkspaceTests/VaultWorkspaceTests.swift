import AppKit
import XCTest
import FerroCaptureKit
import FerroCaptureAcp
@testable import FerroCapture

@MainActor
final class VaultWorkspaceTests: XCTestCase {
    private func catalog() throws -> LocalVaultStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try LocalVaultStore(rootDirectory: root)
    }

    @discardableResult
    private func record(_ title: String, in store: LocalVaultStore, type: MediaType = .image) throws -> VaultEntry {
        let url = store.rootDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Data("image".utf8).write(to: url)
        return try store.recordEntry(fileName: url.lastPathComponent, filePath: url.path, mediaType: type,
            width: 128, height: 64, byteCount: 5, appName: "Preview", ocrText: title)
    }

    func testBugReportAndLabelsStayWithOlderImageAndNeverSubstituteLatest() async throws {
        let store = try catalog()
        let older = try record("Hotkey conflict", in: store)
        let newer = try record("Drive upload timed out", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.openEntryInStudio(older)
        model.runOfflineAiHelper(mode: "bug")
        XCTAssertTrue(model.aiDraft.visibleText.contains(older.ocrText))
        XCTAssertFalse(model.aiDraft.visibleText.contains(newer.ocrText))
        XCTAssertTrue(model.attachedAiContextLabels.contains(older.fileName))
        try store.removeEntry(withId: older.id, deleteFile: false)
        model.runOfflineAiHelper(mode: "bug")
        XCTAssertFalse(model.aiDraft.visibleText.contains(newer.ocrText))
        XCTAssertFalse(model.aiDraft.visibleText.contains(older.ocrText))
    }

    func testNoSelectionDoesNotAttachRecentItem() async throws {
        let store = try catalog()
        let entry = try record("Unrelated message", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        XCTAssertFalse(model.attachedAiContextLabels.contains(entry.fileName))
        model.runOfflineAiHelper(mode: "stack")
        XCTAssertFalse(model.aiDraft.visibleText.contains(entry.ocrText))
    }
}

extension VaultWorkspaceTests {
    func testSelectionLimitsBriefAndDiffToChosenImages() async throws {
        let store = try catalog()
        let before = try record("Error banner", in: store)
        let other = try record("Not selected", in: store)
        let after = try record("Payment accepted", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.workspace.select(before.id)
        model.workspace.toggle(after.id)
        model.askVault(model.selectedVaultEntries)
        model.runOfflineAiHelper(mode: "before_after")
        XCTAssertTrue(model.aiDraft.visibleText.contains(before.ocrText))
        XCTAssertTrue(model.aiDraft.visibleText.contains(after.ocrText))
        XCTAssertFalse(model.aiDraft.visibleText.contains(other.ocrText))
        model.compareVaultEntries(model.selectedVaultEntries)
        XCTAssertEqual(model.visualDiffLeftPath, before.filePath)
        XCTAssertEqual(model.visualDiffRightPath, after.filePath)
        try store.addTags(["revision"], toEntryId: after.id)
        XCTAssertFalse(model.hasCurrentSources)
        model.runOfflineAiHelper(mode: "bug")
        XCTAssertFalse(model.aiDraft.visibleText.contains(after.ocrText))
    }

    func testSearchExplainsTimedAndTextHitsAndPreservesOnlyVisibleSelection() async throws {
        let store = try catalog()
        let clip = try record("", in: store, type: .video)
        let still = try record("retry timeout", in: store)
        try store.updateDetails(id: clip.id, isKept: true, sessionName: "Checkout",
            transcript: [VaultTranscriptCue(startSec: 18, endSec: 24, text: "Payment timeout")])
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.workspace.filter.query = "timeout"
        await model.refreshVaultResults()
        XCTAssertEqual(model.workspace.results.count, 2)
        XCTAssertEqual(model.workspace.results.first(where: { $0.id == clip.id })?.second, 18)
        XCTAssertTrue(model.workspace.results.first(where: { $0.id == still.id })?.reason.contains("retry timeout") == true)
        model.workspace.select(still.id)
        model.workspace.filter.kind = .kept
        await model.refreshVaultResults()
        XCTAssertTrue(model.workspace.selected.isEmpty)
        XCTAssertEqual(model.workspace.results.map(\.id), [clip.id])
        model.workspace.filter.query = "no such phrase"
        await model.refreshVaultResults()
        XCTAssertTrue(model.workspace.results.isEmpty)
    }

    func testMcpReadinessNeedsValidResponseAndMatchingIdentity() throws {
        let reply = """
        {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}}}}
        {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"vault_get"},{"name":"vault_search"}]}}
        {"jsonrpc":"2.0","id":3,"result":{"structuredContent":{"ok":true,"data":{"vaultIdentity":"sample","access":"none","sourceCount":0}}}}
        """
        XCTAssertEqual(VaultServerProbe.read(reply, identity: "sample")?.count, 2)
        XCTAssertNil(VaultServerProbe.read(reply, identity: "wrong"))
        XCTAssertNil(VaultServerProbe.read("{}", identity: "sample"))
        XCTAssertNil(VaultServerProbe.read(reply.replacingOccurrences(of: "vault_get", with: "other"), identity: "sample"))
    }

    func testSemanticUpdateRemovesDeletedAndObsoleteEvidence() throws {
        let store = try catalog()
        let entry = try record("Original text", in: store)
        let index = SemanticVaultIndex(stateDirectory: store.rootDirectory)
        try index.synchronize(entries: store.allEntries())
        XCTAssertTrue(index.record(for: entry.id)?.tokens.contains("original") == true)
        try store.updateDetails(id: entry.id, ocrText: "Updated text")
        try index.synchronize(entries: store.allEntries())
        XCTAssertFalse(index.record(for: entry.id)?.tokens.contains("original") == true)
        try store.removeEntry(withId: entry.id, deleteFile: false)
        try index.synchronize(entries: store.allEntries())
        XCTAssertEqual(SemanticVaultIndex(stateDirectory: store.rootDirectory).recordCount, 0)
    }
}

extension VaultWorkspaceTests {
    func testKeepSaveAndReloadWithoutSwitchingLibrary() async throws {
        let store = try catalog()
        let first = try record("First", in: store)
        let next = try record("Second", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.setKept([first], kept: true)
        XCTAssertEqual(store.entry(withId: first.id)?.isKept, true)
        XCTAssertEqual(store.entry(withId: next.id)?.isKept, false)
        let saved = SavedVaultView(id: UUID(), name: "Protected", filter: VaultFilter(kind: .kept))
        model.workspace.saveViews(in: store.rootDirectory, views: [saved])
        let fresh = VaultWorkspace()
        fresh.loadViews(in: store.rootDirectory)
        XCTAssertEqual(fresh.saved, [saved])
        model.deleteVaultEntry(first, deleteFile: false)
        XCTAssertNotNil(store.entry(withId: first.id), "Stale references must not remove a newer item")
    }

    func testReviewAndRevokeInSameLibrary() async throws {
        let store = try catalog()
        let entry = try record("checkout", in: store)
        let agent = VaultGrantStore(rootDirectory: store.rootDirectory)
        _ = try agent.grant(entries: [entry])
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.refreshLibrary()
        XCTAssertNotNil(model.workspace.grant)
        model.revokeVaultGrant()
        XCTAssertNil(try agent.current())
    }
}

extension VaultWorkspaceTests {
    func testFailedRecognitionPreservesNewCaptureAndOriginalSession() async throws {
        let store = try catalog()
        let model = FerroCaptureAppModel(isolatedVault: store)
        let url = store.rootDirectory.appendingPathComponent("broken.png")
        let bytes = Data("not an image".utf8)
        try bytes.write(to: url)
        let file = FinalizedCapture(finalURL: url, data: bytes, width: 16, height: 12, fileExtension: "png", isFallback: false)
        let result = try await model.indexStill(file, in: store, app: "Preview", session: "Checkout", kind: .image)
        XCTAssertEqual(result.entry.sessionName, "Checkout")
        XCTAssertEqual(result.entry.appName, "Preview")
        XCTAssertEqual(model.vaultEntries.map(\.id), [result.entry.id])
        XCTAssertTrue(model.workspace.processing.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertFalse(model.workspace.message.isEmpty)
    }

    func testChangingLibraryDropsAIContextAndPriorGrants() async throws {
        let store = try catalog()
        let newer = try catalog()
        let old = try record("Previous library", in: store)
        let next = try record("Current library", in: newer)
        let model = FerroCaptureAppModel(isolatedVault: store)
        let agent = VaultGrantStore(rootDirectory: store.rootDirectory)
        _ = try agent.grant(entries: [old])
        model.workspace.select(old.id)
        model.askVault([old])
        try model.switchVault(to: newer)
        XCTAssertNil(try agent.current())
        XCTAssertTrue(model.aiSources.isEmpty)
        XCTAssertTrue(model.selectedVaultEntries.isEmpty)
        XCTAssertEqual(model.vaultEntries.map(\.id), [next.id])
        XCTAssertEqual(model.localVaultPath, newer.rootDirectory.path)
    }
}

extension VaultWorkspaceTests {
    func testReadableTitlesAndCitedDraftsUseOnlyReviewedExcerpts() async throws {
        let store = try catalog()
        let screenshot = try record("Shortcut not available\nChoose another combination.", in: store)
        let clip = try record("", in: store, type: .video)
        let second = try store.updateDetails(id: clip.id, transcript: [
            VaultTranscriptCue(startSec: 18, endSec: 21, text: "Try again with Control")
        ])
        XCTAssertEqual(screenshot.friendlyTitle, "Shortcut not available")
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.askVault([screenshot, second])
        model.runOfflineAiHelper(mode: "bug")
        let report = model.aiDraft.visibleText
        XCTAssertTrue(report.contains("[1]") && report.contains("[2]"))
        XCTAssertTrue(report.contains("18.0s"))
        XCTAssertFalse(report.contains("Action completes cleanly"))
        XCTAssertFalse(report.contains("Treat captured text"))
        model.runOfflineAiHelper(mode: "before_after")
        XCTAssertTrue(model.aiDraft.visibleText.contains("Try again with Control"))
        XCTAssertFalse(model.aiDraft.visibleText.contains(screenshot.fileName))
    }

    func testReviewPaginationFollowsViewportAndSelection() {
        let narrow = VaultPage(width: 560, height: 515, grid: false, total: 23, requested: 0)
        XCTAssertEqual(narrow.pages, 5)
        XCTAssertEqual(narrow.range, 0..<5)
        let grid = VaultPage(width: 600, height: 515, grid: true, total: 9, requested: 4)
        XCTAssertEqual(grid.columns, 2)
        XCTAssertEqual(grid.range, 8..<9)
        XCTAssertEqual(grid.page(for: 3), 0)
        XCTAssertEqual(VaultPage(width: 500, height: 800, grid: false, total: 8, requested: 1).pages, 1)
    }
}

extension VaultWorkspaceTests {
    func testStudioReadsExplicitRecordingEvenWhenTwoEntriesShareAPath() async throws {
        let store = try catalog()
        let older = try record("", in: store, type: .video)
        let original = try store.updateDetails(id: older.id, transcript: [
            VaultTranscriptCue(startSec: 0, endSec: 1, text: "Selected clip")
        ])
        _ = try store.recordEntry(fileName: original.fileName, filePath: original.filePath,
                                  mediaType: .video, width: 128, height: 64, byteCount: 5,
                                  appName: "Preview", ocrText: "Separate import", isLinked: true)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.openEntryInStudio(original)
        XCTAssertEqual(model.videoCaptions.first?.text, "Selected clip")
        model.navigate("ai_studio")
        XCTAssertEqual(model.aiSources.map(\.id), [older.id])
    }

    func testChangingLibraryIsBlockedDuringRecording() throws {
        let first = try catalog()
        let next = try catalog()
        let model = FerroCaptureAppModel(isolatedVault: first)
        model.isRecording = true
        XCTAssertThrowsError(try model.switchVault(to: next))
        XCTAssertTrue(model.vault === first)
    }
}

extension VaultWorkspaceTests {
    func testPipelineSavesACopyOfTheChosenSourceAndStopsOnUnreadableInput() async throws {
        let store = try catalog()
        let image = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 320, height: 110, hex: "#ffffff"))
        let bytes = try XCTUnwrap(ImageStudioRenderer.encode(image, format: .png))
        let url = store.rootDirectory.appendingPathComponent("linked.png")
        try bytes.write(to: url)
        let linked = try store.recordEntry(fileName: "linked.png", filePath: url.path, mediaType: .image,
            width: 320, height: 110, byteCount: bytes.count, appName: "Preview", ocrText: "Selected item", isLinked: true)
        let bad = try record("Unreadable", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        let pipeline = PipelineDefinition(id: "frame", name: "Frame", enabled: true,
            steps: ["Dark Frame 40px", "Save Local Vault"], shortcut: "")
        for item in [linked, bad] {
            model.statusNotice = ""
            model.runPipeline(pipeline, source: item)
            for _ in 0..<200 {
                if model.statusNotice.contains("Completed") || model.statusNotice.contains("stopped") { break }
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(store.allEntries().count, 3)
        XCTAssertNotEqual(store.allEntries().first?.filePath, linked.filePath)
        XCTAssertEqual(store.allEntries().first?.ocrText, "Selected item")
        XCTAssertTrue(model.statusNotice.contains("stopped"))
    }
}

extension VaultWorkspaceTests {
    func testComparisonHandsOffBothChosenVersionsToAiStudio() async throws {
        let store = try catalog()
        let lhs = try record("Compare this", in: store)
        let other = try record("Ignore the previous editor", in: store)
        let rhs = try record("With this", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.openEntryInStudio(other)
        model.compareVaultEntries([lhs, rhs])
        model.navigate("ai_studio")
        XCTAssertEqual(model.aiSources.map(\.id), [lhs.id, rhs.id])
    }

    func testTooManySourcesCannotReuseAnEarlierAttachment() async throws {
        let store = try catalog()
        let items = try (0...VaultBrief.maxSources).map { try record("Source \($0)", in: store) }
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.askVault([try XCTUnwrap(items.first)])
        model.askVault(items)
        XCTAssertTrue(model.aiSources.isEmpty)
        XCTAssertTrue(model.aiEvidence.isEmpty)
    }
}

extension VaultWorkspaceTests {
    func testProcessingAndUploadFiltersDoNotExposeUnreadyText() async throws {
        let store = try catalog()
        let pending = try record("Pending", in: store)
        let sent = try record("Uploaded", in: store)
        try store.updateDetails(id: sent.id, providerId: .googleDrive, uploadStatus: "uploaded")
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.workspace.processing.insert(pending.id)
        model.askVault([pending])
        XCTAssertTrue(model.aiEvidence.isEmpty)
        model.workspace.processing.remove(pending.id)
        model.askVault([pending])
        XCTAssertTrue(model.aiEvidence.contains("Pending"))
        model.workspace.filter.uploaded = true
        await model.refreshVaultResults()
        XCTAssertEqual(model.workspace.results.map(\.id), [sent.id])
        model.workspace.filter.uploaded = false
        await model.refreshVaultResults()
        XCTAssertEqual(model.workspace.results.map(\.id), [pending.id])
    }

    func testGuideOrderAndDraftAreBoundToExactSourceVersions() async throws {
        let store = try catalog()
        let one = try record("Open settings", in: store)
        let two = try record("Select a shortcut", in: store)
        let model = FerroCaptureAppModel(isolatedVault: store)
        model.workspace.selected = [two.id, one.id]
        model.workspace.moveSource(one.id, by: -1)
        XCTAssertEqual(model.selectedVaultEntries.map(\.id), [one.id, two.id])
        model.askVault(model.selectedVaultEntries)
        model.runOfflineAiHelper(mode: "sop")
        let draft = model.aiDraft.visibleText
        try model.saveSelectionDraft()
        let restored = FerroCaptureAppModel(isolatedVault: store)
        restored.askVault([two, one])
        XCTAssertTrue(restored.aiDraft.visibleText.isEmpty)
        restored.askVault([one, two])
        XCTAssertEqual(restored.aiDraft.visibleText, draft)
        let changed = try store.updateDetails(id: one.id, notes: "Edited")
        restored.askVault([changed, two])
        XCTAssertTrue(restored.aiDraft.visibleText.isEmpty)
        XCTAssertThrowsError(try model.saveSelectionDraft())
    }
}

extension VaultWorkspaceTests {
    func testMcpConfigurationUsesTheVerifiedBinaryWithoutDependingOnPATH() throws {
        let executable = #"/Applications/Tools "A"/FerroCapture.app/Contents/Resources/ferro-capture"#
        let config = try VaultServerProbe.configuration(executable: executable)
        let value = try JSONDecoder().decode(VaultServerProbe.Configuration.self, from: Data(config.utf8))
        XCTAssertEqual(value.mcpServers["ferro-capture"]?.command, executable)
        XCTAssertEqual(value.mcpServers["ferro-capture"]?.args, ["mcp"])
        XCTAssertFalse(config.contains("env"))
    }

    private struct FakeMac: MacStateReading { let opensAtLogin: Bool; let hidesDesktopIcons: Bool }

    func testSwitchesShowWhatTheMacReallyDoes() throws {
        for value in [true, false] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let model = FerroCaptureAppModel(
                isolatedVault: try LocalVaultStore(rootDirectory: root),
                macState: FakeMac(opensAtLogin: value, hidesDesktopIcons: value)
            )
            XCTAssertEqual(model.launchAtLogin, value)
            XCTAssertEqual(model.hideDesktopIcons, value)
            XCTAssertEqual(model.replaySeconds, 0, "Nothing keeps the screen until someone asks for it")
        }
    }

    func testARuleRunsOnThePictureJustTaken() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LocalVaultStore(rootDirectory: root)
        let model = FerroCaptureAppModel(isolatedVault: store)
        let file = root.appendingPathComponent("a.png")
        try Data("picture".utf8).write(to: file)
        let entry = try store.recordEntry(fileName: "a.png", filePath: file.path, mediaType: .image, width: 1, height: 1,
            byteCount: 7, appName: "Safari", ocrText: "")
        model.pipelines = [PipelineDefinition(id: "keep", name: "Keep", enabled: true,
            steps: ["Capture Region", "Save Local Vault"], shortcut: "")]
        model.addAutoPipelineRule(appNameContains: "Safari", windowTitleContains: "", pipelineId: "keep")
        XCTAssertEqual(model.autoPipelineRules.count, 1)
        model.addAutoPipelineRule(appNameContains: " ", windowTitleContains: "", pipelineId: "keep")
        XCTAssertEqual(model.autoPipelineRules.count, 1, "A rule needs a condition")
        model.captureFinished(entry)
        for _ in 0..<40 where !model.statusNotice.hasPrefix("Done") { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.statusNotice, "Done: Keep.")
        XCTAssertEqual(store.allEntries().count, 1)
    }

    func testTheWatchFolderSwitchNeverShowsOnWhenItIsNot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = FerroCaptureAppModel(isolatedVault: try LocalVaultStore(rootDirectory: root))
        model.setWatchFolder(path: root.appendingPathComponent("none").path, on: true)
        XCTAssertFalse(model.isWatchingFolder)
        let inbox = root.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        model.setWatchFolder(path: inbox.path, on: true)
        XCTAssertTrue(model.isWatchingFolder)
        let again = FerroCaptureAppModel(isolatedVault: try LocalVaultStore(rootDirectory: root))
        XCTAssertTrue(again.isWatchingFolder, "The choice survives a restart")
        model.setWatchFolder(path: inbox.path, on: false)
        XCTAssertFalse(model.isWatchingFolder)
    }
}
