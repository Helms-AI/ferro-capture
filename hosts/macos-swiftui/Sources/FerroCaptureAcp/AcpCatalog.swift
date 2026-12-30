import Foundation

public enum AcpTransportKind: String, Codable, Sendable, Equatable, Hashable {
    case ollamaHttp = "ollama_http"
    case stdioAcp = "stdio_acp"
    case streamingCli = "streaming_cli"
    case localDeterministic = "local_deterministic"

    public var displayTag: String {
        switch self {
        case .ollamaHttp: return "Ollama"
        case .stdioAcp: return "ACP"
        case .streamingCli: return "Stream"
        case .localDeterministic: return "Local"
        }
    }
}

public struct AcpProviderDescriptor: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let displayName: String
    public let transport: AcpTransportKind
    public let binary: String?
    public let modelHint: String?
    public let isOffline: Bool

    public init(
        id: String,
        displayName: String,
        transport: AcpTransportKind,
        binary: String? = nil,
        modelHint: String? = nil,
        isOffline: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.transport = transport
        self.binary = binary
        self.modelHint = modelHint
        self.isOffline = isOffline
    }
}

public struct AcpProbedProvider: Sendable, Identifiable, Equatable {
    public var id: String { descriptor.id }
    public let descriptor: AcpProviderDescriptor
    public let isAvailable: Bool
    public let resolvedPath: String?
    public let availableModels: [String]
    public let selectedModel: String?

    public init(
        descriptor: AcpProviderDescriptor,
        isAvailable: Bool,
        resolvedPath: String? = nil,
        availableModels: [String] = [],
        selectedModel: String? = nil
    ) {
        self.descriptor = descriptor
        self.isAvailable = isAvailable
        self.resolvedPath = resolvedPath
        self.availableModels = availableModels
        self.selectedModel = selectedModel
    }

    public var effectiveDisplayName: String {
        if descriptor.transport == .ollamaHttp, let model = selectedModel, !model.isEmpty {
            return "Ollama · \(model) (Local)"
        }
        return descriptor.displayName
    }
}

public enum AcpCatalog {
    public static func defaultProviders(searchPaths: [String]? = nil) -> [AcpProviderDescriptor] {
        _ = searchPaths
        return [
            AcpProviderDescriptor(
                id: "ollama-vision",
                displayName: "Ollama (Local)",
                transport: .ollamaHttp,
                modelHint: nil,
                isOffline: true
            ),
            AcpProviderDescriptor(
                id: "claude-code-acp",
                displayName: "Claude Code · ACP",
                transport: .stdioAcp,
                binary: "claude-code-acp"
            ),
            AcpProviderDescriptor(
                id: "codex-acp",
                displayName: "Codex · ACP",
                transport: .stdioAcp,
                binary: "codex-acp"
            ),
            AcpProviderDescriptor(
                id: "claude-stream",
                displayName: "Claude · Stream CLI",
                transport: .streamingCli,
                binary: "claude"
            ),
            AcpProviderDescriptor(
                id: "codex-stream",
                displayName: "Codex · Stream CLI",
                transport: .streamingCli,
                binary: "codex"
            ),
            AcpProviderDescriptor(
                id: "offline-vision",
                displayName: "Offline Vision & Regex",
                transport: .localDeterministic,
                isOffline: true
            ),
        ]
    }

    public static func probeAllConcurrently(searchPaths: [String]? = nil) async -> [AcpProbedProvider] {
        let paths = searchPaths ?? defaultSearchPaths()
        let descriptors = defaultProviders(searchPaths: paths)
        return await withTaskGroup(of: (Int, AcpProbedProvider).self) { group in
            for (idx, desc) in descriptors.enumerated() {
                group.addTask {
                    if desc.transport == .localDeterministic {
                        return (idx, AcpProbedProvider(descriptor: desc, isAvailable: true, resolvedPath: "builtin"))
                    }
                    if desc.transport == .ollamaHttp {
                        let models = await probeOllamaModels()
                        let preferred = selectPreferredOllamaModel(from: models)
                        let ok = !models.isEmpty
                        return (idx, AcpProbedProvider(
                            descriptor: desc,
                            isAvailable: ok,
                            resolvedPath: ok ? "http://127.0.0.1:11434" : nil,
                            availableModels: models,
                            selectedModel: preferred
                        ))
                    }
                    if let bin = desc.binary, let resolved = resolveExecutable(named: bin, in: paths) {
                        return (idx, AcpProbedProvider(descriptor: desc, isAvailable: true, resolvedPath: resolved))
                    }
                    return (idx, AcpProbedProvider(descriptor: desc, isAvailable: false, resolvedPath: nil))
                }
            }
            var out = Array<AcpProbedProvider?>(repeating: nil, count: descriptors.count)
            for await (idx, probed) in group {
                out[idx] = probed
            }
            return out.compactMap { $0 }
        }
    }

    /// Picks the best vision-capable local Ollama model if present, else the first installed model.
    public static func selectPreferredOllamaModel(from models: [String]) -> String? {
        guard !models.isEmpty else { return nil }
        let visionHints = ["vl", "vision", "llava", "minicpm", "gemma3"]
        for hint in visionHints {
            if let match = models.first(where: { $0.lowercased().contains(hint) }) {
                return match
            }
        }
        return models.first
    }

    private static func defaultSearchPaths() -> [String] {
        let env = ProcessInfo.processInfo.environment["PATH"] ?? ""
        var list = env.split(separator: ":").map(String.init)
        list.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"])
        return list
    }

    private static func resolveExecutable(named name: String, in paths: [String]) -> String? {
        let fm = FileManager.default
        for dir in paths {
            let full = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: full) { return full }
        }
        return nil
    }

    /// Queries local Ollama `/api/tags` and returns installed model names (empty if unreachable).
    public static func probeOllamaModels() async -> [String] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.75
        struct TagsResponse: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
            return decoded.models.map(\.name)
        } catch {
            return []
        }
    }
}
