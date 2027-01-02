import AppKit
import FerroCaptureAcp
import FerroCaptureKit
import SwiftUI

struct VaultInspector: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @Bindable var state: VaultWorkspace
    let entries: [VaultEntry]
    @State private var confirmGrant = false
    @State private var review: VaultBrief?

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack {
                Text("\(entries.count) selected").ferroHeading(14)
                Spacer()
                if entries.count == 2 && entries.allSatisfy({ $0.mediaType == .image && $0.availableURL != nil }) {
                    FerroActionButton(title: "Compare") { model.compareVaultEntries(entries) }
                }
                FerroActionButton(title: "Organize") { state.showMetadata = true }
                Button { state.selected = []; state.panel = .inspect } label: { Image(systemName: "xmark") }
                    .ferroButton().accessibilityLabel("Clear selection").help("Clear selection")
            }
            Picker("Selection", selection: $state.panel) {
                ForEach(VaultPanel.allCases, id: \.self) { panel in Text(panel.rawValue).tag(panel) }
            }.labelsHidden().pickerStyle(.segmented)
            FerroDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spaceLg) {
                    if state.panel == .inspect {
                        if entries.count == 1, let entry = entries.first { single(entry) }
                        else { multiple }
                    } else if entries.contains(where: { state.processing.contains($0.id) }) {
                        ProgressView("Waiting for text from this selection…").controlSize(.small)
                    } else if entries.count > VaultBrief.maxSources {
                        Text("Choose up to \(VaultBrief.maxSources) sources to review at once.")
                    } else if state.panel == .brief {
                        briefPanel
                    } else if model.aiSources == entries && model.hasCurrentSources {
                        VaultAsk(model: model)
                    } else {
                        Text("This selection has changed. Review these sources before starting a new question.")
                        FerroActionButton(title: "Use current selection") { model.askVault(entries) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(theme.sansFont(13))
        .padding(18)
        .onChange(of: state.panel, initial: true) { _, panel in
            if panel == .ask { model.askVault(entries) }
            if panel == .brief { review = try? VaultBrief.build(entries: entries) }
        }
        .confirmationDialog("Share the reviewed text with local MCP clients for 30 minutes?",
                            isPresented: $confirmGrant, titleVisibility: .visible) {
            Button("Allow read access") {
                guard let root = model.vault?.rootDirectory, let review,
                      review == (try? VaultBrief.build(entries: entries)) else {
                    state.message = "The selection changed. Review the brief again."
                    return
                }
                do {
                    state.grant = try VaultGrantStore(rootDirectory: root).grant(entries: entries)
                    state.message = "Read access granted. Use the Actions menu to revoke access."
                } catch { state.message = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces previous access to this Vault. Every local client using this MCP server can read these excerpts. Original files are excluded.")
        }
    }

    @ViewBuilder private func single(_ entry: VaultEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.friendlyTitle).ferroHeading(17).textSelection(.enabled)
            Text(entry.fileName).font(theme.monoFont(11)).foregroundStyle(theme.textSecondary).textSelection(.enabled)
        }
        if entry.mediaType == .video {
            VaultVideoPreview(model: model, entry: entry, second: state.results.first { $0.id == entry.id }?.second)
        }
        if let url = entry.availableURL {
            if entry.mediaType != .video {
                VaultImagePreview(entry: entry)
                    .onTapGesture { state.showFullPreview = true }
            }
            HStack(spacing: theme.spaceSm) {
                FerroActionButton(title: "Preview") { state.showFullPreview = true }
                FerroActionButton(title: "Edit") { model.openEntryInStudio(entry) }
                FerroActionButton(title: entry.isKept ? "Unkeep" : "Keep") { model.setKept([entry], kept: !entry.isKept) }
                Menu("More") {
                    if entry.mediaType != .video {
                        Button("Copy image") {
                            if let image = NSImage(contentsOf: url) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.writeObjects([image])
                                state.message = "Image copied"
                            }
                        }
                        Button("Float on screen") { model.pinVaultEntry(entry) }
                        Button("Read text again") { model.reindexText(entry) }
                        if entry.mediaType == .image {
                            Button("Find similar images") { state.filter = VaultFilter(similarID: entry.id) }
                        }
                    }
                    Button("Copy path") { model.copyVaultPath(entry); state.message = "File path copied" }
                    if let link = entry.shareLink, !link.isEmpty {
                        Button("Copy share link") { model.copyText(link, notice: "Share link copied") }
                    }
                    let destinations = model.providers.filter { $0.id != .local && model.connectedProviders.contains($0.id) && !model.isProviderComingSoon($0.id) }
                    if !destinations.isEmpty {
                        Menu("Upload original") {
                            ForEach(destinations) { dest in
                                Button(dest.displayName) { model.uploadVaultEntry(entry, to: dest.id) }
                            }
                        }
                    } else {
                        Button("Set up storage…") { model.navigate("settings_storage") }
                    }
                    let pipes = model.pipelines.filter { $0.enabled && !$0.steps.isEmpty && !$0.steps.contains(where: { $0.lowercased().contains("capture") }) }
                    if !pipes.isEmpty && entry.mediaType == .image {
                        Menu("Run pipeline") {
                            ForEach(pipes) { pipe in Button(pipe.name) { model.runPipeline(pipe, source: entry) } }
                        }
                    }
                    Button("Reveal in Finder") { model.revealVaultEntry(entry) }
                }.fixedSize()
            }
        } else {
            Text("File unavailable. Restore the original to its saved location or remove the entry from Vault.")
                .foregroundStyle(theme.warning)
            FerroActionButton(title: "Remove from Vault only") { model.deleteVaultEntry(entry, deleteFile: false) }
        }
        if state.processing.contains(entry.id) {
            ProgressView("Reading text…").controlSize(.small)
        } else if !entry.ocrText.isEmpty {
            FerroDivider()
            HStack {
                Text("Recognized text").font(theme.sansFont(13, weight: .bold))
                Spacer()
                FerroActionButton(title: "Copy text") { model.copyVaultEntryText(entry); state.message = "Text copied" }
            }
            Text(entry.ocrText).textSelection(.enabled)
        } else if entry.mediaType == .image {
            Text("No recognized text. Use More to try again.").foregroundStyle(theme.textSecondary)
        }
        FerroDivider()
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
            data("Captured", entry.vaultDate.formatted(date: .abbreviated, time: .standard))
            data("Source", entry.appName)
            if entry.width > 0 && entry.height > 0 { data("Dimensions", "\(entry.width) × \(entry.height)") }
            if entry.byteCount > 0 { data("Size", CaptureEngine.formatByteCount(entry.byteCount)) }
            data("Storage", model.providers.first { $0.id == entry.providerId }?.displayName ?? "Local")
            if entry.isLinked { data("Original", "Linked file") }
            if let name = entry.sessionName { data("Session", name) }
            if !entry.tags.isEmpty { data("Tags", entry.tags.joined(separator: " · ")) }
            if !entry.notes.isEmpty { data("Notes", entry.notes) }
        }
    }

    private func data(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(theme.textSecondary)
            Text(value).textSelection(.enabled)
        }
    }

    private var multiple: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack {
                FerroActionButton(title: "Keep all") { model.setKept(entries, kept: true) }
                FerroActionButton(title: "Reverse order") { state.selected.reverse() }
                FerroActionButton(title: "Export guide") { model.exportVaultGuide(entries) }
            }
            Text("Selection order sets comparison and guide order.").foregroundStyle(theme.textSecondary)
            ForEach(entries) { entry in
                FerroDivider(betweenRows: true)
                HStack {
                    VStack(alignment: .leading, spacing: theme.spaceXs) {
                        Text(entry.friendlyTitle).lineLimit(1).truncationMode(.middle)
                        Text(entry.vaultDate.formatted()).foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                    Button { state.moveSource(entry.id, by: -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(entry.id == entries.first?.id).accessibilityLabel("Move up")
                    Button { state.moveSource(entry.id, by: 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(entry.id == entries.last?.id).accessibilityLabel("Move down")
                    Button("Remove") { state.toggle(entry.id) }
                }
                if !entry.evidence.isEmpty { Text(entry.evidence).lineLimit(3).textSelection(.enabled) }
            }
            if entries.count == 2, let first = entries.first, let last = entries.last {
                let difference = VaultDraft.difference(first, last)
                FerroDivider()
                Text("Text changes in excerpts").font(theme.sansFont(13, weight: .bold))
                if difference.addedLines.isEmpty && difference.removedLines.isEmpty {
                    Text("The reviewed excerpts have the same text.").foregroundStyle(theme.textSecondary)
                }
                ForEach(difference.removedLines, id: \.self) { changedLine("Removed · \($0)", theme.choices.removed) }
                ForEach(difference.addedLines, id: \.self) { changedLine("Added · \($0)", theme.choices.added) }
            }
        }
    }

    @ViewBuilder private func changedLine(_ text: String, _ colors: ThemeStyleChoices.Change?) -> some View {
        if let colors {
            Text(text).foregroundStyle(colors.text)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: theme.radiusXs).fill(colors.fill))
        } else {
            Text(text)
        }
    }

    @ViewBuilder private var briefPanel: some View {
        if let review, review.sources == entries.map(VaultSourceRef.init) {
            Text("Review agent brief").ferroHeading(16)
            Text("Text and metadata only. Check redactions before granting access or exporting.")
                .foregroundStyle(theme.textSecondary)
            if review.isTruncated { Text("Long excerpts have been shortened.").foregroundStyle(theme.warning) }
            Text(review.markdown).font(theme.monoFont(12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(theme.spaceMd)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
            HStack {
                FerroActionButton(title: "Copy") { model.copyText(review.markdown, notice: "Brief copied") }
                FerroActionButton(title: "Save Markdown") { model.exportMarkdown(review.markdown, name: "Capture brief.md") }
            }
            Text("Access applies to all local clients of this MCP server. Granting replaces the previous selection.")
                .foregroundStyle(theme.textSecondary)
            if state.grant?.sources == review.sources {
                FerroActionButton(title: "Revoke access") { model.revokeVaultGrant() }
            } else {
                FerroActionButton(title: "Allow MCP access for 30 minutes…") { confirmGrant = true }
            }
        } else {
            Text("Sources changed. Review the latest versions before sharing.")
            FerroActionButton(title: "Refresh brief") { review = try? VaultBrief.build(entries: entries) }
        }
    }
}

private struct VaultImagePreview: View {
    let entry: VaultEntry
    @State private var thumbnail: CGImage?
    @State private var attempted = false

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 320)
            } else if attempted {
                Label("Use Preview to open this file", systemImage: "photo")
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: entry.id) {
            thumbnail = nil
            attempted = false
            let image = await Task.detached(priority: .userInitiated) {
                entry.filePath.flatMap { ImageStudioRenderer.loadCGImage(fromPath: $0) }
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = image
            attempted = true
        }
    }
}

private struct VaultAsk: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            Text("Sources").font(theme.sansFont(13, weight: .bold))
            ForEach(Array(model.aiSources.enumerated()), id: \.element.id) { i, entry in
                HStack {
                    Button { model.showInVault([entry]) } label: {
                        HStack {
                            Text("[\(i + 1)]")
                            Text(entry.friendlyTitle).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                        }
                        .foregroundStyle(theme.link(or: theme.textPrimary))
                    }.ferroButton().help("Inspect this source")
                    if model.aiSources.count > 1 {
                        Button("Remove") {
                            model.workspace.toggle(entry.id)
                            model.askVault(model.selectedVaultEntries)
                        }.disabled(model.aiDraft.isActive)
                    }
                }
            }
            FerroDivider()
            Text("Provider").font(theme.sansFont(13, weight: .bold))
            FerroDropdown(selection: $model.aiProviderLabel, options: model.availableAiProviderLabels, label: { $0 })
            Toggle("Offline only", isOn: $model.aiOfflineOnly).toggleStyle(.switch)
            let vision = model.selectedAiProvider?.descriptor.transport == .ollamaHttp && model.aiSourceImage != nil
            if vision {
                Toggle("Include original image for local vision", isOn: $model.vaultAIImageAllowed).toggleStyle(.switch)
            }
            Text(vision && model.vaultAIImageAllowed ? "Text and the original image" : "Text only · no original files")
                .font(theme.sansFont(10)).foregroundStyle(theme.textSecondary)
            DisclosureGroup("Review text sent with your question") {
                Text(model.aiEvidence).font(theme.monoFont(11)).textSelection(.enabled)
            }
            HStack {
                FerroActionButton(title: "Bug report") { model.runOfflineAiHelper(mode: "bug") }
                FerroActionButton(title: "Guide") { model.runOfflineAiHelper(mode: "sop") }
                if model.aiSources.count == 2 {
                    FerroActionButton(title: "Text diff") { model.runOfflineAiHelper(mode: "before_after") }
                }
            }
            if let provider = model.selectedAiProvider, provider.descriptor.transport != .localDeterministic,
               AiComposerPolicy.isProviderAllowed(provider: provider, offlineOnly: model.aiOfflineOnly) {
                Text("Question").font(theme.sansFont(13, weight: .bold))
                TextField("Ask about these sources", text: $model.aiPrompt, axis: .vertical).lineLimit(1...5)
                if model.aiDraft.isActive {
                    FerroActionButton(title: "Stop") { model.stopAiStream() }
                } else {
                    FerroActionButton(title: "Send to \(provider.effectiveDisplayName)") { model.submitAiPrompt() }
                        .disabled(model.aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.aiPrompt.isEmpty { Text("Enter a question to send.").foregroundStyle(theme.textSecondary) }
                }
            } else {
                Text("The offline tools above work without a model. Select an available model for open questions.")
                    .foregroundStyle(theme.textSecondary)
            }
            if !model.aiDraft.visibleText.isEmpty {
                FerroDivider()
                Text(model.aiDraft.visibleText).textSelection(.enabled)
                if !model.aiDraft.isActive {
                    HStack {
                        FerroActionButton(title: "Save to Vault") {
                            do { try model.saveSelectionDraft() }
                            catch { model.workspace.message = error.localizedDescription }
                        }
                        FerroActionButton(title: "Export Markdown") { model.exportMarkdown(model.aiDraft.visibleText, name: "Capture draft.md") }
                    }
                }
            }
        }
    }
}
