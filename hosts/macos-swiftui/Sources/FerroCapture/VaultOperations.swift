import AppKit
import AVFoundation
import FerroCaptureKit
import UniformTypeIdentifiers

extension FerroCaptureAppModel {
    func setKept(_ entries: [VaultEntry], kept: Bool) {
        guard let vault else { return }
        defer { refreshLibrary() }
        do {
            for entry in entries where entry.isKept != kept {
                try vault.updateDetails(id: entry.id, expectedRevision: entry.revision, isKept: kept)
            }
            workspace.message = kept ? "Protected from cleanup" : "Removed from Kept"
        } catch { workspace.message = "Review the latest versions. \(error.localizedDescription)" }
    }

    func revokeVaultGrant() {
        guard let vault else { return }
        do {
            try VaultGrantStore(rootDirectory: vault.rootDirectory).revoke()
            workspace.grant = nil
            workspace.message = "Agent access revoked"
        } catch { workspace.message = error.localizedDescription }
    }

    func exportVaultGuide(_ sources: [VaultEntry]) {
        guard let vault, sources.allSatisfy({ vault.entry(withId: $0.id) == $0 }) else {
            workspace.message = "Refresh your selection before exporting."
            return
        }
        exportMarkdown(VaultDraft.report(sources, guide: true), name: "Capture guide.md")
    }

    func importVaultFiles() {
        guard let vault else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        panel.message = "Link these files to the Vault. Originals will stay in place."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        let session = workspace.activeSession
        Task { [weak self] in
            var added: [VaultEntry] = []
            for url in urls {
                guard let self, self.vault === vault else { return }
                do {
                    let item = try await Task.detached(priority: .utility) {
                        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
                        guard values.isRegularFile == true, let type = values.contentType else { throw CocoaError(.fileReadUnsupportedScheme) }
                        let kind: MediaType = type.conforms(to: .movie) ? .video : type.conforms(to: .gif) ? .gif : .image
                        let size = CaptureEngine.imageDimensions(at: url)
                        guard kind == .video || size != nil else { throw CocoaError(.fileReadCorruptFile) }
                        return try vault.recordEntry(fileName: url.lastPathComponent, filePath: url.path,
                            mediaType: kind, width: size?.width ?? 0, height: size?.height ?? 0,
                            byteCount: values.fileSize ?? 0, appName: "Imported", ocrText: "", sessionName: session, isLinked: true)
                    }.value
                    added.append(item)
                    if item.mediaType != .video { self.reindexText(item) }
                } catch { self.workspace.message = "Could not import \(url.lastPathComponent). \(error.localizedDescription)" }
            }
            guard let self, self.vault === vault, !added.isEmpty else { return }
            self.refreshLibrary()
            self.showInVault(added)
        }
    }

    func reindexText(_ entry: VaultEntry) {
        guard let url = entry.availableURL, let vault, workspace.processing.insert(entry.id).inserted else { return }
        Task { [weak self] in
            defer { self?.workspace.processing.remove(entry.id) }
            do {
                let text = try await Task.detached(priority: .utility) {
                    try PiiScanner.scan(text: CaptureEngine.extractText(fromImageURL: url)).redactedText
                }.value
                guard let self, self.vault === vault else { return }
                try vault.updateDetails(id: entry.id, expectedRevision: entry.revision, ocrText: text)
                self.refreshLibrary()
            } catch { self?.workspace.message = "Text could not be updated. \(error.localizedDescription)" }
        }
    }
}

struct IndexedStill: Sendable {
    let entry: VaultEntry
    let hasQR: Bool
    var clean: String { entry.ocrText }
}

extension FerroCaptureAppModel {
    /// The app and the title of the window that holds the whole area, or "Screen region" when no single window does.
    static func captureSource(for rect: CGRect) -> (app: String, title: String) {
        let window = CaptureEngine.listWindows(limit: 100).first {
            CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height).intersects(rect)
        }
        guard let window, CGRect(x: window.x, y: window.y, width: window.width, height: window.height).contains(rect)
        else { return ("Screen region", "") }
        return (window.ownerName, window.title)
    }

    func indexStill(_ file: FinalizedCapture, in store: LocalVaultStore, app: String, session: String,
                    kind: MediaType, decodeQR: Bool = false) async throws -> IndexedStill {
        let saved = try await Task.detached(priority: .userInitiated) {
            try store.recordEntry(fileName: file.finalURL.lastPathComponent, filePath: file.finalURL.path,
                mediaType: kind, width: file.width, height: file.height, byteCount: file.data.count,
                appName: app, ocrText: "", sessionName: session)
        }.value
        guard vault === store else { throw CancellationError() }
        workspace.processing.insert(saved.id)
        refreshLibrary()
        defer {
            workspace.processing.remove(saved.id)
            if vault === store { refreshLibrary() }
        }
        do {
            let result = try await Task.detached(priority: .utility) {
                let ocr = try CaptureEngine.extractText(fromImageURL: file.finalURL)
                let qr = decodeQR ? ((try? CaptureEngine.decodeQrCodes(fromImageURL: file.finalURL)) ?? []) : []
                let text = qr.isEmpty ? ocr : ocr + "\nQR: " + qr.joined(separator: " | ")
                let clean = PiiScanner.scan(text: text).redactedText
                guard let current = store.entry(withId: saved.id) else { throw CancellationError() }
                let updated = clean.isEmpty || !current.ocrText.isEmpty ? current :
                    try store.updateDetails(id: current.id, expectedRevision: current.revision, ocrText: clean)
                return IndexedStill(entry: updated, hasQR: !qr.isEmpty)
            }.value
            guard vault === store else { throw CancellationError() }
            return result
        } catch {
            guard vault === store, let current = store.entry(withId: saved.id) else { throw CancellationError() }
            workspace.message = "Saved \(saved.fileName). Text recognition failed. Use Read text again to retry."
            return IndexedStill(entry: current, hasQR: false)
        }
    }
}

enum VaultDraft {
    static func report(_ sources: [VaultEntry], guide: Bool = false) -> String {
        let excerpts = sources.map(VaultExcerpt.init)
        let heading = guide ? "# Capture guide" : "# Issue report"
        var sections = [heading]
        for (index, source) in excerpts.enumerated() {
            let number = index + 1
            let title = guide ? "Step \(number)" : "Observation \(number)"
            let reference = "[\(number)] \(source.app) · \(source.createdAt)"
            var content = [source.title, source.notes, source.text].filter { !$0.isEmpty }
            if content.isEmpty { content.append("No text available. Review the original capture.") }
            if source.isTruncated { content.append("Excerpt shortened.") }
            let quoted = content.joined(separator: "\n").components(separatedBy: .newlines)
                .map { "    " + $0 }.joined(separator: "\n")
            sections.append("## \(title)\n\n\(reference)\n\n\(quoted)")
        }
        if !guide { sections.append("## To confirm\n\nWhat should have happened? Which steps reproduce the issue?") }
        return sections.joined(separator: "\n\n")
    }

    static func difference(_ first: VaultEntry, _ second: VaultEntry) -> VaultDiffResult {
        var left = first, right = second
        left.ocrText = VaultExcerpt(entry: first).text
        right.ocrText = VaultExcerpt(entry: second).text
        return VaultAnalyticsEngine.diff(left: left, right: right)
    }
}

enum VaultSwitchError: LocalizedError {
    case recording
    var errorDescription: String? { "Wait until the recording has been saved before switching Vault folders." }
}

struct SelectionDraft: Identifiable, Codable, Sendable {
    let id: UUID
    let sources: [VaultSourceRef]
    let markdown: String
    let savedAt: Date

    func save(in root: URL) throws {
        let directory = Self.folder(root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file(in: root), options: .withoutOverwriting)
    }

    private static func folder(_ root: URL) -> URL {
        root.appendingPathComponent("Vault Drafts", isDirectory: true)
    }

    func file(in root: URL) -> URL {
        Self.folder(root).appendingPathComponent(id.uuidString + ".json")
    }

    static func list(in root: URL) -> [SelectionDraft] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(root), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> SelectionDraft? in
            guard url.pathExtension == "json",
                  let data = try? Data(contentsOf: url),
                  let draft = try? JSONDecoder().decode(SelectionDraft.self, from: data),
                  draft.file(in: root).lastPathComponent == url.lastPathComponent else { return nil }
            return draft
        }.sorted { $0.savedAt > $1.savedAt }
    }
}

extension FerroCaptureAppModel {
    func saveSelectionDraft() throws {
        guard let vault, hasCurrentSources, !aiDraft.isActive, !aiDraft.visibleText.isEmpty else {
            throw VaultBriefError.staleSelection
        }
        let draft = SelectionDraft(id: UUID(), sources: aiSources.map(VaultSourceRef.init),
                                   markdown: aiDraft.visibleText, savedAt: Date())
        try draft.save(in: vault.rootDirectory)
        workspace.message = "Saved with this selection. Find drafts under Actions."
    }

    func restoreDraft(_ draft: SelectionDraft) {
        guard let vault, let entries = try? VaultBrief.resolve(sources: draft.sources, in: vault) else {
            workspace.message = "A saved source changed or is unavailable. You can still export the original draft."
            return
        }
        workspace.filter = VaultFilter()
        workspace.selected = entries.map(\.id)
        workspace.scrollID = workspace.selected.first
        clearAiThread()
        askVault(entries)
        aiDraft.visibleText = draft.markdown
        aiDraft.traceLabel = "Saved draft"
    }
}
