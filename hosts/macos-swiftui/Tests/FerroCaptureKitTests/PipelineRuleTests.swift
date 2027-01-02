import XCTest
@testable import FerroCaptureKit

final class PipelineRuleTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let safe = PipelineDefinition(id: "safe", name: "Safe", enabled: true,
        steps: ["Capture Region", "Auto-Redact Secrets", "Upload to OneDrive"], shortcut: "")
    private let read = PipelineDefinition(id: "read", name: "Read", enabled: false, steps: ["Offline Vision OCR"], shortcut: "")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ rules: [PipelineTriggerRule], title: String = "Invoice (draft)") -> String? {
        AutoPipelineRouter.pipeline(for: CaptureContext(appName: "Safari", windowTitle: title), rules: rules, in: [safe, read])?.id
    }

    func testARuleRunsItsPipeline() {
        XCTAssertEqual(run([PipelineTriggerRule(id: "a", name: "", appNameContains: "safari", pipelineId: "safe")]), "safe")
        XCTAssertNil(run([PipelineTriggerRule(id: "a", name: "", appNameContains: "Xcode", pipelineId: "safe")]))
    }

    func testARuleWithoutAConditionNeverRuns() {
        XCTAssertNil(run([PipelineTriggerRule(id: "a", name: "", pipelineId: "safe")]))
        XCTAssertNil(run([PipelineTriggerRule(id: "a", name: "", appNameContains: "  ", pipelineId: "safe")]))
        XCTAssertTrue(AutoPipelineRouter.match(context: CaptureContext(appName: "Safari"),
            rules: [PipelineTriggerRule(id: "a", name: "", pipelineId: "safe")]).isEmpty)
    }

    func testAPausedOrDeletedPipelineNeverRuns() {
        let rules = ["read", "gone"].map { PipelineTriggerRule(id: $0, name: "", priority: 9, appNameContains: "Safari", pipelineId: $0) }
        XCTAssertNil(run(rules))
        XCTAssertEqual(run(rules + [PipelineTriggerRule(id: "z", name: "", appNameContains: "Safari", pipelineId: "safe")]), "safe")
    }

    func testAWindowTitleIsPlainText() {
        let rule = PipelineTriggerRule(id: "a", name: "", windowTitleContains: "invoice (", pipelineId: "safe")
        XCTAssertEqual(run([rule]), "safe")
        XCTAssertNil(run([rule], title: "Invoice"))
    }

    func testRulesFromBeforeTheyWorkedStartTurnedOff() throws {
        let old = PipelineTriggerRule(id: "a", name: "Old", appNameContains: "Safari", pipelineId: "safe")
        try JSONEncoder().encode([old]).write(to: folder.appendingPathComponent("auto-pipelines.json"))
        XCTAssertEqual(AutoPipelineRouter.loadRules(from: folder).map(\.enabled), [false])
        try AutoPipelineRouter.saveRules([old], to: folder)
        XCTAssertEqual(AutoPipelineRouter.loadRules(from: folder).map(\.enabled), [true])
    }

    func testARunOnAnExistingPictureTakesNoOther() {
        XCTAssertEqual(safe.stepsAfterCapture, ["Auto-Redact Secrets", "Upload to OneDrive"])
        XCTAssertTrue(safe.uploads)
        XCTAssertFalse(read.uploads)
    }

    func testEveryStepOfferedIsKnownAndHasPlainWords() {
        for step in PipelineStepCatalog.availableSteps + ["Upload to S3 / R2", "Apply Dark Frame"] {
            XCTAssertNotNil(PipelineStepCatalog.kind(of: step), step)
        }
        XCTAssertNil(PipelineStepCatalog.kind(of: "Send to the moon"))
        XCTAssertEqual(PipelineStepCatalog.plainName("Auto-Redact Secrets"), "Cover secrets")
        XCTAssertEqual(PipelineStepCatalog.plainName("Upload to OneDrive"), "Upload to OneDrive")
    }
}

final class WatchFolderTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var inbox: URL { root.appendingPathComponent("inbox") }
    private func vault() throws -> LocalVaultStore { try LocalVaultStore(rootDirectory: root.appendingPathComponent("vault")) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("inbox"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func picture(_ shade: CGFloat) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: shade, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        return try XCTUnwrap(ImageStudioRenderer.encodeWithMetadata(XCTUnwrap(context.makeImage()), format: .png)).data
    }

    func testPicturesThatArriveLaterAreCollectedOnce() async throws {
        let store = try vault()
        try picture(0.2).write(to: inbox.appendingPathComponent("before.png"))
        let watch = WatchFolder(vault: store, stateDirectory: root, ocrProvider: { _ in "" })
        try watch.turnOn(WatchFolderConfig(enabled: true, folderPath: inbox.path)) { _ in }
        XCTAssertTrue(watch.isOn)
        try await Task.sleep(for: .milliseconds(300))
        // A slow copy: the first half arrives before the second.
        let data = try picture(0.9), file = inbox.appendingPathComponent("later.png")
        try data.prefix(data.count / 2).write(to: file)
        try await Task.sleep(for: .milliseconds(400))
        try data.write(to: file)
        for _ in 0..<60 where store.allEntries().count < 2 { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(store.allEntries().map(\.fileName).sorted(), ["before.png", "later.png"])
        XCTAssertEqual(store.allEntries().first { $0.fileName == "later.png" }?.width, 40)
        watch.turnOff()
        XCTAssertFalse(watch.isOn)
    }

    func testALostListOfCollectedPicturesAddsNothingTwice() async throws {
        let store = try vault()
        try picture(0.2).write(to: inbox.appendingPathComponent("scan.png"))
        let config = WatchFolderConfig(enabled: true, folderPath: inbox.path)
        let first = try await WatchFolder(vault: store, stateDirectory: root, ocrProvider: { _ in "" }).addOnce(config)
        XCTAssertEqual(first.ingestedEntryIds.count, 1)
        try FileManager.default.removeItem(at: root.appendingPathComponent("watch-ingested-hashes.json"))
        let second = try await WatchFolder(vault: store, stateDirectory: root, ocrProvider: { _ in "" }).addOnce(config)
        XCTAssertEqual(second.ingestedEntryIds.count, 0)
        XCTAssertEqual(store.allEntries().count, 1)
    }

    func testItStaysOffWithoutAFolderAndForTheVaultItself() throws {
        let store = try vault()
        let watch = WatchFolder(vault: store, stateDirectory: root)
        let missing = WatchFolderConfig(enabled: true, folderPath: root.appendingPathComponent("none").path)
        XCTAssertThrowsError(try watch.turnOn(missing) { _ in }) { XCTAssertEqual($0 as? WatchFolderProblem, .missing) }
        let itself = WatchFolderConfig(enabled: true, folderPath: store.rootDirectory.path + "/")
        XCTAssertThrowsError(try watch.turnOn(itself) { _ in }) { XCTAssertEqual($0 as? WatchFolderProblem, .isVault) }
        XCTAssertFalse(watch.isOn)
    }

    func testTheChoiceIsRemembered() throws {
        XCTAssertNil(WatchFolder.load(from: root))
        let config = WatchFolderConfig(enabled: true, folderPath: inbox.path)
        try WatchFolder.save(config, to: root)
        XCTAssertEqual(WatchFolder.load(from: root), config)
    }
}
