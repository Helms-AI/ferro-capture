import SwiftUI
import FerroCaptureKit

struct VaultProposalReview: View {
    @Environment(\.uiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: FerroCaptureAppModel
    @State private var proposals: [VaultProposal] = []
    @State private var message = ""
    @State private var trashCandidate: VaultProposal?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Review agent requests").font(theme.displayFont(19))
                Spacer()
                FerroActionButton(title: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Approving a change ends agent access to this selection and clears the other suggestions.")
                .font(theme.sansFont(12)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            FerroDivider()
            if proposals.isEmpty {
                VStack(spacing: theme.spaceSm) {
                    Image(systemName: "tray").font(.title2)
                    Text(message.isEmpty ? "No suggestions to review" : message)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(theme.textSecondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: theme.spaceMd) {
                        ForEach(proposals) { change in
                            if let entry = model.vaultEntries.first(where: { $0.id == change.source.id }) {
                                suggestion(change, entry: entry)
                                FerroDivider(betweenRows: true)
                            }
                        }
                    }
                }
                if !message.isEmpty { Text(message).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary) }
            }
        }
        .foregroundStyle(theme.textPrimary)
        .padding(22)
        .frame(width: 550, height: 420)
        .background(theme.canvas)
        .onAppear { reload() }
        .onChange(of: model.workspace.grant) { _, _ in reload() }
        .alert("Move this capture to Trash?", isPresented: Binding(
            get: { trashCandidate != nil }, set: { if !$0 { trashCandidate = nil } }
        ), presenting: trashCandidate) { change in
            Button("Move to Trash", role: .destructive) { decide(change, approve: true) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            if let entry = model.vaultEntries.first(where: { $0.id == change.source.id }) {
                Text(verbatim: entry.fileName)
            }
        }
    }

    private func suggestion(_ change: VaultProposal, entry: VaultEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: entry.friendlyTitle).font(theme.sansFont(13, weight: .bold)).textSelection(.enabled)
            Text(entry.vaultDate.formatted(date: .abbreviated, time: .standard))
                .font(theme.sansFont(10)).foregroundStyle(theme.textSecondary)
            if change.action == .addTags {
                Text(verbatim: change.tags.joined(separator: " · ")).textSelection(.enabled)
            } else {
                Text("Move the original to Trash").foregroundStyle(theme.danger)
            }
            HStack {
                Spacer()
                FerroActionButton(title: "Reject") { decide(change, approve: false) }
                if change.action == .trash {
                    FerroActionButton(title: "Move to Trash…") { trashCandidate = change }
                } else {
                    FerroActionButton(title: "Add tags") { decide(change, approve: true) }
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func reload() {
        guard let catalog = model.vault else {
            proposals = []
            message = "Open a Vault to review suggestions."
            return
        }
        model.refreshLibrary()
        do {
            proposals = try VaultProposalStore(rootDirectory: catalog.rootDirectory).pending(catalog: catalog)
        } catch {
            proposals = []
            message = "Could not verify the suggestions. Share the selection again."
        }
    }

    private func decide(_ change: VaultProposal, approve: Bool) {
        guard let catalog = model.vault else { reload(); return }
        let queue = VaultProposalStore(rootDirectory: catalog.rootDirectory)
        do {
            if approve {
                try queue.approve(change, catalog: catalog)
                message = change.action == .addTags ? "Tags added. Agent access ended." : "Moved to Trash. Agent access ended."
            } else {
                try queue.reject(change, catalog: catalog)
                message = "Suggestion rejected."
            }
        } catch {
            message = "Could not complete this request. Check the capture and agent access."
        }
        reload()
    }
}
