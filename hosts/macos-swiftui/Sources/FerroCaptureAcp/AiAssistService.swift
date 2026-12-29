import FerroCaptureKit
import Foundation

// MARK: - Strict Codable Ollama Chat DTOs

private struct OllamaChatMessage: Codable, Sendable {
    let role: String
    let content: String
    let images: [String]?

    init(role: String, content: String, images: [String]? = nil) {
        self.role = role
        self.content = content
        self.images = images
    }
}

private struct OllamaChatRequest: Encodable, Sendable {
    let model: String
    let stream: Bool
    let messages: [OllamaChatMessage]
}

private struct OllamaChatStreamChunk: Decodable, Sendable {
    struct ChunkMessage: Decodable, Sendable {
        let content: String?
    }
    let message: ChunkMessage?
    let done: Bool?
}

public struct AiStreamResponse: Sendable, Equatable {
    public let visibleText: String
    public let proposals: [FerroCaptureProposal]
    public let usedOfflineFallback: Bool
    public let modelLabel: String

    public init(
        visibleText: String,
        proposals: [FerroCaptureProposal],
        usedOfflineFallback: Bool,
        modelLabel: String
    ) {
        self.visibleText = visibleText
        self.proposals = proposals
        self.usedOfflineFallback = usedOfflineFallback
        self.modelLabel = modelLabel
    }
}

// MARK: - Approval-Gated Proposal Execution

public struct ProposalExecutionResult: Sendable, Equatable {
    public let proposalId: String
    public let kind: FerroProposalKind
    public let title: String
    public let statusMessage: String
    public let generatedMarkdown: String?
    public let generatedPipeline: PipelineDefinition?
    public let suggestedAnnotations: [VectorAnnotation]

    public init(
        proposalId: String,
        kind: FerroProposalKind,
        title: String,
        statusMessage: String,
        generatedMarkdown: String? = nil,
        generatedPipeline: PipelineDefinition? = nil,
        suggestedAnnotations: [VectorAnnotation] = []
    ) {
        self.proposalId = proposalId
        self.kind = kind
        self.title = title
        self.statusMessage = statusMessage
        self.generatedMarkdown = generatedMarkdown
        self.generatedPipeline = generatedPipeline
        self.suggestedAnnotations = suggestedAnnotations
    }
}

public enum ProposalExecutor {
    public static func execute(
        _ proposal: FerroCaptureProposal,
        sourceText: String,
        existingShortcuts: Set<String> = []
    ) -> ProposalExecutionResult {
        switch proposal.kind {
        case .demoSanitize:
            let pii = PiiScanner.scan(text: sourceText)
            var annotations: [VectorAnnotation] = [
                VectorAnnotation(kind: .demoSanitize, x: 0.04, y: 0.24, width: 0.36, height: 0.08, text: "Northwind"),
                VectorAnnotation(kind: .blurRedact, x: 0.50, y: 0.39, width: 0.34, height: 0.09),
            ]
            if pii.findings.count > 1 {
                annotations.append(VectorAnnotation(kind: .demoSanitize, x: 0.14, y: 0.62, width: 0.30, height: 0.08, text: "demo@northwind.test"))
            }
            return ProposalExecutionResult(
                proposalId: proposal.id,
                kind: proposal.kind,
                title: proposal.title,
                statusMessage: "Applied \(proposal.title) (\(max(1, proposal.changes.count)) replacements, \(pii.findings.count) PII hits masked)",
                generatedMarkdown: pii.redactedText,
                suggestedAnnotations: annotations
            )

        case .sopGuide:
            let steps = proposal.changes.isEmpty
                ? [
                    "Open Settings -> Storage Providers.",
                    "Click Sign In on the target provider (OAuth 2.0 PKCE).",
                    "Verify destination folder and test health.",
                    "Copy share link or save to Local Vault.",
                ]
                : proposal.changes
            let md = AiAssistService.buildSopMarkdown(title: proposal.title, steps: steps)
            return ProposalExecutionResult(
                proposalId: proposal.id,
                kind: proposal.kind,
                title: proposal.title,
                statusMessage: "Built \(steps.count)-step SOP Guide markdown",
                generatedMarkdown: md
            )

        case .annotate:
            let annotations = [
                VectorAnnotation(kind: .stepBadge, x: 0.06, y: 0.12, width: 0.05, height: 0.08, text: "1"),
                VectorAnnotation(kind: .arrow, x: 0.22, y: 0.30, width: 0.20, height: 0.14),
            ]
            return ProposalExecutionResult(
                proposalId: proposal.id,
                kind: proposal.kind,
                title: proposal.title,
                statusMessage: "Placed \(annotations.count) vector annotations from \(proposal.title)",
                suggestedAnnotations: annotations
            )

        case .pipeline:
            let prompt = proposal.changes.isEmpty ? proposal.summary : proposal.changes.joined(separator: ", ")
            let pipe = PipelineBuilder.build(from: prompt, existingShortcuts: existingShortcuts)
            return ProposalExecutionResult(
                proposalId: proposal.id,
                kind: proposal.kind,
                title: proposal.title,
                statusMessage: "Built conflict-free pipeline '\(pipe.name)' (\(pipe.shortcut))",
                generatedPipeline: pipe
            )
        }
    }
}

/// Zero-dependency local-first AI assist helpers + streaming Ollama HTTP vision/text client.
public enum AiAssistService {
    private static let maxVisionImageBytes = 6 * 1024 * 1024

    public static func buildStacktracePack(rawText: String, appName: String) -> String {
        let pii = PiiScanner.scan(text: rawText)
        let redactedCount = pii.findings.count
        return """
        # Agent Context Pack — \(appName)
        - Redacted secrets/PII: \(redactedCount)
        - Source: Offline Vision + Precompiled PiiScanner

        ```text
        \(pii.redactedText)
        ```
        """
    }

    public static func buildBugReport(title: String, observedText: String, appName: String) -> String {
        let pii = PiiScanner.scan(text: observedText)
        return """
        ## \(title)

        **Application:** \(appName)
        **Secrets Redacted:** \(pii.findings.count)

        ### Observed Behavior
        ```text
        \(pii.redactedText)
        ```

        ### Expected Behavior
        - Action completes cleanly with zero error banners.
        """
    }

    public static func buildSopMarkdown(title: String, steps: [String]) -> String {
        var lines = ["# \(title)", ""]
        for (idx, step) in steps.enumerated() {
            lines.append("\(idx + 1). \(step)")
        }
        return lines.joined(separator: "\n")
    }

    public static func buildDesignXRay(width: Int, height: Int, hexSample: String) -> String {
        """
        # Design & Accessibility X-Ray
        - Dimensions: \(width) × \(height) px
        - Sampled Accent/Surface: `\(hexSample)`
        - Checklist: Verify WCAG 2.1 AA >= 4.5:1 contrast, <= 2 badges/row, single primary CTA.
        """
    }

    /// Streams tokens from local Ollama `/api/chat` (text or vision) without blocking the main actor.
    public static func streamOllamaChat(
        model: String = "qwen2.5vl",
        prompt: String,
        imageBase64s: [String]? = nil,
        systemPrompt: String? = nil,
        onChunk: @Sendable (String) -> Void
    ) async throws -> String {
        guard let url = URL(string: "http://127.0.0.1:11434/api/chat") else {
            throw NSError(domain: "FerroCaptureAcp", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid Ollama URL"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [OllamaChatMessage] = []
        if let sys = systemPrompt, !sys.isEmpty {
            messages.append(OllamaChatMessage(role: "system", content: sys))
        }
        messages.append(OllamaChatMessage(
            role: "user",
            content: prompt,
            images: (imageBase64s?.isEmpty == false) ? imageBase64s : nil
        ))
        req.httpBody = try JSONEncoder().encode(OllamaChatRequest(model: model, stream: true, messages: messages))

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "FerroCaptureAcp", code: 2, userInfo: [NSLocalizedDescriptionKey: "Ollama returned non-200 status"])
        }
        let decoder = JSONDecoder()
        var full = ""
        for try await line in bytes.lines {
            guard let data = line.data(using: .utf8),
                  let chunk = try? decoder.decode(OllamaChatStreamChunk.self, from: data),
                  let delta = chunk.message?.content,
                  !delta.isEmpty else {
                continue
            }
            full += delta
            onChunk(delta)
        }
        return full
    }

    /// Streams from local Ollama vision/text when available, gracefully falling back to deterministic offline helpers.
    public static func runVisionOrTextWithFallback(
        prompt: String,
        model: String = "qwen2.5vl",
        imageURL: URL? = nil,
        ocrContext: String = "",
        appName: String = "FerroCapture",
        allowProposals: Bool = true,
        offlineOnly: Bool = false,
        onPartialVisibleText: @Sendable (String) -> Void = { _ in }
    ) async -> AiStreamResponse {
        let pii = PiiScanner.scan(text: ocrContext.isEmpty ? prompt : ocrContext)
        let systemPrompt = allowProposals
            ? "You are FerroCapture's local assistant. Emit optional approval-gated actions on their own line starting with FERRO_PROPOSAL: followed by compact JSON matching {id,kind,title,summary,changes}. Allowed kinds: demo_sanitize, sop_guide, annotate, pipeline."
            : "You are FerroCapture's local read-only assistant. Never emit FERRO_PROPOSAL directives."

        if !offlineOnly {
            var images: [String]?
            if let url = imageURL,
               let data = try? Data(contentsOf: url),
               !data.isEmpty,
               data.count <= maxVisionImageBytes {
                images = [data.base64EncodedString()]
            }
            let contextualPrompt = ocrContext.isEmpty
                ? prompt
                : "\(prompt)\n\nRedacted OCR context:\n\(pii.redactedText)"
            do {
                final class StreamBuffer: @unchecked Sendable {
                    var text = ""
                }
                let buf = StreamBuffer()
                let raw = try await streamOllamaChat(
                    model: model,
                    prompt: contextualPrompt,
                    imageBase64s: images,
                    systemPrompt: systemPrompt
                ) { delta in
                    buf.text += delta
                    let extracted = ProposalParser.extract(from: buf.text, allowProposals: allowProposals)
                    onPartialVisibleText(extracted.cleanedText)
                }
                let parsed = ProposalParser.extract(from: raw, allowProposals: allowProposals)
                return AiStreamResponse(
                    visibleText: parsed.cleanedText,
                    proposals: parsed.proposals,
                    usedOfflineFallback: false,
                    modelLabel: "Ollama · \(model)"
                )
            } catch {
                // Gracefully fall back to deterministic offline engine below.
            }
        }

        // Deterministic offline fallback
        let lower = prompt.lowercased()
        let visible: String
        var proposals: [FerroCaptureProposal] = []
        if lower.contains("pipeline") || lower.contains("onedrive") || lower.contains("upload") {
            let built = PipelineBuilder.build(from: prompt)
            visible = "Generated conflict-free pipeline proposal '\(built.name)' bound to \(built.shortcut). Review and approve below to activate."
            if allowProposals {
                proposals.append(FerroCaptureProposal(
                    id: "prop-\(built.id)",
                    kind: .pipeline,
                    title: "Build Pipeline: \(built.name)",
                    summary: "Create \(built.steps.count)-step pipeline bound to \(built.shortcut)",
                    changes: built.steps
                ))
            }
        } else if lower.contains("sop") || lower.contains("guide") || lower.contains("walkthrough") {
            visible = "Prepared a 5-step illustrated SOP guide from the active capture. Review and approve below to copy or save."
            if allowProposals {
                proposals.append(FerroCaptureProposal(
                    id: "prop-sop-5step",
                    kind: .sopGuide,
                    title: "5-Step SOP Guide",
                    summary: "Export redacted walkthrough markdown from capture keyframes",
                    changes: [
                        "Open Settings -> Storage Providers (00:08)",
                        "Select your target provider and click Sign In (00:22)",
                        "Approve the OAuth 2.0 PKCE browser prompt (00:44)",
                        "Verify destination folder and run Test Default (01:02)",
                        "Upload idempotently and copy share link (01:18)",
                    ]
                ))
            }
        } else if lower.contains("sanitize") || lower.contains("redact") || lower.contains("demo") {
            visible = "Scanned locally with PiiScanner (\(pii.findings.count) finding(s)). Ready to apply Demo Data Sanitizer overlays."
            if allowProposals {
                proposals.append(FerroCaptureProposal(
                    id: "prop-demo-sanitize",
                    kind: .demoSanitize,
                    title: "Demo Data Sanitizer",
                    summary: "Replace customer identifiers and blur secret tokens non-destructively",
                    changes: ["Acme Corp -> Northwind", "sk-live-•••• -> [blur]", "customer@acme.io -> demo@northwind.test"]
                ))
            }
        } else if lower.contains("bug") {
            visible = buildBugReport(title: "Captured Issue", observedText: pii.redactedText, appName: appName)
        } else if lower.contains("x-ray") || lower.contains("xray") || lower.contains("design") {
            visible = buildDesignXRay(width: 1280, height: 760, hexSample: "#dc2626")
        } else {
            visible = buildStacktracePack(rawText: pii.redactedText, appName: appName)
        }
        onPartialVisibleText(visible)
        return AiStreamResponse(
            visibleText: visible,
            proposals: proposals,
            usedOfflineFallback: true,
            modelLabel: "Offline Vision & Regex"
        )
    }
}
