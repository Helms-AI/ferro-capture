import SwiftUI
import FerroCaptureKit

struct VaultNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @Bindable var state: VaultWorkspace
    let session: Bool
    @State private var name = ""

    var body: some View {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let occupied = !session && state.saved.contains(where: { $0.name == value })
        VStack(alignment: .leading, spacing: 14) {
            Text(session ? "Start a capture session" : "Save this view").ferroHeading(16)
            TextField(session ? "Session name" : "View name", text: $name, prompt: Text(session ? "Checkout review" : "Weekly review"))
            Text(occupied ? "Choose a different name." : session ? "New captures join this session until you end it or quit." : "This view will remember the current search and filters.")
                .foregroundStyle(theme.textSecondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                FerroActionButton(title: session ? "Start session" : "Save view", height: 30, isPrimary: true) {
                    if session { state.activeSession = value }
                    else {
                        state.saveViews(in: URL(fileURLWithPath: model.localVaultPath),
                                        views: state.saved + [SavedVaultView(id: UUID(), name: value, filter: state.filter)])
                    }
                    dismiss()
                }.disabled(value.isEmpty || occupied)
            }
        }.padding(theme.spaceXl).frame(width: 410).foregroundStyle(theme.textPrimary).background(theme.overlayFill(theme.surface))
    }
}

struct VaultMetadataSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiTheme) private var theme
    let model: FerroCaptureAppModel
    @State private var sources: [VaultEntry]
    @State private var title: String
    @State private var notes: String
    @State private var session: String
    @State private var tags: [String]
    @State private var input = ""
    @State private var error = ""

    init(model: FerroCaptureAppModel, entries: [VaultEntry]) {
        self.model = model
        _sources = State(initialValue: entries)
        _title = State(initialValue: entries.first?.displayTitle ?? "")
        _notes = State(initialValue: entries.first?.notes ?? "")
        _session = State(initialValue: entries.count == 1 ? entries.first?.sessionName ?? "" : "")
        _tags = State(initialValue: entries.count == 1 ? entries.first?.tags ?? [] : [])
    }

    private func addTag() {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && !tags.contains(value) { tags.append(value) }
        input = ""
    }

    private func save() {
        guard let vault = model.vault else { return }
        addTag()
        let many = sources.count > 1
        do {
            for source in sources {
                let combined = many ? Array(Set(source.tags + tags)).sorted() : tags
                try vault.updateDetails(id: source.id, expectedRevision: source.revision,
                    displayTitle: many ? nil : title, notes: many ? nil : notes, tags: combined,
                    sessionName: many && session.isEmpty ? nil : session)
            }
            model.refreshLibrary()
            dismiss()
        } catch {
            model.refreshLibrary()
            self.error = "Some changes could not be saved. Reopen the selection to review current versions."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            Text("Organize \(sources.count == 1 ? "capture" : "\(sources.count) captures")").ferroHeading(16)
            if sources.count == 1 {
                TextField("Title", text: $title, prompt: Text("Display title"))
                Text("Notes")
                TextEditor(text: $notes).scrollContentBackground(.hidden).frame(height: 76).ferroField()
            } else { Text("Add tags or assign a shared session. Blank fields keep existing values.").foregroundStyle(theme.textSecondary) }
            TextField("Session", text: $session, prompt: Text("Session name"))
            HStack {
                TextField("Tag", text: $input, prompt: Text("Add a tag")).onSubmit(addTag)
                Button("Add") { addTag() }.disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !tags.isEmpty {
                ScrollView {
                    LazyVStack {
                        ForEach(tags, id: \.self) { tag in
                            HStack {
                                Text(tag)
                                Spacer()
                                Button("Remove") { tags.removeAll { $0 == tag } }
                            }
                        }
                    }
                }.frame(maxHeight: 125)
            }
            if !error.isEmpty { Text(error).foregroundStyle(theme.warning) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                FerroActionButton(title: "Save changes", height: 30, isPrimary: true, action: save)
            }
        }.padding(theme.spaceXl).frame(width: 440).foregroundStyle(theme.textPrimary).background(theme.overlayFill(theme.surface))
    }
}

struct VaultCleanup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @State private var confirm: VaultEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack {
                Text("Review cleanup").ferroHeading(17)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Compare before removing a copy. Kept, tagged and linked items are protected.")
                .foregroundStyle(theme.textSecondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("Similar captures").font(theme.sansFont(13, weight: .bold))
                    if model.duplicateClusters.isEmpty { Text("No similar captures found.").foregroundStyle(theme.textSecondary) }
                    ForEach(model.duplicateClusters) { cluster in
                        let items = model.vaultEntries.filter { cluster.memberIds.contains($0.id) }
                        HStack {
                            Text("\(items.count) related images").foregroundStyle(theme.textSecondary)
                            Spacer()
                            Button("Review together") { model.showInVault(items); dismiss() }
                        }
                        ForEach(items) { entry in candidate(entry) }
                        FerroDivider(betweenRows: true)
                    }
                    Text("Retention").font(theme.sansFont(13, weight: .bold))
                    if let plan = model.retentionPlan {
                        Text("Uploaded captures over 30 days old · \(CaptureEngine.formatByteCount(Int(plan.reclaimableBytes))) eligible")
                            .foregroundStyle(theme.textSecondary)
                        if plan.candidates.isEmpty { Text("No eligible captures.") }
                        ForEach(plan.candidates, id: \.entryId) { item in
                            if let entry = model.vaultEntries.first(where: { $0.id == item.entryId && $0.revision == item.revision }) {
                                candidate(entry)
                            }
                        }
                    }
                }
            }
            if !model.workspace.message.isEmpty { Text(model.workspace.message).foregroundStyle(theme.textSecondary) }
        }
        .padding(22).frame(width: 620, height: 520).foregroundStyle(theme.textPrimary).background(theme.overlayFill(theme.surface))
        .confirmationDialog("Move this capture to Trash?", isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }
        ), presenting: confirm) { entry in
            Button("Move to Trash", role: .destructive) {
                model.deleteVaultEntry(entry)
                model.findVaultDuplicates()
                model.previewRetentionPlan()
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in Text(entry.title) }
    }

    private func candidate(_ entry: VaultEntry) -> some View {
        HStack(spacing: theme.spaceMd) {
            VaultCleanupPreview(entry: entry)
            VStack(alignment: .leading, spacing: theme.spaceXs) {
                Text(entry.title).lineLimit(1).truncationMode(.middle)
                Text("\(entry.vaultDate.formatted()) · \(CaptureEngine.formatByteCount(entry.byteCount))")
                    .foregroundStyle(theme.textSecondary).font(.caption)
            }
            Spacer()
            if entry.isKept || entry.isLinked || !entry.tags.isEmpty { Text("Protected").foregroundStyle(theme.textSecondary) }
            else {
                Button("Keep") { model.setKept([entry], kept: true); model.previewRetentionPlan() }
                Button("Trash…") { confirm = entry }
            }
        }
    }
}

private struct VaultCleanupPreview: View {
    let entry: VaultEntry
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else { Image(systemName: "photo") }
        }
        .frame(width: 100, height: 66)
        .task(id: entry.id) {
            if let path = entry.filePath {
                image = await VaultThumbnailCache.generateThumbnail(atPath: path, mediaType: entry.mediaType)
            }
        }
    }
}

struct VaultDraftsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @State private var drafts: [SelectionDraft] = []
    @State private var pending: SelectionDraft?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Saved drafts").ferroHeading(17)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Drafts are separate local copies. Removing a capture keeps its saved drafts.")
                .foregroundStyle(theme.textSecondary)
            if drafts.isEmpty {
                ContentUnavailableView("No saved drafts", systemImage: "doc.text",
                    description: Text("Save a draft in Ask AI to return to its sources."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: theme.spaceMd) {
                        ForEach(drafts) { draft in
                            let current = (try? VaultBrief.resolve(sources: draft.sources, in: model.vaultEntries)) != nil
                            VStack(alignment: .leading, spacing: theme.spaceSm) {
                                Text(draft.savedAt.formatted()).font(theme.sansFont(13, weight: .bold))
                                Text(draft.markdown).lineLimit(4).textSelection(.enabled)
                                if !current { Text("A source changed or was removed.").foregroundStyle(theme.warning) }
                                HStack {
                                    if current {
                                        Button("Open with sources") { model.restoreDraft(draft); dismiss() }
                                    }
                                    Button("Export Markdown") { model.exportMarkdown(draft.markdown, name: "Capture draft.md") }
                                    Spacer()
                                    Button("Move to Trash…", role: .destructive) { pending = draft }
                                }
                            }
                            FerroDivider(betweenRows: true)
                        }
                    }
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(theme.warning) }
        }
        .padding(22).frame(width: 540, height: 480).foregroundStyle(theme.textPrimary).background(theme.overlayFill(theme.surface))
        .onAppear { if let vault = model.vault { drafts = SelectionDraft.list(in: vault.rootDirectory) } }
        .confirmationDialog("Move this draft to Trash?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { draft in
            Button("Move draft to Trash", role: .destructive) {
                guard let vault = model.vault else { return }
                do {
                    try FileManager.default.trashItem(at: draft.file(in: vault.rootDirectory), resultingItemURL: nil)
                    drafts.removeAll { $0.id == draft.id }
                } catch { message = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
