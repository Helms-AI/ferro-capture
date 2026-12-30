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

    func testProposalExecutorHandlesAllProposalKinds() {
        let sanitize = FerroCaptureProposal(
            id: "p-san",
            kind: .demoSanitize,
            title: "Demo Data Sanitizer",
            summary: "Mask token and swap email",
            changes: ["ryan@example.dev -> demo@northwind.test"]
        )
        let sanRes = ProposalExecutor.execute(sanitize, sourceText: "key=sk-live-1234567890abcdef email=ryan@example.dev")
        XCTAssertFalse(sanRes.suggestedAnnotations.isEmpty)
        XCTAssertFalse(sanRes.generatedMarkdown?.contains("sk-live-1234567890abcdef") ?? false)

        let sop = FerroCaptureProposal(
            id: "p-sop",
            kind: .sopGuide,
            title: "5-Step SOP Guide",
            summary: "Document OAuth flow",
            changes: ["Open Settings", "Click Sign In"]
        )
        let sopRes = ProposalExecutor.execute(sop, sourceText: "")
        XCTAssertTrue(sopRes.generatedMarkdown?.contains("5-Step SOP Guide") == true)
        XCTAssertTrue(sopRes.generatedMarkdown?.contains("Open Settings") == true)

        let annotate = FerroCaptureProposal(
            id: "p-ann",
            kind: .annotate,
            title: "Highlight CTA",
            summary: "Add step badge and arrow",
            changes: []
        )
        let annRes = ProposalExecutor.execute(annotate, sourceText: "")
        XCTAssertEqual(annRes.suggestedAnnotations.count, 2)

        let pipe = FerroCaptureProposal(
            id: "p-pipe",
            kind: .pipeline,
            title: "Build Pipeline",
            summary: "Capture window, redact secrets, upload to OneDrive",
            changes: ["Capture window", "redact secrets", "upload to OneDrive"]
        )
        let pipeRes = ProposalExecutor.execute(pipe, sourceText: "", existingShortcuts: ["⇧⌘1", "⇧⌘2"])
        let generated = pipeRes.generatedPipeline
        XCTAssertNotNil(generated)
        XCTAssertFalse(["⇧⌘1", "⇧⌘2"].contains(generated?.shortcut ?? ""))
    }

    func testPreferredOllamaModelSelectionAndDynamicDesignXRay() {
        XCTAssertNil(AcpCatalog.selectPreferredOllamaModel(from: []))
        let pickedVision = AcpCatalog.selectPreferredOllamaModel(from: ["llama3.2:latest", "llava:13b", "mistral:7b"])
        XCTAssertEqual(pickedVision, "llava:13b")
        let pickedFirst = AcpCatalog.selectPreferredOllamaModel(from: ["mistral:7b", "codellama:7b"])
        XCTAssertEqual(pickedFirst, "mistral:7b")

        let xray = AiAssistService.buildDesignXRay(width: 1920, height: 1080, hexSample: "#141923")
        XCTAssertTrue(xray.contains("1920×1080") || xray.contains("1920x1080") || xray.contains("1920"))
        XCTAssertTrue(xray.contains("#141923"))
    }
}
