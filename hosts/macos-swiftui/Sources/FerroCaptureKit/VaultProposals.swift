import Foundation

public struct VaultProposal: Codable, Sendable, Equatable, Identifiable {
    public enum Action: String, Codable, Sendable, CaseIterable { case addTags, trash }
    public let id: UUID
    public let source: VaultSourceRef
    public let action: Action
    public let tags: [String]
    fileprivate let grantID: UUID
}

public enum VaultProposalError: LocalizedError {
    case invalidTags, protected, conflict

    public var errorDescription: String? {
        switch self {
        case .invalidTags: return "Suggest 1–10 distinct tags, each at most 40 characters, without personal data."
        case .protected: return "Kept, linked and tagged captures are protected from agent cleanup."
        case .conflict: return "A different suggestion already awaits review for this capture."
        }
    }
}

/// One pending request per action and source in a grant. Only the app can approve.
/// Derive filenames from trusted grant references, never from a submitted proposal ID.
public struct VaultProposalStore: Sendable {
    private let root: URL
    private let grants: VaultGrantStore

    public init(rootDirectory: URL) {
        root = rootDirectory
        grants = VaultGrantStore(rootDirectory: rootDirectory)
    }

    private func file(_ grant: VaultGrant, _ source: VaultSourceRef, _ action: VaultProposal.Action) -> URL {
        let key = "\(grant.id.uuidString)-\(source.id)-\(action.rawValue)"
        return root.appendingPathComponent(".proposal-\(CaptureEngine.sha256Hex(of: Data(key.utf8))).json")
    }

    private func validate(_ proposal: VaultProposal, for grant: VaultGrant, catalog: LocalVaultStore) throws {
        guard proposal.grantID == grant.id, grant.sources.contains(proposal.source),
              let entry = catalog.entry(withId: proposal.source.id), entry.revision == proposal.source.revision else {
            throw VaultBriefError.staleSelection
        }
        switch proposal.action {
        case .addTags:
            let tags = proposal.tags
            guard (1...10).contains(tags.count), Set(tags.map { $0.lowercased() }).count == tags.count,
                  tags.allSatisfy({ tag in
                      (1...40).contains(tag.count) && tag.utf8.count <= 160 &&
                      tag == tag.trimmingCharacters(in: .whitespacesAndNewlines) &&
                      !tag.contains(",") && tag.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil &&
                      PiiScanner.scan(text: tag).redactedText == tag
                  }) else { throw VaultProposalError.invalidTags }
        case .trash:
            guard proposal.tags.isEmpty, !entry.isKept, !entry.isLinked, entry.tags.isEmpty else {
                throw VaultProposalError.protected
            }
        }
    }

    private func read(_ url: URL) throws -> VaultProposal {
        try JSONDecoder().decode(VaultProposal.self, from: Data(contentsOf: url))
    }

    public func propose(source: VaultSourceRef, action: VaultProposal.Action, tags: [String] = [],
                        catalog: LocalVaultStore) throws -> VaultProposal {
        guard let grant = try grants.current(catalog: catalog) else { throw VaultBriefError.staleSelection }
        let change = VaultProposal(id: UUID(), source: source, action: action, tags: tags, grantID: grant.id)
        try validate(change, for: grant, catalog: catalog)
        let url = file(grant, source, action)
        do {
            try JSONEncoder().encode(change).write(to: url, options: .withoutOverwriting)
            return change
        } catch CocoaError.fileWriteFileExists {
            let existing = try read(url)
            guard existing.grantID == grant.id, existing.source == source,
                  existing.action == action, existing.tags == tags else { throw VaultProposalError.conflict }
            return existing
        }
    }

    public func pending(catalog: LocalVaultStore) throws -> [VaultProposal] {
        guard let grant = try grants.current(catalog: catalog) else { return [] }
        var changes: [VaultProposal] = []
        for source in grant.sources {
            for action in VaultProposal.Action.allCases {
                let url = file(grant, source, action)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let change = try read(url)
                guard change.source == source, change.action == action else { throw VaultBriefError.staleSelection }
                try validate(change, for: grant, catalog: catalog)
                changes.append(change)
            }
        }
        return changes
    }

    private func reviewed(_ change: VaultProposal, catalog: LocalVaultStore) throws -> VaultGrant {
        guard let grant = try grants.current(catalog: catalog) else { throw VaultBriefError.staleSelection }
        try validate(change, for: grant, catalog: catalog)
        guard try read(file(grant, change.source, change.action)) == change else { throw VaultBriefError.staleSelection }
        return grant
    }

    public func approve(_ change: VaultProposal, catalog: LocalVaultStore) throws {
        let grant = try reviewed(change, catalog: catalog)
        let source = change.source
        switch change.action {
        case .addTags:
            try catalog.addTags(change.tags, toEntryId: source.id, expectedRevision: source.revision)
        case .trash:
            guard try catalog.removeEntry(withId: source.id, expectedRevision: source.revision)
            else { throw VaultBriefError.staleSelection }
        }
        // A changed source invalidates the whole grant, including any other requests.
        discard(grant)
    }

    public func reject(_ change: VaultProposal, catalog: LocalVaultStore) throws {
        let grant = try reviewed(change, catalog: catalog)
        try FileManager.default.removeItem(at: file(grant, change.source, change.action))
    }

    func discard(_ grant: VaultGrant) {
        for source in grant.sources.prefix(VaultBrief.maxSources) {
            for action in VaultProposal.Action.allCases {
                try? FileManager.default.removeItem(at: file(grant, source, action))
            }
        }
    }
}
