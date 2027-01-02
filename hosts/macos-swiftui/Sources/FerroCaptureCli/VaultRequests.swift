import FerroCaptureAcp
import FerroCaptureKit
import Foundation

private struct VaultStatus: Encodable {
    let vaultIdentity: String
    let access: String
    let sourceCount: Int
}

private struct VaultSearchHit: Encodable {
    let id: String
    let revision: Int
    let title: String
    let app: String
    let createdAt: String
    let mediaType: MediaType
    let reasons: [String]
    let excerpt: String
}

private struct VaultSearchPage: Encodable {
    let hits: [VaultSearchHit]
    let nextCursor: Int?
    let totalHits: Int
}

private struct ProposalReceipt: Encodable {
    let proposalId: UUID
    let status = "pending"
}

private struct VaultQuery {
    let query: String
    let app: String?
    let session: String?
    let provider: String?
    let type: String?
    let limit: Int
    let cursor: Int
    let relatedTerms: [String]

    init?(arguments: [String: String], semantic: Bool) {
        query = (arguments["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        app = arguments["app"]
        session = arguments["session"]
        provider = arguments["provider"]
        type = arguments["type"]
        guard !semantic || !query.isEmpty, query.utf8.count <= 512,
              let count = Int(arguments["limit"] ?? "20"), (1...100).contains(count),
              let start = Int(arguments["cursor"] ?? "0"), start >= 0,
              provider.map({ StorageProviderId(rawValue: $0) != nil }) ?? true,
              type.map({ MediaType(rawValue: $0) != nil }) ?? true else { return nil }
        limit = count
        cursor = start
        relatedTerms = semantic ? SemanticVaultIndex.expandConceptSynonyms(for: SemanticVaultIndex.tokenize(query)).expandedTerms : []
    }

    private func match(_ item: VaultExcerpt) -> VaultSearchHit? {
        guard app.map({ item.app.localizedCaseInsensitiveContains($0) }) ?? true,
              session.map({ item.session.localizedCaseInsensitiveContains($0) }) ?? true,
              provider.map({ $0 == item.provider.rawValue }) ?? true,
              type.map({ $0 == item.mediaType.rawValue }) ?? true else { return nil }
        let fields = [("title", item.title), ("app", item.app), ("session", item.session),
                      ("tags", item.tags), ("notes", item.notes), ("text", item.text)]
        let exact = fields.filter { $0.1.localizedCaseInsensitiveContains(query) }
        var reasons = exact.map { $0.0 }
        var evidence = item.text
        var term = query
        if query.isEmpty {
            reasons = ["selection"]
        } else if let hit = exact.first {
            evidence = hit.1
        } else {
            let words = Set(SemanticVaultIndex.tokenize(fields.map { $0.1 }.joined(separator: " ")))
            guard let related = relatedTerms.first(where: words.contains) else { return nil }
            term = related
            evidence = fields.first(where: { $0.1.localizedCaseInsensitiveContains(related) })?.1 ?? evidence
            reasons = ["related", related]
        }
        let start = evidence.range(of: term, options: .caseInsensitive)?.lowerBound ?? evidence.startIndex
        let offset = evidence.index(start, offsetBy: -65, limitedBy: evidence.startIndex) ?? evidence.startIndex
        return VaultSearchHit(id: item.id, revision: item.revision, title: item.title,
                              app: item.app, createdAt: item.createdAt, mediaType: item.mediaType,
                              reasons: reasons, excerpt: String(evidence[offset...].prefix(220)))
    }

    func search(_ entries: [VaultEntry]) -> VaultSearchPage {
        let hits = entries.compactMap { match(VaultExcerpt(entry: $0)) }
        let ranked = hits.filter { $0.reasons.first != "related" } + hits.filter { $0.reasons.first == "related" }
        let page = Array(ranked.dropFirst(cursor).prefix(limit))
        let next = cursor + page.count
        return VaultSearchPage(hits: page, nextCursor: next < ranked.count ? next : nil, totalHits: ranked.count)
    }
}

/// MCP reads are resolved against the current, reviewed selection. The interactive CLI
/// retains its full local catalog commands and opts in to brief retrieval with --sources.
extension CommandDispatcher {
    func vaultRequest(command: String, args: [String: String], mcp: Bool) -> CliEnvelope? {
        let grants = VaultGrantStore(rootDirectory: vault.rootDirectory)
        if (command == "status" || command == "capture-status") && args["scope"] == "vault" {
            do {
                let grant = try grants.current(catalog: vault)
                return .success(command: command, encodable: VaultStatus(
                    vaultIdentity: grants.identity, access: grant == nil ? "none" : "selection",
                    sourceCount: grant?.sources.count ?? 0
                ))
            } catch {
                return .failure(command: command, error: CliErrorDetail(code: "VAULT_GRANT_INVALID",
                    message: "Could not verify the Vault selection.", hint: "Revoke the previous grant in Vault and review a new selection."))
            }
        }
        let brief = args["sources"] != nil && (command == "vault-get" || command == "ai-analyze")
        let paged = ["vault-search", "vault-semantic-search"].contains(command)
            && (["app", "session", "cursor"].contains(where: { args[$0] != nil })
                || (command == "vault-semantic-search" && (args["provider"] != nil || args["type"] != nil)))
        let edit = command == "vault-tag" || command == "vault-delete"
        if edit, let raw = args["revision"], (Int(raw) ?? 0) < 1 {
            return .failure(command: command, error: CliErrorDetail(code: "INVALID_VAULT_REQUEST",
                message: "Expected a positive capture revision.", hint: "Use the revision returned by vault-search."))
        }
        let suggestion = edit && (mcp || args["propose"] != nil)
        let cliRead = brief || paged || suggestion || (command == "vault-search" && args["limit"] != nil)
            || (command == "vault-get" && args["revision"] != nil)
        let agentRead = mcp && command.hasPrefix("vault-")
        let review = CliEnvelope.failure(command: command, error: CliErrorDetail(
            code: "VAULT_REVIEW_REQUIRED", message: "This action needs review in Vault.",
            hint: "Open Vault to review protected items, approve changes or share original files."))
        if suggestion && (args["propose"] != "true" || args["apply"] != nil) { return review }
        if mcp {
            if ["storage-upload", "storage-retry-dlq"].contains(command) || referencesOriginal(args) { return review }
            if command == "replay-ask-ai" && (args["path"] ?? "").isEmpty { return review }
            if ["vault-dedupe", "vault-retention"].contains(command),
               let value = args["apply"], BooleanArgument.parse(value) != false { return review }
        }
        guard agentRead || cliRead else { return nil }
        let invalid = CliEnvelope.failure(command: command, error: CliErrorDetail(
            code: "INVALID_VAULT_REQUEST", message: "The Vault arguments are invalid.",
            hint: "Use one capture ID or a list of distinct ID and revision pairs. Limit pages to 1–100 results."))
        let missing = CliEnvelope.failure(command: command, error: CliErrorDetail(
            code: "VAULT_SELECTION_REQUIRED", message: "No current selection permits this request.",
            hint: "Review and share the selected capture versions in Vault, then search again."))
        do {
            let permitted: [VaultEntry]
            if mcp || suggestion {
                guard let grant = try grants.current(catalog: vault) else { return missing }
                permitted = try VaultBrief.resolve(sources: grant.sources, in: vault)
            } else {
                permitted = vault.allEntries()
            }
            if brief, let raw = args["sources"] {
                guard args["id"] == nil, args["revision"] == nil, args["text"] == nil, args["path"] == nil,
                      args["image"] == nil, raw.utf8.count <= 8192,
                      let refs = try? JSONDecoder().decode([VaultSourceRef].self, from: Data(raw.utf8)) else { return invalid }
                let entries = try VaultBrief.resolve(sources: refs, in: permitted)
                let preview = try VaultBrief.build(entries: entries)
                if command == "ai-analyze" {
                    guard ["bug-report", "stacktrace-pack"].contains(args["mode"] ?? "stacktrace-pack") else { return invalid }
                    return handleAiAnalyze(cmd: command, args: args, brief: preview)
                }
                return .success(command: command, encodable: preview)
            }
            switch command {
            case "vault-tag", "vault-delete":
                guard let id = args["id"], let revision = args["revision"].flatMap(Int.init),
                      let entry = permitted.first(where: { $0.id == id && $0.revision == revision }) else { return missing }
                let tags = args["tags"]?.components(separatedBy: ",") ?? []
                let proposal = try VaultProposalStore(rootDirectory: vault.rootDirectory).propose(
                    source: VaultSourceRef(entry), action: command == "vault-tag" ? .addTags : .trash,
                    tags: tags, catalog: vault)
                return .success(command: command, encodable: ProposalReceipt(proposalId: proposal.id))
            case "vault-search", "vault-semantic-search":
                guard args["image"] == nil,
                      let query = VaultQuery(arguments: args, semantic: command == "vault-semantic-search") else { return invalid }
                return .success(command: command, encodable: query.search(permitted))
            case "vault-get":
                guard let id = args["id"] else { return invalid }
                guard let item = permitted.first(where: { $0.id == id }),
                      args["revision"].map({ Int($0) == item.revision }) ?? true else { return missing }
                return .success(command: command, encodable: VaultExcerpt(entry: item))
            case "vault-diff":
                guard let left = permitted.first(where: { $0.id == args["left"] }),
                      let right = permitted.first(where: { $0.id == args["right"] }) else { return missing }
                return .success(command: command, encodable: VaultAnalyticsEngine.diff(
                    left: reviewedEntry(left), right: reviewedEntry(right)))
            case "vault-sessions":
                return .success(command: command, encodable: VaultAnalyticsEngine.groupSessions(entries: permitted.map(reviewedEntry)))
            case "vault-dedupe":
                return handleVaultDedupe(cmd: command, args: args, selection: Set(permitted.map(\.id)))
            case "vault-retention":
                return handleVaultRetention(cmd: command, args: args, selection: permitted.map(reviewedEntry))
            default:
                return invalid
            }
        } catch VaultBriefError.invalidSelection {
            return invalid
        } catch let error as VaultProposalError {
            return .failure(command: command, error: CliErrorDetail(code: "VAULT_PROPOSAL_DECLINED",
                message: error.localizedDescription, hint: "Review the selected capture and its pending requests in Vault."))
        } catch {
            return missing
        }
    }

    // The same file may be referenced by image, recording and comparison tools.
    // A grant permits only excerpts, never opening or overwriting a Vault original.
    private func referencesOriginal(_ args: [String: String]) -> Bool {
        let keys = ["path", "image", "baseline", "candidate", "left", "right", "out", "heatmap", "heatmap-out", "heatmap_out"]
        let paths = keys.compactMap { args[$0] } + (args["paths"]?.components(separatedBy: ",") ?? [])
        guard !paths.isEmpty else { return false }
        let root = vault.rootDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let requested = Set(paths.map {
            URL(fileURLWithPath: $0.trimmingCharacters(in: .whitespacesAndNewlines))
                .standardizedFileURL.resolvingSymlinksInPath().path
        })
        if requested.contains(where: { $0 == root || $0.hasPrefix(root + "/") }) { return true }
        return vault.allEntries().contains { entry in
            guard let path = entry.filePath else { return false }
            return requested.contains(URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path)
        }
    }

    private func reviewedEntry(_ source: VaultEntry) -> VaultEntry {
        let approved = VaultExcerpt(entry: source)
        return VaultEntry(id: source.id, fileName: approved.title.isEmpty ? "Capture" : approved.title,
                          mediaType: source.mediaType, width: source.width, height: source.height,
                          byteCount: source.byteCount, appName: approved.app, ocrText: approved.text,
                          providerId: source.providerId, uploadStatus: source.uploadStatus,
                          tags: approved.tags.isEmpty ? [] : [approved.tags],
                          createdAtISO: approved.createdAt, isKept: source.isKept,
                          sessionName: approved.session.isEmpty ? nil : approved.session, revision: source.revision,
                          isLinked: source.isLinked)
    }
}
