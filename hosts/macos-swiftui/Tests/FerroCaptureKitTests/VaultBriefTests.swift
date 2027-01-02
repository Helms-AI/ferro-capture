import FerroCaptureKit
import XCTest

final class VaultBriefTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func item(_ store: LocalVaultStore, text: String) throws -> VaultEntry {
        try store.recordEntry(
            fileName: "private.png", filePath: root.appendingPathComponent("private.png").path,
            mediaType: .image, width: 640, height: 480, byteCount: 42,
            appName: "Shop", ocrText: text)
    }

    func testSelectedBriefIsBoundedRedactedAndDoesNotIncludePaths() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let first = try item(store, text: "Timeout a@example.org\n/Users/someone/image.png")
        let heavy = try item(store, text: String(repeating: "🟠", count: 10_000))
        _ = try item(store, text: "Do not include")
        let brief = try VaultBrief.build(entries: [first, heavy])
        XCTAssertTrue(brief.markdown.contains("Timeout"))
        XCTAssertTrue(brief.markdown.contains("REDACTED"))
        XCTAssertFalse(brief.markdown.contains("example.org"))
        XCTAssertFalse(brief.markdown.contains("private.png"))
        XCTAssertFalse(brief.markdown.contains("someone"))
        XCTAssertFalse(brief.markdown.contains("Do not include"))
        XCTAssertEqual(brief.sources.map(\.id), [first.id, heavy.id])
        XCTAssertTrue(brief.isTruncated)
        XCTAssertLessThan(brief.markdown.utf8.count, 8_192)
        XCTAssertThrowsError(try VaultBrief.build(entries: []))
        XCTAssertThrowsError(try VaultBrief.build(entries: [first, first]))
    }

    func testGrantExpiresCanBeRevokedAndIsBoundToVersions() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let grants = VaultGrantStore(rootDirectory: root)
        let first = try item(store, text: "First")
        XCTAssertNil(try grants.current())
        let issued = try grants.grant(entries: [first])
        XCTAssertEqual(try grants.current(), issued)
        XCTAssertNil(try grants.current(now: issued.expiresAt))
        try grants.revoke()
        XCTAssertNil(try grants.current())
        _ = try grants.grant(entries: [first])
        try store.addTags(["changed"], toEntryId: first.id)
        XCTAssertNil(try grants.current())
        XCTAssertThrowsError(try grants.grant(entries: [first]))
    }
}

extension VaultBriefTests {
    func testRedactionPrecedesTruncationAndHandlesWholeCharacters() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let source = try item(store, text: String(repeating: "🟠", count: 1000))
        let excerpt = VaultExcerpt(entry: source)
        XCTAssertLessThanOrEqual(excerpt.text.utf8.count, 2048)
        XCTAssertFalse(excerpt.text.contains("�"))
        XCTAssertTrue(excerpt.text.hasSuffix("…"))
    }
}

extension VaultBriefTests {
    func testProposalsRequireReviewOnTheExactSelectionAndCannotReplay() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let source = try item(store, text: "Checkout")
        let grants = VaultGrantStore(rootDirectory: root)
        let queue = VaultProposalStore(rootDirectory: root)
        let ref = VaultSourceRef(source)
        XCTAssertThrowsError(try queue.propose(source: ref, action: .addTags, tags: ["payment"], catalog: store))
        try grants.grant(entries: [source])
        XCTAssertThrowsError(try queue.propose(source: ref, action: .addTags, tags: ["a,b"], catalog: store))
        let change = try queue.propose(source: ref, action: .addTags, tags: ["payment"], catalog: store)
        XCTAssertEqual(try queue.propose(source: ref, action: .addTags, tags: ["payment"], catalog: store), change)
        XCTAssertEqual(try queue.pending(catalog: store), [change])
        XCTAssertEqual(store.entry(withId: source.id), source)
        try queue.reject(change, catalog: store)
        XCTAssertEqual(try queue.pending(catalog: store), [])
        XCTAssertThrowsError(try queue.approve(change, catalog: store))
        let retry = try queue.propose(source: ref, action: .addTags, tags: ["payment"], catalog: store)
        try grants.revoke()
        try grants.grant(entries: [source])
        XCTAssertThrowsError(try queue.approve(retry, catalog: store))
        XCTAssertTrue(try queue.pending(catalog: store).isEmpty)
        let current = try queue.propose(source: ref, action: .addTags, tags: ["payment"], catalog: store)
        try queue.approve(current, catalog: store)
        XCTAssertEqual(store.entry(withId: source.id)?.tags, ["payment"])
        XCTAssertThrowsError(try queue.approve(current, catalog: store))
        XCTAssertNil(try grants.current(catalog: store))
    }

    func testTrashRequestProtectsKeptCapturesAndHonorsEdits() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let source = try item(store, text: "Checkout")
        let grants = VaultGrantStore(rootDirectory: root)
        let queue = VaultProposalStore(rootDirectory: root)
        try grants.grant(entries: [source])
        let move = try queue.propose(source: VaultSourceRef(source), action: .trash, catalog: store)
        XCTAssertEqual(store.entry(withId: source.id), source)
        let protected = try store.updateDetails(id: source.id, isKept: true)
        XCTAssertThrowsError(try queue.approve(move, catalog: store))
        try grants.grant(entries: [protected])
        XCTAssertThrowsError(try queue.propose(source: VaultSourceRef(protected), action: .trash, catalog: store))
        XCTAssertEqual(store.entry(withId: source.id), protected)
    }
}

extension VaultBriefTests {
    func testTranscriptCueAndNotesRedactedBeforeSharing() throws {
        let store = try LocalVaultStore(rootDirectory: root)
        let source = try item(store, text: "")
        let edited = try store.updateDetails(
            id: source.id, displayTitle: "Ticket", notes: "Saved to (/Users/somebody/doc.txt).",
            sessionName: "Support",
            transcript: [VaultTranscriptCue(startSec: 2.5, endSec: 3.5, text: "Timeout from person@example.net")])
        let preview = try VaultBrief.build(entries: [edited])
        XCTAssertTrue(preview.markdown.contains("[2.5s] Timeout"))
        XCTAssertFalse(preview.markdown.contains("example.net"))
        XCTAssertFalse(preview.markdown.contains("somebody"))
        XCTAssertFalse(preview.markdown.contains("doc.txt"))
    }

    func testApprovalOfVerifiedTrashRequestUsesRecoverableTrashOnly() throws {
        let destination = root.appendingPathComponent("trashed")
        let store = try LocalVaultStore(
            rootDirectory: root,
            moveToTrash: { source in
                try FileManager.default.moveItem(at: source, to: destination)
            })
        let first = try item(store, text: "Discard")
        try Data("fixture".utf8).write(to: root.appendingPathComponent("private.png"))
        let grants = VaultGrantStore(rootDirectory: root)
        let queue = VaultProposalStore(rootDirectory: root)
        try grants.grant(entries: [first])
        let change = try queue.propose(source: VaultSourceRef(first), action: .trash, catalog: store)
        try queue.approve(change, catalog: store)
        XCTAssertEqual(try Data(contentsOf: destination), Data("fixture".utf8))
        XCTAssertNil(store.entry(withId: first.id))
        XCTAssertNil(try grants.current())
    }
}
