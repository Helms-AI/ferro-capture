import SwiftUI
import FerroCaptureKit
import QuickLook

struct VaultLibrary: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @Bindable var state: VaultWorkspace
    @State private var sheet: VaultSheet?
    @State private var preview: URL?
    @State private var position = 0
    @FocusState private var focus: Focus?
    private enum Focus { case search, results }
    private enum VaultSheet: String, Identifiable {
        case save, cleanup, proposals, session, drafts
        var id: String { rawValue }
    }

    private var selected: [VaultEntry] { model.selectedVaultEntries }
    private var root: URL { URL(fileURLWithPath: model.localVaultPath) }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 1220
            let showDetails = !selected.isEmpty && geo.size.width >= 880
            let inspector = min(580, max(398, geo.size.width * 0.42))
            HStack(spacing: 0) {
                if wide {
                    sidebar.frame(width: 190)
                    FerroDivider()
                }
                VStack(spacing: 0) {
                    toolbar(wide: wide)
                    FerroDivider()
                    results
                }
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                if showDetails {
                    FerroDivider()
                    VaultInspector(model: model, state: state, entries: selected)
                        .frame(width: inspector)
                        .background(theme.surface)
                }
            }
        }
        .foregroundStyle(theme.textPrimary)
        .quickLookPreview($preview)
        .onChange(of: state.showFullPreview) { _, show in
            if show { preview = selected.first?.availableURL; state.showFullPreview = false }
        }
        .sheet(item: $sheet) { target in
            Group {
                switch target {
                case .save: VaultNameSheet(model: model, state: state, session: false)
                case .session: VaultNameSheet(model: model, state: state, session: true)
                case .cleanup: VaultCleanup(model: model)
                case .proposals: VaultProposalReview(model: model)
                case .drafts: VaultDraftsSheet(model: model)
                }
            }
            .captureTheme(theme)
        }
        .sheet(isPresented: $state.showMetadata) {
            VaultMetadataSheet(model: model, entries: selected).captureTheme(theme)
        }
        .onChange(of: state.selected) { _, _ in
            if focus != .search { focus = .results }
        }
        .onAppear { focus = .results }
        .onKeyPress(keys: ["f"]) { key in
            guard key.modifiers.contains(.command) else { return .ignored }
            focus = .search
            return .handled
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .space, .return]) { key in
            guard focus == .results else { return .ignored }
            switch key.key {
            case .upArrow: state.move(by: -1)
            case .downArrow: state.move(by: 1)
            case .space: preview = selected.first?.availableURL
            case .return: if let entry = selected.first { model.openEntryInStudio(entry) }
            default: return .ignored
            }
            return .handled
        }
    }

    private func route(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 16)
                Text(title).lineLimit(2).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .font(theme.sansFont(12.5, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(active ? theme.elevated : .clear))
            .overlay(alignment: .leading) { if active { Rectangle().fill(theme.accent).frame(width: 3) } }
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                Text("Library").font(theme.displayFont(14)).padding(theme.spaceSm)
                ForEach(VaultKind.allCases, id: \.self) { kind in
                    route(kind.rawValue, icon: kind.icon, active: state.filter.kind == kind && state.filter.session == nil) {
                        state.filter = VaultFilter(kind: kind)
                    }
                }
                if !state.saved.isEmpty {
                    Text("Saved views").font(theme.displayFont(14)).padding(theme.spaceSm)
                    ForEach(state.saved) { view in
                        route(view.name, icon: "magnifyingglass", active: state.filter == view.filter) { state.filter = view.filter }
                            .contextMenu { Button("Remove saved view") { state.saveViews(in: root, views: state.saved.filter { $0.id != view.id }) } }
                    }
                }
                HStack {
                    Text("Sessions").font(theme.displayFont(14))
                    Spacer()
                    Button { sheet = .session } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain).help("Name the next captures").accessibilityLabel("New capture session")
                }.padding(theme.spaceSm)
                ForEach(state.sessions) { session in
                    route(sessionLabel(session), icon: "folder", active: state.filter.session == session.id) {
                        state.filter = VaultFilter(session: session.id)
                    }
                }
            }.padding(theme.spaceMd)
        }.background(theme.rail)
    }

    private func sessionLabel(_ session: CaptureSessionGroup) -> String {
        if let name = session.sessionName { return name }
        let stamp = session.entryIds.first.flatMap { id in model.vaultEntries.first { $0.id == id }?.vaultDate }
        return session.appName + (stamp.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
    }

    private var title: String {
        if let view = state.saved.first(where: { $0.filter == state.filter }) { return view.name }
        if state.filter.similarID != nil { return "Similar images" }
        if let session = state.sessions.first(where: { $0.id == state.filter.session }) { return sessionLabel(session) }
        return state.filter.kind.rawValue
    }

    private func toolbar(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(spacing: 10) {
                Text(title).font(theme.displayFont(16)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if state.isSearching { ProgressView().controlSize(.small) }
                else { Text("\(state.results.count) \(state.results.count == 1 ? "result" : "results")").foregroundStyle(theme.textSecondary) }
                Picker("View", selection: $state.grid) {
                    Image(systemName: "list.bullet").tag(false).accessibilityLabel("List")
                    Image(systemName: "square.grid.2x2").tag(true).accessibilityLabel("Grid")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 76)
                .help("List or grid")
                if state.pendingCount > 0 {
                    Button("Review requests (\(state.pendingCount))") { sheet = .proposals }
                }
                Menu {
                    if !state.results.isEmpty {
                        Button("Select results") { state.selected = state.results.map(\.id); state.panel = .inspect }
                    }
                    Button("Saved drafts…") { sheet = .drafts }
                    Button("Save current view…") { sheet = .save }
                    Button("Start capture session…") { sheet = .session }
                    Button("Review cleanup…") { model.findVaultDuplicates(); model.previewRetentionPlan(); sheet = .cleanup }
                    if state.pendingCount == 0 { Button("Review agent requests…") { sheet = .proposals } }
                    if state.grant != nil { Button("Revoke agent access") { model.revokeVaultGrant() } }
                    Button("Import captures…") { model.importVaultFiles() }
                } label: { Label("Actions", systemImage: "ellipsis") }
                .fixedSize()
            }
            HStack(spacing: theme.spaceSm) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.textSecondary)
                    TextField("Search captures, apps or text", text: $state.filter.query)
                        .textFieldStyle(.plain).focused($focus, equals: .search).onSubmit { focus = .results; state.move(by: 1) }
                    if !state.filter.query.isEmpty {
                        Button { state.filter.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: theme.inputRadius).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).stroke(focus == .search ? theme.focusRing : theme.borderStrong, lineWidth: focus == .search ? 1.5 : 1))
                if !wide {
                    Menu("Views") {
                        ForEach(VaultKind.allCases, id: \.self) { kind in
                            Button(kind.rawValue) { state.filter = VaultFilter(kind: kind) }
                        }
                        Menu("Sessions") {
                            ForEach(state.sessions) { session in
                                Button(sessionLabel(session)) { state.filter = VaultFilter(session: session.id) }
                            }
                        }
                        ForEach(state.saved) { view in
                            Button(view.name) { state.filter = view.filter }
                        }
                        if !state.saved.isEmpty {
                            Menu("Remove saved view") {
                                ForEach(state.saved) { view in
                                    Button(view.name) { state.saveViews(in: root, views: state.saved.filter { $0.id != view.id }) }
                                }
                            }
                        }
                    }.fixedSize()
                }
                filterMenu.fixedSize()
            }
            if !state.activeSession.isEmpty {
                HStack {
                    Text("Saving new captures to \(state.activeSession)").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("End session") { state.activeSession = "" }
                }
            }
            if !state.message.isEmpty {
                Text(state.message).foregroundStyle(theme.textSecondary).textSelection(.enabled)
            }
            if let grant = state.grant {
                Text("Agent access · \(grant.sources.count) sources until \(grant.expiresAt.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(theme.warning)
            }
        }.font(theme.sansFont(12)).padding(theme.spaceLg)
    }

    private var filterMenu: some View {
        Menu(state.filter == VaultFilter(query: state.filter.query) ? "Filter" : "Filtered") {
            Button("Reset filters") { state.filter = VaultFilter(query: state.filter.query) }
            Toggle("Include related results", isOn: $state.filter.useRelated)
            Toggle("Oldest first", isOn: $state.filter.oldestFirst)
            Picker("Date", selection: $state.filter.age) {
                ForEach(VaultAge.allCases, id: \.self) { age in Text(age.rawValue).tag(age) }
            }
            Picker("Source app", selection: $state.filter.app) {
                Text("All apps").tag(String?.none)
                ForEach(Set(model.vaultEntries.map(\.appName)).sorted(), id: \.self) { app in Text(app).tag(Optional(app)) }
            }
            Picker("Tag", selection: $state.filter.tag) {
                Text("All tags").tag(String?.none)
                ForEach(Set(model.vaultEntries.flatMap(\.tags)).sorted(), id: \.self) { tag in Text(tag).tag(Optional(tag)) }
            }
            Picker("Upload status", selection: $state.filter.uploaded) {
                Text("Any status").tag(Bool?.none)
                Text("Uploaded").tag(Optional(true))
                Text("No confirmed upload").tag(Optional(false))
            }
            Picker("Destination", selection: $state.filter.provider) {
                Text("All destinations").tag(StorageProviderId?.none)
                ForEach(model.providers) { provider in Text(provider.displayName).tag(Optional(provider.id)) }
            }
        }
    }

    @ViewBuilder private var results: some View {
        if model.vault == nil {
            ContentUnavailableView("Vault unavailable", systemImage: "externaldrive.badge.exclamationmark",
                description: Text("Choose an accessible folder in Storage Providers."))
        } else if model.vaultEntries.isEmpty {
            VStack(spacing: theme.spaceMd) {
                Image(systemName: "photo.on.rectangle.angled").font(.largeTitle).foregroundStyle(theme.textSecondary)
                Text("Your captures will appear here").font(theme.displayFont(16))
                Text("Take a screenshot or add existing images and recordings.").foregroundStyle(theme.textSecondary)
                FerroActionButton(title: "Import captures…") { model.importVaultFiles() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.results.isEmpty && !state.isSearching {
            VStack(spacing: theme.spaceMd) {
                Text("No matches").font(theme.displayFont(16))
                FerroActionButton(title: "Clear search and filters") { state.filter = VaultFilter() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                let page = VaultPage(width: geometry.size.width, height: geometry.size.height, grid: state.grid,
                                     total: state.results.count, requested: position)
                VStack(spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: page.spacing), count: page.columns),
                              alignment: .leading, spacing: page.spacing) {
                        ForEach(state.results[page.range]) { hit in
                            VaultResultCell(hit: hit, model: model, state: state, grid: state.grid)
                                .frame(height: page.rowHeight)
                        }
                    }.padding(16)
                    Spacer(minLength: 0)
                    if page.pages > 1 {
                        HStack(spacing: 12) {
                            if page.pages > 2 { Button("First") { position = 0 }.disabled(page.current == 0) }
                            Button("Previous") { position = page.current - 1 }.disabled(page.current == 0)
                            Text("\(page.current + 1) / \(page.pages)").monospacedDigit().foregroundStyle(theme.textSecondary)
                            Button("Next") { position = page.current + 1 }.disabled(page.current == page.pages - 1)
                            if page.pages > 2 { Button("Last") { position = page.pages - 1 }.disabled(page.current == page.pages - 1) }
                        }
                        .controlSize(.small).frame(height: 36)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .focusable().focused($focus, equals: .results).focusEffectDisabled()
                .onChange(of: state.scrollID, initial: true) { _, id in
                    if let index = state.results.firstIndex(where: { $0.id == (id ?? state.selected.last) }) { position = page.page(for: index) }
                }
                .onChange(of: state.results.map(\.id)) { _, ids in
                    if let id = state.scrollID ?? state.selected.last, let index = ids.firstIndex(of: id) {
                        position = page.page(for: index)
                    } else { position = page.current }
                }
                .onChange(of: page.size) { _, _ in
                    if let index = state.results.firstIndex(where: { $0.id == state.selected.last }) {
                        position = page.page(for: index)
                    } else { position = page.current }
                }
                .onChange(of: state.filter) { _, _ in position = 0; state.scrollID = nil }
            }
        }
    }
}

private extension VaultKind {
    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .kept: "bookmark"
        case .images: "photo"
        case .videos: "video"
        case .gifs: "film"
        case .text: "text.viewfinder"
        }
    }
}
