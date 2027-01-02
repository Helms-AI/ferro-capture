import FerroCaptureKit
import XCTest

@testable import FerroCaptureCli

final class VaultAgentTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    @discardableResult
    private func insert(_ cli: CommandDispatcher, text: String = "Payment timeout for user@example.org") throws -> VaultEntry {
        try cli.vault.recordEntry(
            fileName: "capture.png", filePath: "/example/private/path.png", mediaType: .image,
            width: 640, height: 480, byteCount: 42, appName: "Shop", ocrText: text)
    }

    func testUnsharedVaultStaysPrivateAndReadOnly() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        for verb in [
            "vault_search", "vault_get", "vault_sessions", "vault_semantic_search", "vault_diff",
            "vault_tag", "vault_dedupe", "vault_retention", "vault_delete",
        ] {
            let response = cli.dispatch(
                command: verb,
                args: [
                    "id": item.id, "query": "timeout", "tags": "other",
                    "left": item.id, "right": item.id,
                ], harness: "MCP")
            XCTAssertFalse(response.ok, verb)
            XCTAssertFalse(response.toJSONString().contains("Payment"))
        }
        XCTAssertEqual(cli.vault.allEntries(), [item])
    }

    func testStatusCanVerifyVaultWithoutListingEntries() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        try insert(cli)
        let server = McpServer(dispatcher: cli)
        let output = try XCTUnwrap(
            server.handleLine(
                #"{"jsonrpc":"2.0","method":"tools/call","id":1,"params":{"name":"capture_status","arguments":{"scope":"vault"}}}"#
            ))
        XCTAssertTrue(output.contains("vaultIdentity"))
        XCTAssertTrue(output.contains("structuredContent"))
        XCTAssertFalse(output.contains("vaultCount"))
        XCTAssertFalse(output.contains("capture.png"))
        XCTAssertFalse(output.contains(root.path))
    }

    func testSchemaDescribesTypedVaultInputs() throws {
        let server = McpServer(dispatcher: try CommandDispatcher(vaultRoot: root))
        let list = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","method":"tools/list","id":1}"#))
        XCTAssertTrue(list.contains(#""type":"integer""#))
        XCTAssertTrue(list.contains(#""type":"array""#))
        XCTAssertTrue(list.contains(#""sources""#))
    }
}

extension VaultAgentTests {
    private struct Result: Decodable {
        struct Body: Decodable {
            struct Envelope: Decodable { let data: VaultBrief }
            let structuredContent: Envelope
        }
        let result: Body
    }

    func testMcpBriefIsTheReviewedPreviewAndCannotExpandScope() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let older = try insert(cli)
        let other = try insert(cli, text: "Personal capture")
        let grants = VaultGrantStore(rootDirectory: root)
        let approved = try grants.grant(entries: [older])
        let references = String(decoding: try JSONEncoder().encode(approved.sources), as: UTF8.self)
        let server = McpServer(dispatcher: cli)
        let request =
            #"{"jsonrpc":"2.0","method":"tools/call","id":1,"params":{"name":"vault_get","arguments":{"sources":\#(references)}}}"#
        let json = try XCTUnwrap(server.handleLine(request))
        let output = try JSONDecoder().decode(Result.self, from: Data(json.utf8))
        XCTAssertEqual(output.result.structuredContent.data, try VaultBrief.build(entries: [older]))
        for verb in ["vault_search", "vault_semantic_search", "vault_sessions", "vault_get", "ai_analyze"] {
            let result = cli.dispatch(
                command: verb, args: ["sources": references, "query": "timeout", "offline": "true"], harness: "MCP")
            XCTAssertTrue(result.ok, result.toJSONString())
            XCTAssertFalse(result.toJSONString().contains("example.org"))
            XCTAssertFalse(result.toJSONString().contains("Personal capture"))
            XCTAssertFalse(result.toJSONString().contains("path.png"))
            XCTAssertTrue(result.toJSONString().contains(older.id))
        }
        for verb in ["vault_delete", "vault_tag", "vault_retention", "vault_dedupe"] {
            XCTAssertFalse(
                cli.dispatch(command: verb, args: ["id": older.id, "apply": "true", "tags": "tag"], harness: "MCP").ok)
        }
        XCTAssertFalse(cli.dispatch(command: "vault_get", args: ["id": other.id], harness: "MCP").ok)
        XCTAssertFalse(cli.dispatch(command: "vault_get", args: ["id": older.id, "revision": "7"], harness: "MCP").ok)
        XCTAssertFalse(
            cli.dispatch(command: "ai_analyze", args: ["sources": references, "path": "/tmp/image.png"], harness: "MCP").ok)
        try grants.revoke()
        XCTAssertTrue(try XCTUnwrap(server.handleLine(request)).contains("VAULT_SELECTION_REQUIRED"))
    }

    func testSearchResultsHaveBoundedExcerptsMatchReasonsAndPaging() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let a = try insert(cli)
        let b = try insert(cli)
        _ = try VaultGrantStore(rootDirectory: root).grant(entries: [a, b])
        let search = cli.dispatch(
            command: "vault_search", args: ["query": "timeout", "limit": "1", "app": "Shop"], harness: "MCP")
        XCTAssertTrue(search.ok)
        XCTAssertTrue(search.toJSONString().contains("nextCursor"))
        XCTAssertTrue(search.toJSONString().contains("excerpt"))
        XCTAssertTrue(search.toJSONString().contains("reasons"))
        XCTAssertTrue(search.toJSONString().contains(a.id))
        XCTAssertFalse(search.toJSONString().contains(b.id))
        XCTAssertFalse(cli.dispatch(command: "vault_search", args: ["limit": "0"], harness: "MCP").ok)
        let next = cli.dispatch(command: "vault_search", args: ["limit": "1", "cursor": "1"], harness: "MCP")
        XCTAssertTrue(next.toJSONString().contains(b.id))
        XCTAssertFalse(next.toJSONString().contains(a.id))
    }
}

extension VaultAgentTests {
    func testAgentTagProposalNeedsReviewAndUsesTypedTags() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        try VaultGrantStore(rootDirectory: root).grant(entries: [item])
        let server = McpServer(dispatcher: cli)
        let req =
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"vault_tag","arguments":{"id":"\#(item.id)","revision":1,"tags":["checkout","bug"],"propose":true}}}"#
        let json = try XCTUnwrap(server.handleLine(req))
        XCTAssertTrue(json.contains("proposalId"))
        XCTAssertTrue(json.contains("pending"))
        XCTAssertEqual(cli.vault.entry(withId: item.id), item)
    }

    func testDedupeSkipsProtectedAndLinkedItems() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let image = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 24, height: 24, hex: "#101010"))
        for kind in ["linked", "tagged", "kept"] {
            let entry = try cli.vault.recordEntry(
                fileName: kind + ".png", mediaType: .image, width: 24, height: 24,
                byteCount: 35, appName: "PDF", ocrText: "",
                tags: kind == "tagged" ? ["save"] : [],
                imageForHash: image, isLinked: kind == "linked")
            if kind == "kept" { try cli.vault.updateDetails(id: entry.id, isKept: true) }
        }
        _ = cli.dispatch(command: "vault-dedupe", args: ["apply": "true"])
        XCTAssertEqual(cli.vault.allEntries().count, 3)
    }

    func testApprovedTextCannotBeReplacedByPassingAnAgentImagePath() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        try VaultGrantStore(rootDirectory: root).grant(entries: [item])
        let attempt = cli.dispatch(
            command: "ai-analyze", args: ["path": try XCTUnwrap(item.filePath), "offline": "true", "text": "test"],
            harness: "MCP")
        XCTAssertEqual(attempt.error?.code, "VAULT_REVIEW_REQUIRED")
    }

    func testStudioExportPreservesExistingCapture() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let image = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 24, height: 24, hex: "#101010"))
        let url = root.appendingPathComponent("already.png")
        let data = try XCTUnwrap(ImageStudioRenderer.encode(image, format: .png))
        try data.write(to: url)
        let result = cli.dispatch(command: "studio-export", args: ["path": url.path, "out": url.path])
        XCTAssertTrue(result.ok, result.toJSONString())
        XCTAssertEqual(try Data(contentsOf: url), data)
        XCTAssertNotEqual(cli.vault.allEntries().first?.filePath, url.path)
        XCTAssertFalse(cli.vault.allEntries().first?.ocrText.contains("Studio export") == true)
    }

    func testCliReturnsRevisionsAndRejectsStaleSemanticHitsAfterChanges() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli, text: "xylophones")
        let first = cli.dispatch(command: "vault-semantic-search", args: ["query": "xylophones"])
        XCTAssertTrue(first.toJSONString().contains(item.id))
        try cli.vault.updateDetails(id: item.id, ocrText: "apricots")
        let stale = cli.dispatch(command: "vault-semantic-search", args: ["query": "xylophones"])
        XCTAssertFalse(stale.toJSONString().contains(item.id))
        let current = cli.dispatch(command: "vault-semantic-search", args: ["query": "apricots"])
        XCTAssertTrue(current.toJSONString().contains(item.id))
    }
}

extension VaultAgentTests {
    func testScopedOfflineAnalysisPreservesEvidenceWithoutTriggeringCommands() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let entry = try insert(cli, text: "Upload timeout for user@example.org")
        let grant = try VaultGrantStore(rootDirectory: root).grant(entries: [entry])
        let sources = String(decoding: try JSONEncoder().encode(grant.sources), as: UTF8.self)
        let result = cli.dispatch(command: "ai_analyze", args: ["sources": sources, "mode": "bug-report"], harness: "MCP")
        XCTAssertTrue(result.toJSONString().contains("Upload timeout"))
        XCTAssertTrue(result.toJSONString().contains("Source 1"))
        XCTAssertTrue(result.toJSONString().contains(#""proposals":[]"#))
        XCTAssertFalse(result.toJSONString().contains("example.org"))
    }
}

extension VaultAgentTests {
    func testSuccessfulCLIUploadRecordsVerifiedReceiptAndInvalidatesGrant() throws {
        struct UploadFixture: HTTPTransport {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let url = try XCTUnwrap(request.url)
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                let body =
                    url.path.contains("/uploads")
                    ? "upload-reference" : #"{"newMediaItemResults":[{"mediaItem":{"id":"fixture"}}]}"#
                return (Data(body.utf8), response)
            }
        }
        let connections = ProviderConnectionStore(stateDirectory: root)
        let auth = OAuthPkceOrchestrator(
            secretStore: InMemorySecretStore(), connectionStore: connections,
            http: UploadFixture(), browserOpener: { _ in false })
        try auth.saveTokenBundle(OAuthTokenBundle(accessToken: "fixture"), for: .googlePhotos)
        let service = StorageUploadService(orchestrator: auth, stateDirectory: root, http: UploadFixture())
        let cli = try CommandDispatcher(vaultRoot: root, policy: McpPolicyConfig(allowUpload: true), uploadService: service)
        let file = try LocalVaultStore.saveUnique(Data("test".utf8), fileName: "test.png", in: root)
        let item = try cli.vault.recordEntry(
            fileName: file.lastPathComponent, filePath: file.path, mediaType: .image,
            width: 1, height: 1, byteCount: 4, appName: "Shop", ocrText: "checkout")
        let grants = VaultGrantStore(rootDirectory: root)
        try grants.grant(entries: [item])
        let request = ["id": item.id, "provider": StorageProviderId.googlePhotos.rawValue]
        XCTAssertFalse(cli.dispatch(command: "storage_upload", args: request, harness: "MCP").ok)
        let result = cli.dispatch(command: "storage-upload", args: request)
        XCTAssertTrue(result.ok, result.toJSONString())
        let updated = try XCTUnwrap(cli.vault.entry(withId: item.id))
        XCTAssertEqual(updated.uploadStatus, "Uploaded")
        XCTAssertEqual(updated.providerId, .googlePhotos)
        XCTAssertNil(updated.shareLink)
        XCTAssertNil(try grants.current())
    }

    func testAgentSettingsCannotReadOrChangeVaultRoot() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        var settings = cli.settingsStore.load()
        settings.localVaultPath = "/test/private-captures"
        try cli.settingsStore.save(settings)
        XCTAssertFalse(
            cli.dispatch(command: "settings_get", args: [:], harness: "MCP").toJSONString().contains("private-captures"))
        for key in ["localVaultPath", "local_vault_path"] {
            XCTAssertFalse(
                cli.dispatch(command: "settings_set", args: ["key": key, "value": "/example/other"], harness: "MCP").ok)
        }
        XCTAssertEqual(cli.settingsStore.load().localVaultPath, settings.localVaultPath)
    }

    func testCliEditsRejectStaleOrInvalidRevisions() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        for revision in ["2", "invalid"] {
            XCTAssertFalse(cli.dispatch(command: "vault-tag", args: ["id": item.id, "tags": "a", "revision": revision]).ok)
        }
        XCTAssertEqual(cli.vault.entry(withId: item.id), item)
    }
}

extension VaultAgentTests {
    func testRunningServerUsesProbeSchemaAndRefreshesOnApprovalAndRevocation() throws {
        struct Reply: Decodable {
            struct Result: Decodable {
                struct Tool: Decodable { let name: String }
                struct Envelope: Decodable {
                    struct Status: Decodable {
                        let vaultIdentity: String?
                        let access: String?
                        let sourceCount: Int?
                        let proposalId: UUID?
                        let status: String?
                    }
                    struct Failure: Decodable { let code: String }
                    let ok: Bool
                    let data: Status?
                    let error: Failure?
                }
                let protocolVersion: String?
                let tools: [Tool]?
                let structuredContent: Envelope?
            }
            let id: Int
            let result: Result
        }
        let cli = try CommandDispatcher(vaultRoot: root)
        let selected = try insert(cli)
        let unrelated = try insert(cli, text: "Personal capture")
        let grants = VaultGrantStore(rootDirectory: root)
        let queue = VaultProposalStore(rootDirectory: root)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        process.executableURL = products.appendingPathComponent("ferro-capture")
        process.arguments = ["mcp", "--vault-root", root.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { process.terminate() } }
        func request(_ line: String, id: Int) throws -> Reply.Result {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
            var bytes = Data()
            while bytes.last != 10 {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { throw CocoaError(.fileReadUnknown) }
                bytes.append(chunk)
            }
            let response = try JSONDecoder().decode(Reply.self, from: bytes)
            XCTAssertEqual(response.id, id)
            let text = String(decoding: bytes, as: UTF8.self)
            XCTAssertFalse(text.contains("Personal capture"))
            XCTAssertFalse(text.contains(unrelated.id))
            XCTAssertFalse(text.contains("example.org"))
            XCTAssertFalse(text.contains("path.png"))
            return response.result
        }
        let hello = try request(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}"#,
            id: 1)
        XCTAssertEqual(hello.protocolVersion, "2024-11-05")
        try input.fileHandleForWriting.write(
            contentsOf: Data((#"{"jsonrpc":"2.0","method":"notifications/initialized"}"# + "\n").utf8))
        let list = try request(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#, id: 2)
        let names = Set(try XCTUnwrap(list.tools).map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["vault_search", "vault_get"]))
        XCTAssertEqual(names.count, 45)
        let status =
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capture_status","arguments":{"scope":"vault"}}}"#
        let first = try XCTUnwrap(request(status, id: 3).structuredContent)
        XCTAssertTrue(first.ok)
        XCTAssertEqual(first.data?.vaultIdentity, grants.identity)
        XCTAssertEqual(first.data?.access, "none")
        XCTAssertEqual(first.data?.sourceCount, 0)
        try grants.grant(entries: [selected])
        let active = try XCTUnwrap(request(status, id: 3).structuredContent?.data)
        XCTAssertEqual(active.access, "selection")
        XCTAssertEqual(active.sourceCount, 1)
        let propose =
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"vault_tag","arguments":{"id":"\#(selected.id)","revision":1,"tags":["checkout"],"propose":true}}}"#
        let receipt = try XCTUnwrap(request(propose, id: 4).structuredContent?.data)
        let pending = try XCTUnwrap(queue.pending(catalog: cli.vault).first)
        XCTAssertEqual(receipt.proposalId, pending.id)
        XCTAssertEqual(receipt.status, "pending")
        XCTAssertEqual(cli.vault.entry(withId: selected.id), selected)
        try queue.approve(pending, catalog: cli.vault)
        let updated = try XCTUnwrap(cli.vault.entry(withId: selected.id))
        XCTAssertEqual(updated.tags, ["checkout"])
        XCTAssertEqual(try request(status, id: 3).structuredContent?.data?.access, "none")
        let search = #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"vault_search","arguments":{}}}"#
        XCTAssertEqual(try request(search, id: 5).structuredContent?.error?.code, "VAULT_SELECTION_REQUIRED")
        try grants.grant(entries: [updated])
        XCTAssertEqual(try request(search, id: 5).structuredContent?.ok, true)
        try grants.revoke()
        XCTAssertEqual(try request(search, id: 5).structuredContent?.error?.code, "VAULT_SELECTION_REQUIRED")
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}

extension VaultAgentTests {
    func testScopedDedupeOnlyComparesGrantedMembers() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let image = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 24, height: 24, hex: "#101010"))
        let entries = try (1...3).map { index in
            try cli.vault.recordEntry(
                fileName: "\(index).png", mediaType: .image, width: 24, height: 24,
                byteCount: 40, appName: "Draw", ocrText: "", imageForHash: image)
        }
        try VaultGrantStore(rootDirectory: root).grant(entries: Array(entries.prefix(2)))
        let result = cli.dispatch(command: "vault_dedupe", args: [:], harness: "MCP")
        XCTAssertTrue(result.ok)
        XCTAssertTrue(result.toJSONString().contains(entries[0].id))
        XCTAssertTrue(result.toJSONString().contains(entries[1].id))
        XCTAssertFalse(result.toJSONString().contains(entries[2].id))
    }

    func testScopedAnalysisRejectsUnsupportedModesAndMalformedRevisions() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        try VaultGrantStore(rootDirectory: root).grant(entries: [item])
        let server = McpServer(dispatcher: cli)
        let mode =
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ai_analyze","arguments":{"mode":"bogus","sources":[{"id":"\#(item.id)","revision":1}]}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleLine(mode)).contains("INVALID_VAULT_REQUEST"))
        let wrongType =
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"vault_tag","arguments":{"id":"\#(item.id)","revision":"1","tags":["shop"],"propose":"true"}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleLine(wrongType)).contains("-32602"))
        let extra =
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"vault_get","arguments":{"sources":[{"id":"\#(item.id)","revision":1,"extra":"unsupported"}]}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleLine(extra)).contains("-32602"))
    }
}

extension VaultAgentTests {
    func testWindowCaptureUsesMatchingOwnerAndPreservesExplicitOutput() throws {
        let windows = [
            WindowDescriptor(id: 1, ownerName: "FerroCapture", title: "Vault", x: 0, y: 0, width: 50, height: 50),
            WindowDescriptor(id: 2, ownerName: "Browser", title: "Checkout", x: 0, y: 0, width: 50, height: 50),
            WindowDescriptor(id: 3, ownerName: "Editor", title: "Source", x: 0, y: 0, width: 50, height: 50),
        ]
        let source = CliStillSource(mode: "window", windowID: 3, windows: windows)
        XCTAssertEqual(source.appName, "Editor")
        XCTAssertEqual(source.windowTitle, "Source")
        XCTAssertEqual(CliStillSource(mode: "window", windowID: nil, windows: windows).windowID, 2)
        XCTAssertTrue(CliStillSource(mode: "display", windowID: nil, windows: windows).windowTitle.isEmpty)
        let original = try LocalVaultStore.saveUnique(Data("original".utf8), fileName: "original.png", in: root)
        let image = try XCTUnwrap(ImageStudioRenderer.makeSolidTestImage(width: 24, height: 24, hex: "#101010"))
        let result = try source.finalize(image, output: original, directory: root, settings: AppSettings(), scale: 1)
        XCTAssertNotEqual(original.path, result.finalURL.path)
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: result.finalURL), result.data)
    }

    func testVideoOutputRejectsOverwritingAnExistingOriginal() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let file = try LocalVaultStore.saveUnique(Data("source".utf8), fileName: "source.mp4", in: root)
        XCTAssertThrowsError(try cli.videoOutput(explicit: file.path, name: "record", fileExtension: "mp4"))
        let first = try cli.videoOutput(explicit: nil, name: "record", fileExtension: "mp4")
        try Data("source".utf8).write(to: first)
        let another = try cli.videoOutput(explicit: nil, name: "record", fileExtension: "mp4")
        XCTAssertNotEqual(first, another)
    }
}

extension VaultAgentTests {
    func testMcpToolDiscoveryDescribesReviewAndPreviewBoundaries() throws {
        struct Listing: Decodable {
            struct Result: Decodable {
                struct Tool: Decodable {
                    struct Schema: Decodable {
                        struct Property: Decodable { let type: String }
                        let properties: [String: Property]
                        let required: [String]?
                    }
                    let name: String
                    let description: String
                    let inputSchema: Schema
                }
                let tools: [Tool]
            }
            let result: Result
        }
        let server = McpServer(dispatcher: try CommandDispatcher(vaultRoot: root))
        let line = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        let tools = try JSONDecoder().decode(Listing.self, from: Data(line.utf8)).result.tools
        for verb in ["vault_tag", "vault_delete"] {
            let schema = try XCTUnwrap(tools.first { $0.name == verb }?.inputSchema)
            XCTAssertTrue(Set(schema.required ?? []).isSuperset(of: ["propose", "revision", "id"]))
            XCTAssertEqual(schema.properties["propose"]?.type, "boolean")
        }
        for verb in ["vault_retention", "vault_dedupe"] {
            let tool = try XCTUnwrap(tools.first { $0.name == verb })
            XCTAssertNil(tool.inputSchema.properties["apply"])
            XCTAssertTrue(tool.description.contains("preview"))
        }
    }

    func testScopedSearchFindsTimedTranscriptAndRespectsMediaAndSessionFilters() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let clip = try cli.vault.recordEntry(
            fileName: "video.mp4", mediaType: .video, width: 48, height: 32,
            byteCount: 100, appName: "Recorder", ocrText: "")
        let cue = VaultTranscriptCue(startSec: 1.5, endSec: 2.5, text: "Timeout while loading")
        let source = try cli.vault.updateDetails(id: clip.id, sessionName: "Checkout", transcript: [cue], durationSec: 5)
        try VaultGrantStore(rootDirectory: root).grant(entries: [source])
        let search = cli.dispatch(
            command: "vault_search", args: ["query": "timeout", "type": "video", "session": "checkout"], harness: "MCP")
        XCTAssertTrue(search.toJSONString().contains("[1.5s] Timeout"))
        for args in [["type": "image"], ["session": "other"], ["app": "unrelated"]] {
            let other = cli.dispatch(command: "vault_search", args: args, harness: "MCP")
            XCTAssertFalse(other.toJSONString().contains(clip.id))
        }
    }
}

extension VaultAgentTests {
    /// The shared relay (`cli/mcp.ferro`) checks each type and then passes every value as text.
    func testCheckedRequestsCarrySourcesAndSuggestionsAsText() throws {
        let cli = try CommandDispatcher(vaultRoot: root)
        let item = try insert(cli)
        try VaultGrantStore(rootDirectory: root).grant(entries: [item])
        let server = McpServer(dispatcher: cli)
        func call(_ tool: String, _ arguments: [String: String]) throws -> String {
            let text = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
            return try XCTUnwrap(server.handleCheckedLine(
                #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(text)}}"#))
        }
        let brief = try call("vault_get", ["sources": #"[{"id":"\#(item.id)","revision":1}]"#])
        XCTAssertTrue(brief.contains("structuredContent"))
        XCTAssertTrue(brief.contains("Payment timeout"))
        let tag = try call("vault_tag", ["id": item.id, "revision": "1", "tags": "checkout,bug", "propose": "true"])
        XCTAssertTrue(tag.contains("proposalId"), tag)
        XCTAssertEqual(cli.vault.entry(withId: item.id), item)
        XCTAssertTrue(try call("vault_get", ["sources": "[]"]).contains("INVALID_VAULT_REQUEST"))
        let unchecked = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"vault_get","arguments":{"id":7}}}"#
        XCTAssertTrue(try XCTUnwrap(server.handleCheckedLine(unchecked)).contains("-32602"))
    }
}
