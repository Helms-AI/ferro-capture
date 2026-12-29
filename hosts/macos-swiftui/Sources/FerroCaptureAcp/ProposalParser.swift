import Foundation

public enum FerroProposalKind: String, Codable, Sendable, Equatable {
    case demoSanitize = "demo_sanitize"
    case sopGuide = "sop_guide"
    case annotate = "annotate"
    case pipeline = "pipeline"
}

public struct FerroCaptureProposal: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let kind: FerroProposalKind
    public let title: String
    public let summary: String
    public let changes: [String]

    public init(id: String, kind: FerroProposalKind, title: String, summary: String, changes: [String]) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.changes = changes
    }
}

/// Extracts structured approval-gated `FERRO_PROPOSAL:{...}` directives from model output
/// without leaking directive JSON into user-facing prose.
public enum ProposalParser {
    public static let directivePrefix = "FERRO_PROPOSAL:"

    public struct ExtractionResult: Sendable, Equatable {
        public let cleanedText: String
        public let proposals: [FerroCaptureProposal]

        public init(cleanedText: String, proposals: [FerroCaptureProposal]) {
            self.cleanedText = cleanedText
            self.proposals = proposals
        }
    }

    public static func extract(from text: String, allowProposals: Bool) -> ExtractionResult {
        guard !text.isEmpty else {
            return ExtractionResult(cleanedText: "", proposals: [])
        }
        var visibleLines: [String] = []
        visibleLines.reserveCapacity(16)
        var proposals: [FerroCaptureProposal] = []
        var seenIds = Set<String>()
        let decoder = JSONDecoder()

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(directivePrefix) {
                if allowProposals {
                    let payload = trimmed.dropFirst(directivePrefix.count).trimmingCharacters(in: .whitespaces)
                    if let data = payload.data(using: .utf8),
                       let p = try? decoder.decode(FerroCaptureProposal.self, from: data),
                       seenIds.insert(p.id).inserted {
                        proposals.append(p)
                    }
                }
                continue
            }
            visibleLines.append(String(rawLine))
        }
        return ExtractionResult(
            cleanedText: visibleLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            proposals: proposals
        )
    }
}
