import FerroCaptureKit
import Foundation

// MARK: - Strict Codable Transport DTOs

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

private struct ClaudeStreamEvent: Decodable, Sendable {
    struct Delta: Decodable, Sendable {
        let type: String?
        let text: String?
    }
    struct EventPayload: Decodable, Sendable {
        let type: String?
        let delta: Delta?
    }
    struct MessageContent: Decodable, Sendable {
        let type: String?
        let text: String?
    }
    struct MessageBody: Decodable, Sendable {
        let content: [MessageContent]?
    }
    let type: String?
    let event: EventPayload?
    let message: MessageBody?
    let result: String?
}

private struct AcpJsonRpcRequest<P: Encodable & Sendable>: Encodable, Sendable {
    let jsonrpc: String = "2.0"
    let id: Int
    let method: String
    let params: P
}

private struct AcpInitializeParams: Encodable, Sendable {
    struct ClientCaps: Encodable, Sendable {}
    let protocolVersion: Int
    let clientCapabilities: ClientCaps
}

private struct AcpSessionNewParams: Encodable, Sendable {
    struct EmptyMcp: Encodable, Sendable {}
    let cwd: String
    let mcpServers: [EmptyMcp]
}

private struct AcpSessionPromptParams: Encodable, Sendable {
    struct PromptBlock: Encodable, Sendable {
        let type: String
        let text: String
    }
    let sessionId: String
    let prompt: [PromptBlock]
}

private struct AcpJsonRpcInbound: Decodable, Sendable {
    struct SessionResult: Decodable, Sendable {
        let sessionId: String?
    }
    struct UpdateBody: Decodable, Sendable {
        struct UpdateContent: Decodable, Sendable {
            let type: String?
            let text: String?
        }
        let sessionUpdate: String?
        let content: UpdateContent?
    }
    struct NotifyParams: Decodable, Sendable {
        let update: UpdateBody?
    }
    let id: Int?
    let method: String?
    let result: SessionResult?
    let params: NotifyParams?
}

public struct AiStreamResponse: Sendable, Equatable {
    public let visibleText: String
    public let proposals: [FerroCaptureProposal]
    public let usedOfflineFallback: Bool
    public let modelLabel: String
    public let transportUsed: AcpTransportKind

    public init(
        visibleText: String,
        proposals: [FerroCaptureProposal],
        usedOfflineFallback: Bool,
        modelLabel: String,
        transportUsed: AcpTransportKind = .localDeterministic
    ) {
        self.visibleText = visibleText
        self.proposals = proposals
        self.usedOfflineFallback = usedOfflineFallback
        self.modelLabel = modelLabel
        self.transportUsed = transportUsed
    }
}

public enum AiTransportError: LocalizedError, Sendable {
    case noOllamaModelInstalled
    case invalidEndpoint
    case nonOkStatus(Int)
    case missingBinary(String)
    case processFailed(Int32, String)
    case acpSessionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noOllamaModelInstalled: return "No local Ollama model is installed or reachable at 127.0.0.1:11434."
        case .invalidEndpoint: return "Invalid local Ollama endpoint URL."
        case .nonOkStatus(let code): return "Ollama returned HTTP \(code)."
        case .missingBinary(let name): return "Executable '\(name)' not found on PATH."
        case .processFailed(let code, let name): return "\(name) exited with status \(code)."
        case .acpSessionFailed(let msg): return "ACP session failed: \(msg)"
        }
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
                VectorAnnotation(kind: .blurRedact, x: 0.50, y: 0.39, width: 0.38, height: 0.09),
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
                    "Capture or open a recording with click telemetry.",
                    "Generate keyframes and inspect annotated steps.",
                    "Export Markdown SOP guide to clipboard or vault.",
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

/// Zero-dependency 4-transport AI assist service:
/// - `.ollamaHttp` (local Ollama vision/text, auto-probed model)
/// - `.stdioAcp` (JSON-RPC 2.0 `initialize` -> `session/new` -> `session/prompt`)
/// - `.streamingCli` (`claude -p --output-format stream-json --verbose` / `codex exec`)
/// - `.localDeterministic` (instant offline redacted helpers using real dimensions & OCR)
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
        let dimText = (width > 0 && height > 0) ? "\(width) × \(height) px" : "Not captured yet"
        let sampleText = hexSample.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorLine = sampleText.isEmpty ? "Sample a pixel with Ruler/Eyedropper" : "`\(sampleText)`"
        return """
        # Design & Accessibility X-Ray
        - Dimensions: \(dimText)
        - Sampled Accent/Surface: \(colorLine)
        - Checklist: Verify WCAG 2.1 AA >= 4.5:1 contrast, <= 2 badges/row, single primary CTA.
        """
    }

    // MARK: - Transport 1: Local Ollama HTTP (Auto-Probed Model + Vision)

    /// Streams tokens from local Ollama `/api/chat` (text or vision) without blocking the main actor.
    public static func streamOllamaChat(
        model: String? = nil,
        prompt: String,
        imageBase64s: [String]? = nil,
        systemPrompt: String? = nil,
        onChunk: @Sendable (String) -> Void
    ) async throws -> (text: String, modelUsed: String) {
        let resolvedModel: String
        if let explicit = model?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            resolvedModel = explicit
        } else {
            let installed = await AcpCatalog.probeOllamaModels()
            guard let picked = AcpCatalog.selectPreferredOllamaModel(from: installed) else {
                throw AiTransportError.noOllamaModelInstalled
            }
            resolvedModel = picked
        }

        guard let url = URL(string: "http://127.0.0.1:11434/api/chat") else {
            throw AiTransportError.invalidEndpoint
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
        req.httpBody = try JSONEncoder().encode(OllamaChatRequest(model: resolvedModel, stream: true, messages: messages))

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AiTransportError.invalidEndpoint
        }
        guard http.statusCode == 200 else {
            throw AiTransportError.nonOkStatus(http.statusCode)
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
        return (full, resolvedModel)
    }

    // MARK: - Transport 2: Streaming CLI (`claude` / `codex`, Zero Shell Interpolation)

    public static func runStreamingCli(
        binaryPath: String,
        binaryName: String,
        prompt: String,
        systemPrompt: String? = nil,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw AiTransportError.missingBinary(binaryName)
        }
        let combined = (systemPrompt?.isEmpty == false) ? "\(systemPrompt!)\n\n\(prompt)" : prompt
        let lowerName = binaryName.lowercased()
        let arguments: [String]
        let isClaudeJson: Bool
        if lowerName.contains("claude") {
            arguments = ["-p", "--output-format", "stream-json", "--verbose", combined]
            isClaudeJson = true
        } else {
            arguments = ["exec", combined]
            isClaudeJson = false
        }

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            let outPipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: binaryPath)
            proc.arguments = arguments
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = outPipe
            proc.standardError = FileHandle.nullDevice
            try proc.run()

            let decoder = JSONDecoder()
            var accumulated = ""
            var sawDelta = false

            let fh = outPipe.fileHandleForReading
            for try await line in fh.bytes.lines {
                if Task.isCancelled {
                    proc.terminate()
                    break
                }
                if isClaudeJson, let data = line.data(using: .utf8),
                   let evt = try? decoder.decode(ClaudeStreamEvent.self, from: data) {
                    if let delta = evt.event?.delta?.text, !delta.isEmpty {
                        sawDelta = true
                        accumulated += delta
                        onChunk(delta)
                    } else if evt.type == "assistant", let blocks = evt.message?.content {
                        let text = blocks.compactMap(\.text).joined()
                        if !text.isEmpty && !sawDelta {
                            accumulated += text
                            onChunk(text)
                        }
                    } else if evt.type == "result", let resultText = evt.result, !resultText.isEmpty, accumulated.isEmpty {
                        accumulated = resultText
                        onChunk(resultText)
                    }
                } else if !isClaudeJson {
                    let piece = line + "\n"
                    accumulated += piece
                    onChunk(piece)
                }
            }
            proc.waitUntilExit()
            if proc.terminationStatus != 0 && accumulated.isEmpty {
                throw AiTransportError.processFailed(proc.terminationStatus, binaryName)
            }
            return accumulated
        }.value
    }

    // MARK: - Transport 3: Stdio ACP JSON-RPC 2.0 (`initialize` -> `session/new` -> `session/prompt`)

    public static func runStdioAcp(
        binaryPath: String,
        binaryName: String,
        prompt: String,
        systemPrompt: String? = nil,
        cwd: String = FileManager.default.currentDirectoryPath,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw AiTransportError.missingBinary(binaryName)
        }
        let combined = (systemPrompt?.isEmpty == false) ? "\(systemPrompt!)\n\n\(prompt)" : prompt

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            let inPipe = Pipe()
            let outPipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: binaryPath)
            proc.arguments = []
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            defer {
                try? inPipe.fileHandleForWriting.close()
                if proc.isRunning { proc.terminate() }
            }

            let encoder = JSONEncoder()
            let decoder = JSONDecoder()

            func writeRequest<P: Encodable & Sendable>(_ req: AcpJsonRpcRequest<P>) throws {
                var data = try encoder.encode(req)
                data.append(0x0A)
                try inPipe.fileHandleForWriting.write(contentsOf: data)
            }

            try writeRequest(AcpJsonRpcRequest(
                id: 1,
                method: "initialize",
                params: AcpInitializeParams(protocolVersion: 1, clientCapabilities: .init())
            ))

            var sessionId: String?
            var accumulated = ""
            var didSendNewSession = false
            var didSendPrompt = false

            for try await line in outPipe.fileHandleForReading.bytes.lines {
                if Task.isCancelled {
                    proc.terminate()
                    break
                }
                guard let data = line.data(using: .utf8),
                      let msg = try? decoder.decode(AcpJsonRpcInbound.self, from: data) else {
                    continue
                }
                if msg.id == 1 && !didSendNewSession {
                    didSendNewSession = true
                    try writeRequest(AcpJsonRpcRequest(
                        id: 2,
                        method: "session/new",
                        params: AcpSessionNewParams(cwd: cwd, mcpServers: [])
                    ))
                } else if msg.id == 2 && !didSendPrompt {
                    guard let sid = msg.result?.sessionId, !sid.isEmpty else {
                        throw AiTransportError.acpSessionFailed("Missing sessionId in session/new response.")
                    }
                    sessionId = sid
                    didSendPrompt = true
                    try writeRequest(AcpJsonRpcRequest(
                        id: 3,
                        method: "session/prompt",
                        params: AcpSessionPromptParams(
                            sessionId: sid,
                            prompt: [.init(type: "text", text: combined)]
                        )
                    ))
                } else if msg.method == "session/update",
                          let update = msg.params?.update,
                          update.sessionUpdate == "agent_message_chunk" || update.sessionUpdate == nil,
                          let text = update.content?.text,
                          !text.isEmpty {
                    accumulated += text
                    onChunk(text)
                } else if msg.id == 3 {
                    break
                }
            }

            if sessionId == nil && accumulated.isEmpty {
                throw AiTransportError.acpSessionFailed("Server exited before creating a session.")
            }
            return accumulated
        }.value
    }

    // MARK: - Unified 4-Transport Dispatcher with Graceful Offline Fallback

    public static func runWithProvider(
        provider: AcpProbedProvider?,
        prompt: String,
        imageURL: URL? = nil,
        ocrContext: String = "",
        appName: String = "FerroCapture",
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        sampledHex: String = "",
        sopSteps: [String] = [],
        allowProposals: Bool = true,
        offlineOnly: Bool = false,
        onPartialVisibleText: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> AiStreamResponse {
        let pii = PiiScanner.scan(text: ocrContext.isEmpty ? prompt : ocrContext)
        let systemPrompt = allowProposals
            ? "You are FerroCapture's local assistant. Emit optional approval-gated actions on their own line starting with FERRO_PROPOSAL: followed by compact JSON matching {id,kind,title,summary,changes}. Allowed kinds: demo_sanitize, sop_guide, annotate, pipeline."
            : "You are FerroCapture's local read-only assistant. Never emit FERRO_PROPOSAL directives."
        let contextualPrompt = ocrContext.isEmpty
            ? prompt
            : "\(prompt)\n\nRedacted OCR context:\n\(pii.redactedText)"

        if let provider, provider.isAvailable {
            let transport = provider.descriptor.transport
            let canRun: Bool = {
                if !offlineOnly { return true }
                return transport == .ollamaHttp || transport == .localDeterministic
            }()

            if canRun && transport != .localDeterministic {
                final class StreamBuffer: @unchecked Sendable {
                    var text = ""
                }
                let buf = StreamBuffer()
                let emit: @Sendable (String) -> Void = { delta in
                    buf.text += delta
                    let extracted = ProposalParser.extract(from: buf.text, allowProposals: allowProposals)
                    onPartialVisibleText(extracted.cleanedText)
                }

                do {
                    switch transport {
                    case .ollamaHttp:
                        var images: [String]?
                        if let url = imageURL,
                           let data = try? Data(contentsOf: url),
                           !data.isEmpty,
                           data.count <= maxVisionImageBytes {
                            images = [data.base64EncodedString()]
                        }
                        let (raw, usedModel) = try await streamOllamaChat(
                            model: provider.selectedModel,
                            prompt: contextualPrompt,
                            imageBase64s: images,
                            systemPrompt: systemPrompt,
                            onChunk: emit
                        )
                        let parsed = ProposalParser.extract(from: raw, allowProposals: allowProposals)
                        return AiStreamResponse(
                            visibleText: parsed.cleanedText,
                            proposals: parsed.proposals,
                            usedOfflineFallback: false,
                            modelLabel: "Ollama · \(usedModel)",
                            transportUsed: .ollamaHttp
                        )

                    case .streamingCli:
                        guard let binPath = provider.resolvedPath, let binName = provider.descriptor.binary else {
                            throw AiTransportError.missingBinary(provider.descriptor.displayName)
                        }
                        let raw = try await runStreamingCli(
                            binaryPath: binPath,
                            binaryName: binName,
                            prompt: contextualPrompt,
                            systemPrompt: systemPrompt,
                            onChunk: emit
                        )
                        let parsed = ProposalParser.extract(from: raw, allowProposals: allowProposals)
                        return AiStreamResponse(
                            visibleText: parsed.cleanedText,
                            proposals: parsed.proposals,
                            usedOfflineFallback: false,
                            modelLabel: provider.descriptor.displayName,
                            transportUsed: .streamingCli
                        )

                    case .stdioAcp:
                        guard let binPath = provider.resolvedPath, let binName = provider.descriptor.binary else {
                            throw AiTransportError.missingBinary(provider.descriptor.displayName)
                        }
                        let raw = try await runStdioAcp(
                            binaryPath: binPath,
                            binaryName: binName,
                            prompt: contextualPrompt,
                            systemPrompt: systemPrompt,
                            onChunk: emit
                        )
                        let parsed = ProposalParser.extract(from: raw, allowProposals: allowProposals)
                        return AiStreamResponse(
                            visibleText: parsed.cleanedText,
                            proposals: parsed.proposals,
                            usedOfflineFallback: false,
                            modelLabel: provider.descriptor.displayName,
                            transportUsed: .stdioAcp
                        )

                    case .localDeterministic:
                        break
                    }
                } catch {
                    // Gracefully fall back to deterministic offline engine below.
                }
            }
        }

        return runLocalDeterministic(
            prompt: prompt,
            redactedContext: pii.redactedText,
            findingCount: pii.findings.count,
            appName: appName,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            sampledHex: sampledHex,
            sopSteps: sopSteps,
            allowProposals: allowProposals,
            onPartialVisibleText: onPartialVisibleText
        )
    }

    /// Backwards-compatible convenience entry point using Ollama when available, else local deterministic fallback.
    public static func runVisionOrTextWithFallback(
        prompt: String,
        model: String? = nil,
        imageURL: URL? = nil,
        ocrContext: String = "",
        appName: String = "FerroCapture",
        allowProposals: Bool = true,
        offlineOnly: Bool = false,
        onPartialVisibleText: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> AiStreamResponse {
        let provider: AcpProbedProvider?
        if offlineOnly {
            provider = nil
        } else {
            let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines)
            let selected = (trimmed?.isEmpty == false) ? trimmed : nil
            let desc = AcpProviderDescriptor(
                id: "ollama-vision",
                displayName: "Ollama (Local)",
                transport: .ollamaHttp,
                isOffline: true
            )
            provider = AcpProbedProvider(
                descriptor: desc,
                isAvailable: true,
                resolvedPath: "http://127.0.0.1:11434",
                availableModels: selected.map { [$0] } ?? [],
                selectedModel: selected
            )
        }
        return await runWithProvider(
            provider: provider,
            prompt: prompt,
            imageURL: imageURL,
            ocrContext: ocrContext,
            appName: appName,
            allowProposals: allowProposals,
            offlineOnly: offlineOnly,
            onPartialVisibleText: onPartialVisibleText
        )
    }

    // MARK: - Transport 4: Local Deterministic Offline Engine

    public static func runLocalDeterministic(
        prompt: String,
        redactedContext: String,
        findingCount: Int,
        appName: String = "FerroCapture",
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        sampledHex: String = "",
        sopSteps: [String] = [],
        allowProposals: Bool = true,
        onPartialVisibleText: @Sendable (String) -> Void = { _ in }
    ) -> AiStreamResponse {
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
            let steps = sopSteps.isEmpty
                ? [
                    "Capture the starting screen or window.",
                    "Record each interactive action keyframe.",
                    "Review PII redaction overlays before sharing.",
                    "Export Markdown SOP guide or upload to your target provider.",
                ]
                : sopSteps
            visible = "Prepared a \(steps.count)-step SOP guide from the active capture. Review and approve below to copy or save."
            if allowProposals {
                proposals.append(FerroCaptureProposal(
                    id: "prop-sop-guide",
                    kind: .sopGuide,
                    title: "\(steps.count)-Step SOP Guide",
                    summary: "Export redacted walkthrough markdown from capture telemetry",
                    changes: steps
                ))
            }
        } else if lower.contains("sanitize") || lower.contains("redact") || lower.contains("demo") {
            visible = "Scanned locally with PiiScanner (\(findingCount) finding(s)). Ready to apply Demo Data Sanitizer overlays."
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
            visible = buildBugReport(title: "Captured Issue", observedText: redactedContext, appName: appName)
        } else if lower.contains("x-ray") || lower.contains("xray") || lower.contains("design") {
            visible = buildDesignXRay(width: imageWidth, height: imageHeight, hexSample: sampledHex)
        } else {
            visible = buildStacktracePack(rawText: redactedContext, appName: appName)
        }

        onPartialVisibleText(visible)
        return AiStreamResponse(
            visibleText: visible,
            proposals: proposals,
            usedOfflineFallback: true,
            modelLabel: "Offline Vision & Regex",
            transportUsed: .localDeterministic
        )
    }
}
