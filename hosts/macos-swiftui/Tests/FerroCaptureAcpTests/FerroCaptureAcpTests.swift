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

    func testOfflineOnlyGuardBlocksStreamingCliAndFallsBackLocally() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-offline-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sentinel = tmpDir.appendingPathComponent("cli-invoked")
        let fakeBin = tmpDir.appendingPathComponent("fake-claude")
        let script = "#!/bin/sh\necho invoked > \"\(sentinel.path)\"\necho '{\"type\":\"result\",\"result\":\"SHOULD_NOT_RUN\"}'\n"
        try script.write(to: fakeBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)

        let cliProvider = AcpProbedProvider(
            descriptor: AcpProviderDescriptor(
                id: "fake-claude",
                displayName: "Claude · Stream CLI",
                transport: .streamingCli,
                binary: "claude"
            ),
            isAvailable: true,
            resolvedPath: fakeBin.path
        )

        let response = await AiAssistService.runWithProvider(
            provider: cliProvider,
            prompt: "Summarize this capture",
            ocrContext: "token=sk-live-1234567890abcdef",
            allowProposals: true,
            offlineOnly: true
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path), "offlineOnly: true must never invoke CLI binary")
        XCTAssertTrue(response.usedOfflineFallback)
        XCTAssertEqual(response.transportUsed, .localDeterministic)
        XCTAssertFalse(response.visibleText.contains("sk-live-1234567890abcdef"))
        XCTAssertFalse(response.visibleText.contains("SHOULD_NOT_RUN"))
    }

    func testComposerPolicyFooterNoteAndOfflineLabels() {
        let cliProvider = AcpProbedProvider(
            descriptor: AcpProviderDescriptor(id: "claude-stream", displayName: "Claude · Stream CLI", transport: .streamingCli, binary: "claude"),
            isAvailable: true,
            resolvedPath: "/usr/local/bin/claude"
        )
        let ollamaProvider = AcpProbedProvider(
            descriptor: AcpProviderDescriptor(id: "ollama-vision", displayName: "Ollama (Local)", transport: .ollamaHttp, isOffline: true),
            isAvailable: true,
            resolvedPath: "http://127.0.0.1:11434",
            selectedModel: "llava:13b"
        )

        XCTAssertEqual(AiComposerPolicy.offlineStatusLabel(offlineOnly: true), "100% Offline")
        XCTAssertEqual(AiComposerPolicy.offlineStatusLabel(offlineOnly: false), "Live Local / CLI")
        XCTAssertEqual(AiComposerPolicy.footerNote(offlineOnly: true, provider: cliProvider), "0 bytes sent to cloud")
        XCTAssertEqual(AiComposerPolicy.footerNote(offlineOnly: false, provider: ollamaProvider), "0 bytes sent to cloud")
        XCTAssertEqual(AiComposerPolicy.footerNote(offlineOnly: false, provider: nil), "0 bytes sent to cloud")
        XCTAssertEqual(AiComposerPolicy.footerNote(offlineOnly: false, provider: cliProvider), "Streaming via Claude · Stream CLI")
    }

    func testProposalParserExtractsDemoSanitizeSopGuideAndPipeline() {
        let raw = """
        Analysis ready.
        FERRO_PROPOSAL:{"id":"p-san","kind":"demo_sanitize","title":"Demo Sanitizer","summary":"Replace detected PII","changes":["rya•••• -> alex@example.dev"]}
        FERRO_PROPOSAL:{"id":"p-sop","kind":"sop_guide","title":"5-Step SOP Guide","summary":"Export steps","changes":["Capture","Review","Export"]}
        FERRO_PROPOSAL:{"id":"p-pipe","kind":"pipeline","title":"Build Pipeline","summary":"Upload flow","changes":["Capture window","Redact secrets","Upload to OneDrive"]}
        FERRO_PROPOSAL:{"id":"p-san","kind":"demo_sanitize","title":"Duplicate","summary":"Should be deduped","changes":[]}
        """
        let extracted = ProposalParser.extract(from: raw, allowProposals: true)
        XCTAssertEqual(extracted.cleanedText, "Analysis ready.")
        XCTAssertEqual(extracted.proposals.map(\.kind), [.demoSanitize, .sopGuide, .pipeline])

        let afterDismiss = AiProposalState.dismiss(id: "p-sop", from: extracted.proposals)
        XCTAssertEqual(afterDismiss.map(\.id), ["p-san", "p-pipe"])

        let approved = AiProposalState.approve(
            id: "p-pipe",
            in: afterDismiss,
            sourceText: "Capture window, redact secrets, upload to OneDrive",
            existingShortcuts: ["⇧⌘1"]
        )
        XCTAssertEqual(approved.remaining.map(\.id), ["p-san"])
        XCTAssertEqual(approved.result?.kind, .pipeline)
        XCTAssertNotNil(approved.result?.generatedPipeline)
    }

    func testDemoSanitizerUsesRealPiiRegionsWithoutHardcodedMockNames() {
        XCTAssertTrue(DemoSanitizer.buildAnnotations(from: []).isEmpty)
        XCTAssertNil(DemoSanitizer.buildProposal(from: "Clean text with zero sensitive tokens."))

        let sample = "Contact ops@northfield.test with token sk-live-9876543210fedcba from 10.24.8.12"
        let scan = PiiScanner.scan(text: sample)
        XCTAssertGreaterThanOrEqual(scan.findings.count, 3)

        let regions = scan.findings.enumerated().map { idx, finding in
            DetectedPiiRegion(
                kind: finding.kind,
                x: 0.1 + Double(idx) * 0.1,
                y: 0.2 + Double(idx) * 0.1,
                width: 0.22,
                height: 0.06,
                maskedPreview: finding.maskedPreview
            )
        }
        let annotations = DemoSanitizer.buildAnnotations(from: regions)
        XCTAssertEqual(annotations.count, regions.count)
        for (ann, region) in zip(annotations, regions) {
            XCTAssertEqual(ann.kind, .demoSanitize)
            XCTAssertFalse(ann.text.isEmpty)
            XCTAssertFalse(ann.text.contains("Acme BioLabs Inc"))
            XCTAssertEqual(ann.x, max(0, region.x - 0.006), accuracy: 0.001)
            XCTAssertEqual(ann.y, max(0, region.y - 0.004), accuracy: 0.001)
        }

        let proposal = DemoSanitizer.buildProposal(from: sample)
        XCTAssertNotNil(proposal)
        XCTAssertEqual(proposal?.kind, .demoSanitize)
        XCTAssertEqual(proposal?.changes.count, scan.findings.count)
        XCTAssertFalse(proposal?.changes.joined(separator: "\n").contains("sk-live-9876543210fedcba") ?? false)
        XCTAssertFalse(proposal?.changes.joined(separator: "\n").contains("Acme BioLabs Inc") ?? false)
    }
}
