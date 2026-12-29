import XCTest
@testable import FerroCaptureAcp
@testable import FerroCaptureKit

final class FerroCaptureAcpTests: XCTestCase {

    func testCatalogContainsAll4Transports() {
        let providers = AcpCatalog.defaultProviders(searchPaths: [])
        let transports = Set(providers.map(\.transport))
        XCTAssertTrue(transports.contains(.ollamaHttp))
        XCTAssertTrue(transports.contains(.stdioAcp))
        XCTAssertTrue(transports.contains(.streamingCli))
        XCTAssertTrue(transports.contains(.localDeterministic))
    }

    func testProposalParserHonorsReadOnlyAndProposeModes() {
        let raw = """
        Found 1 secret and 2 customer identifiers.
        FERRO_PROPOSAL:{"id":"p1","kind":"demo_sanitize","title":"Demo Data Sanitizer","summary":"Swap 2 names and blur key","changes":["Acme -> Northwind","sk-live -> [blur]"]}
        Done.
        """
        let readOnly = ProposalParser.extract(from: raw, allowProposals: false)
        XCTAssertTrue(readOnly.proposals.isEmpty)
        XCTAssertFalse(readOnly.cleanedText.contains("FERRO_PROPOSAL:"))

        let propose = ProposalParser.extract(from: raw, allowProposals: true)
        XCTAssertEqual(propose.proposals.count, 1)
        XCTAssertEqual(propose.proposals.first?.kind, .demoSanitize)
        XCTAssertEqual(propose.proposals.first?.title, "Demo Data Sanitizer")
        XCTAssertEqual(propose.proposals.first?.changes.count, 2)
        XCTAssertFalse(propose.cleanedText.contains("FERRO_PROPOSAL:"))
    }

    func testOfflineDeterministicHelpers() {
        let stacktrace = "fatal error: token=sk-live-1234567890abcdef at main.swift:42"
        let pack = AiAssistService.buildStacktracePack(rawText: stacktrace, appName: "Xcode")
        XCTAssertFalse(pack.contains("sk-live-1234567890abcdef"))
        XCTAssertTrue(pack.contains("main.swift:42"))
        XCTAssertTrue(pack.contains("Xcode"))

        let bug = AiAssistService.buildBugReport(
            title: "Callback timeout",
            observedText: "error 500 email=ryan@example.dev",
            appName: "FerroCapture"
        )
        XCTAssertTrue(bug.contains("## Callback timeout"))
        XCTAssertFalse(bug.contains("ryan@example.dev"))
    }
}
