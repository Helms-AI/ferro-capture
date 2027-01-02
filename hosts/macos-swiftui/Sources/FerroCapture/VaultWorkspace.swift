import AppKit
import FerroCaptureAcp
import FerroCaptureKit
import Observation

enum VaultKind: String, CaseIterable, Codable {
    case all = "All captures", kept = "Kept", images = "Images", videos = "Recordings", gifs = "GIFs", text = "Text captures"
    func accepts(_ e: VaultEntry) -> Bool {
        switch self {
        case .all: true
        case .kept: e.isKept
        case .images: e.mediaType == .image
        case .videos: e.mediaType == .video
        case .gifs: e.mediaType == .gif
        case .text: e.mediaType == .ocr
        }
    }
}

enum VaultAge: String, CaseIterable, Codable {
    case all = "Any time", today = "Today", week = "Past week", month = "Past 30 days"
    func includes(_ date: Date, now: Date) -> Bool {
        switch self {
        case .all: true
        case .today: Calendar.current.isDate(date, inSameDayAs: now)
        case .week, .month: date >= now.addingTimeInterval(self == .week ? -604800 : -2592000)
        }
    }
}

struct VaultFilter: Codable, Equatable, Sendable {
    var kind = VaultKind.all
    var query = ""
    var provider: StorageProviderId?
    var uploaded: Bool?
    var app: String?
    var age = VaultAge.all
    var session: String?
    var tag: String?
    var useRelated = false
    var similarID: String?
    var oldestFirst = false
}

struct SavedVaultView: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let filter: VaultFilter
}

struct VaultHit: Identifiable, Sendable {
    let entry: VaultEntry
    let reason: String
    var second: Double?
    var id: String { entry.id }
}

enum VaultPanel: String, CaseIterable {
    case inspect = "Inspect", ask = "Ask AI", brief = "Agent brief"
}

@MainActor @Observable
final class VaultWorkspace {
    var filter = VaultFilter()
    var results: [VaultHit] = []
    var selected: [String] = []
    var panel = VaultPanel.inspect
    var grid = false
    var isSearching = false
    var message = ""
    var showMetadata = false
    var saved: [SavedVaultView] = []
    var activeSession = ""
    var grant: VaultGrant?
    var pendingCount = 0
    var catalogVersion: Int64?
    var scrollID: String?
    var showFullPreview = false
    var indexing = false
    var sessions: [CaptureSessionGroup] = []
    var processing: Set<String> = []

    func select(_ id: String) {
        selected = [id]
        panel = .inspect
        message = ""
    }

    func toggle(_ id: String) {
        if selected.contains(id) { selected.removeAll { $0 == id } }
        else { selected.append(id) }
        panel = .inspect
        message = ""
    }

    func moveSource(_ id: String, by delta: Int) {
        guard let index = selected.firstIndex(of: id), selected.indices.contains(index + delta) else { return }
        selected.swapAt(index, index + delta)
    }

    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selected.last } ?? (offset < 0 ? results.count : -1)
        let id = results[min(results.count - 1, max(0, current + offset))].id
        select(id)
        scrollID = id
    }

    func saveViews(in root: URL, views: [SavedVaultView]) {
        do {
            try JSONEncoder().encode(views).write(to: root.appendingPathComponent("vault-views.json"), options: .atomic)
            saved = views
        } catch { message = error.localizedDescription }
    }

    func loadViews(in root: URL) {
        let path = root.appendingPathComponent("vault-views.json")
        saved = (try? JSONDecoder().decode([SavedVaultView].self, from: Data(contentsOf: path))) ?? []
        grant = try? VaultGrantStore(rootDirectory: root).current()
    }
}

extension VaultEntry {
    var vaultDate: Date { (try? Date(createdAtISO, strategy: .iso8601)) ?? .distantPast }
    var availableURL: URL? {
        guard let filePath, FileManager.default.fileExists(atPath: filePath) else { return nil }
        return URL(fileURLWithPath: filePath)
    }
    var friendlyTitle: String {
        if let displayTitle, !displayTitle.isEmpty { return displayTitle }
        if mediaType != .video,
           let first = ocrText.prefix(180).split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
           first.count > 3, first.count <= 90 { return first }
        let label: String = switch mediaType {
        case .image: "Screenshot"
        case .video: "Recording"
        case .gif: "GIF"
        case .ocr: "Text capture"
        }
        return "\(label) · \(appName)"
    }
    var evidence: String {
        ([ocrText] + transcript.map { "\(VaultSearch.time($0.startSec))  \($0.text)" } + [notes])
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum VaultSearch {
    static func time(_ second: Double) -> String {
        let s = Int(min(86_400_000, max(0, second)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private static func snippet(_ text: String, matching query: String) -> String? {
        guard let match = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let start = text.index(match.lowerBound, offsetBy: -35, limitedBy: text.startIndex) ?? text.startIndex
        return (start == text.startIndex ? "" : "…") + text[start...].prefix(135).replacingOccurrences(of: "\n", with: " ")
    }

    private static func hit(_ entry: VaultEntry, query: String) -> VaultHit? {
        guard !query.isEmpty else { return VaultHit(entry: entry, reason: "") }
        for cue in entry.transcript {
            if let part = snippet(cue.text, matching: query) {
                return VaultHit(entry: entry, reason: "\(time(cue.startSec)) · \(part)", second: cue.startSec)
            }
        }
        let fields = [("Text", entry.ocrText), ("Notes", entry.notes), ("Title", entry.title), ("App", entry.appName),
                      ("Tag", entry.tags.joined(separator: " ")), ("Session", entry.sessionName ?? ""),
                      ("File", entry.fileName), ("Window", entry.windowTitle)]
        for (label, value) in fields {
            if let part = snippet(value, matching: query) { return VaultHit(entry: entry, reason: "\(label) · \(part)") }
        }
        return nil
    }

    static func find(_ filter: VaultFilter, store: LocalVaultStore, index: SemanticVaultIndex) -> [VaultHit] {
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = store.allEntries()
        let sessionIDs = filter.session.flatMap { id in
            VaultAnalyticsEngine.groupSessions(entries: all).first { $0.id == id }.map { Set($0.entryIds) }
        }
        let now = Date()
        let entries = all.filter { item in
            filter.kind.accepts(item) && (filter.provider == nil || item.providerId == filter.provider)
            && (filter.uploaded == nil || item.hasVerifiedUpload == filter.uploaded)
            && (filter.app == nil || filter.app == item.appName)
            && (filter.tag.map { item.tags.contains($0) } ?? true)
            && (filter.session == nil || sessionIDs?.contains(item.id) == true)
            && (filter.age == .all || filter.age.includes(item.vaultDate, now: now))
        }
        if let id = filter.similarID {
            guard let path = all.first(where: { $0.id == id })?.filePath,
                  let cg = ImageStudioRenderer.loadCGImage(fromPath: path) else { return [] }
            return index.search(query: query, entries: entries.filter { $0.id != id && $0.mediaType == .image },
                                limit: 100, queryImage: cg).filter { $0.visualScore > 0 }.map {
                VaultHit(entry: $0.entry, reason: $0.reasons.contains(.featurePrint) ? "Similar image" : "Similar colors")
            }
        }
        var hits = entries.compactMap { hit($0, query: query) }
        if !query.isEmpty {
            let matched = Set(hits.map(\.id))
            let candidates = Set(entries.map(\.id))
            let fts = store.search(query: query, mediaType: nil, providerId: nil)
            hits += fts.filter { candidates.contains($0.id) && !matched.contains($0.id) }
                .map { VaultHit(entry: $0, reason: "Contains search terms") }
            if filter.useRelated {
                let exact = Set(hits.map(\.id))
                let related = index.search(query: query, entries: entries, limit: 100)
                hits += related.filter { !exact.contains($0.entry.id) }.map {
                    let terms = $0.matchedTerms.prefix(4).joined(separator: " · ")
                    return VaultHit(entry: $0.entry, reason: terms.isEmpty ? "Related content" : "Related · \(terms)")
                }
            }
        }
        return filter.oldestFirst ? Array(hits.reversed()) : hits
    }
}

extension FerroCaptureAppModel {
    var selectedVaultEntries: [VaultEntry] {
        let ids = Set(workspace.selected)
        let byID = Dictionary(uniqueKeysWithValues: vaultEntries.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        return workspace.selected.compactMap { byID[$0] }
    }

    func refreshVaultResults() async {
        let filter = workspace.filter
        guard let vault else { workspace.results = []; return }
        workspace.isSearching = true
        let index = semanticIndex
        let hits = await Task.detached(priority: .userInitiated) {
            VaultSearch.find(filter, store: vault, index: index)
        }.value
        guard !Task.isCancelled, self.vault === vault, workspace.filter == filter else { return }
        workspace.results = hits
        let visible = Set(hits.map(\.id))
        workspace.selected.removeAll { !visible.contains($0) }
        workspace.isSearching = false
    }

    func refreshLibrary() {
        guard let vault else { return }
        let version = vault.changeVersion
        workspace.grant = try? VaultGrantStore(rootDirectory: vault.rootDirectory).current(catalog: vault)
        workspace.pendingCount = (try? VaultProposalStore(rootDirectory: vault.rootDirectory).pending(catalog: vault).count) ?? 0
        guard workspace.catalogVersion != version else { return }
        workspace.catalogVersion = version
        vaultEntries = vault.allEntries()
        workspace.sessions = VaultAnalyticsEngine.groupSessions(entries: vaultEntries)
        updateSemanticIndex()
    }

    func updateSemanticIndex() {
        guard let vault else { return }
        semanticTask?.cancel()
        let index = semanticIndex
        workspace.indexing = true
        semanticTask = Task { [weak self] in
            let job = Task.detached(priority: .utility) { try index.synchronize(entries: vault.allEntries()) }
            do { try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() } }
            catch {
                if !Task.isCancelled { self?.workspace.message = "Related search could not update. Text search is available." }
            }
            guard !Task.isCancelled, let self, self.vault === vault else { return }
            self.workspace.indexing = false
            if self.activeScreen == "vault" { await self.refreshVaultResults() }
        }
    }

    func showInVault(_ entries: [VaultEntry], edit: Bool = false) {
        workspace.filter = VaultFilter()
        workspace.panel = .inspect
        workspace.selected = entries.map(\.id)
        workspace.scrollID = workspace.selected.first
        workspace.showMetadata = edit
        navigate("vault")
        bringMainWindowForward()
    }

    func compareVaultEntries(_ sources: [VaultEntry]) {
        guard sources.count == 2, sources.allSatisfy({ $0.mediaType == .image }),
              let a = sources.first, let b = sources.last,
              let left = a.availableURL, let right = b.availableURL else {
            workspace.message = "Choose two available screenshots to compare."
            return
        }
        comparisonSources = sources
        visualDiffResult = nil
        visualDiffComparisonImage = nil
        visualDiffLeftPath = left.path
        visualDiffRightPath = right.path
        visualDiffMode = .curtainSplit
        visualDiffSplitFraction = 0.5
        isShowingVisualDiff = true
        navigate("studio_image")
        refreshVisualDiff()
    }

    func copyText(_ text: String, notice: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        workspace.message = notice
    }

    func exportMarkdown(_ text: String, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            workspace.message = "Saved \(url.lastPathComponent)"
        } catch { workspace.message = error.localizedDescription }
    }
}

struct VaultPage: Equatable {
    let columns: Int
    let rowHeight: CGFloat
    let spacing: CGFloat
    let pages: Int
    let size: Int
    let current: Int
    let range: Range<Int>

    init(width: CGFloat, height: CGFloat, grid: Bool, total: Int, requested: Int) {
        spacing = grid ? 12 : 6
        rowHeight = grid ? 212 : 84
        columns = grid ? max(1, Int((width - 32 + spacing) / (225 + spacing))) : 1
        let fullRows = max(1, Int((height - 32 + spacing) / (rowHeight + spacing)))
        let rows = fullRows * columns >= total ? fullRows : max(1, Int((height - 68 + spacing) / (rowHeight + spacing)))
        size = columns * rows
        pages = max(1, (total + size - 1) / size)
        current = min(pages - 1, max(0, requested))
        range = (current * size)..<min(total, (current + 1) * size)
    }

    func page(for index: Int) -> Int { min(pages - 1, max(0, index / size)) }
}
