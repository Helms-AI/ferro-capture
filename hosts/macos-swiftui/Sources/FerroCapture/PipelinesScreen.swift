import FerroCaptureKit
import SwiftUI

/// Steps that run one after another, and what starts them without a shortcut.
struct PipelinesScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spaceXl) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pipelines").ferroHeading(18).foregroundStyle(theme.textPrimary)
                        Text("A pipeline runs its steps one after another.")
                            .font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                    FerroActionButton(title: "New pipeline", height: 28, horizontalPadding: 12) { model.addCustomPipeline() }
                }
                if model.pipelines.isEmpty {
                    Text("You have no pipelines. Make one to cover secrets, add a frame, or copy text after a capture.")
                        .font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
                } else {
                    VStack(spacing: theme.spaceMd) {
                        ForEach(model.pipelines) { PipelineCard(pipe: $0, model: model) }
                    }
                }
                PipelineRules(model: model)
                WatchFolderSection(model: model)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, theme.spaceXl)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private extension View {
    func pipelinePanel(_ theme: UiThemeStyle) -> some View {
        padding(theme.spaceLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
    }

    func pipelineInput(_ theme: UiThemeStyle) -> some View {
        textFieldStyle(.plain)
            .font(theme.sansFont(12.5))
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .ferroField()
    }
}

/// Says where a pipeline sends the picture, before it does.
private struct UploadNote: View {
    @Environment(\.uiTheme) private var theme
    let note: (text: String, works: Bool)

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: note.works ? "icloud.and.arrow.up" : "exclamationmark.triangle")
                .font(theme.iconFont(11, weight: .medium))
                .foregroundStyle(note.works ? theme.textSecondary : theme.warning)
            Text(note.text).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
        }
    }
}

private struct PipelineCard: View {
    @Environment(\.uiTheme) private var theme
    let pipe: PipelineDefinition
    let model: FerroCaptureAppModel
    @State private var edits = false

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(spacing: theme.spaceSm) {
                Text(pipe.name).font(theme.sansFont(14, weight: .semibold)).foregroundStyle(theme.textPrimary).lineLimit(1)
                Spacer(minLength: 12)
                PipelineShortcut(pipe: pipe, model: model)
                FerroActionButton(title: edits ? "Done" : "Edit", height: 26) { edits.toggle() }
                FerroActionButton(title: "Run", height: 26) { model.runPipeline(pipe) }
                FerroToggleSwitch(isOn: pipe.enabled) { model.togglePipelineEnabled(pipe.id) }
                    .accessibilityLabel("Use \(pipe.name)")
            }
            if edits {
                PipelineEditor(pipe: pipe, model: model)
            } else {
                Text(pipe.steps.isEmpty ? "It has no steps yet. Choose Edit to add one." : sentence)
                    .font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = model.uploadNote(for: pipe) { UploadNote(note: note) }
        }
        .pipelinePanel(theme)
    }

    private var sentence: String {
        let names = pipe.steps.enumerated().map { index, step in
            let name = PipelineStepCatalog.plainName(step)
            return index == 0 ? name : name.prefix(1).lowercased() + name.dropFirst()
        }
        return names.joined(separator: ", ") + "."
    }
}

private struct PipelineShortcut: View {
    @Environment(\.uiTheme) private var theme
    let pipe: PipelineDefinition
    let model: FerroCaptureAppModel

    private var records: Bool { model.recordingPipelineHotkeyId == pipe.id }
    private var isEmpty: Bool { pipe.shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if pipe.enabled, !records, let state = model.pipelineHotkeyStates[pipe.id], state.isConflict {
            Text("Another program uses this shortcut").font(theme.sansFont(12)).foregroundStyle(theme.danger).lineLimit(1)
        }
        Button {
            if records { model.cancelHotkeyCapture() } else { model.beginPipelineHotkeyCapture(for: pipe.id) }
        } label: {
            Text(records ? (model.liveCapturedModifiers.isEmpty ? "Press keys…" : model.liveCapturedModifiers) : isEmpty ? "Add shortcut" : pipe.shortcut)
                .font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 10).frame(height: 26)
                .background(FerroControlFill(records ? theme.accentSoft : theme.canvas, radius: theme.inputRadius, keepsColor: records))
                .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).strokeBorder(records ? theme.accent : theme.borderSubtle, lineWidth: theme.borderWidth))
                .contentShape(Rectangle())
        }
        .ferroButton()
        .help("Change the shortcut")
    }
}

private struct PipelineEditor: View {
    @Environment(\.uiTheme) private var theme
    let pipe: PipelineDefinition
    let model: FerroCaptureAppModel
    @State private var name = ""
    @State private var newStep = PipelineStepCatalog.availableSteps[0]

    private var places: [StorageProviderId] { model.providers.map(\.id).filter { $0 != .local } }
    private var place: StorageProviderId {
        let current = PipelineStepCatalog.resolveDestinationProvider(for: pipe, defaultProvider: model.defaultProvider)
        return places.contains(current) ? current : places.first ?? .googleDrive
    }
    private func placeName(_ id: StorageProviderId) -> String { model.providers.first { $0.id == id }?.displayName ?? id.rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            row("Name") {
                TextField("Name", text: $name)
                    .pipelineInput(theme).frame(maxWidth: 320)
                    .onSubmit { model.renamePipeline(id: pipe.id, name: name) }
                    .onAppear { name = pipe.name }
                    .onDisappear { model.renamePipeline(id: pipe.id, name: name) }
            }
            row("Steps") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(pipe.steps.enumerated()), id: \.offset) { index, step in stepRow(index, step) }
                    HStack(spacing: theme.spaceSm) {
                        FerroDropdown(selection: $newStep, options: PipelineStepCatalog.availableSteps,
                                      label: { PipelineStepCatalog.plainName($0) }, minWidth: 180, height: 28)
                        FerroActionButton(title: "Add step", height: 28) {
                            let isUpload = newStep == "Upload to Provider"
                            model.addPipelineStep(pipelineId: pipe.id, step: isUpload ? PipelineStepCatalog.uploadStepLabel(for: placeName(place)) : newStep)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            if pipe.uploads {
                row("Upload to") {
                    FerroDropdown(
                        selection: Binding(get: { place }, set: { model.setPipelineDestination(id: pipe.id, providerId: $0) }),
                        options: places,
                        label: { model.isProviderComingSoon($0) ? "\(placeName($0)), not available yet" : placeName($0) },
                        minWidth: 180, height: 28
                    )
                }
            }
            FerroActionButton(title: "Delete pipeline", height: 26) { model.deletePipeline(id: pipe.id) }
        }
    }

    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: theme.spaceMd) {
            Text(label).font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary).frame(width: 76, height: 28, alignment: .leading)
            content()
        }
    }

    private func stepRow(_ index: Int, _ step: String) -> some View {
        let title = PipelineStepCatalog.plainName(step)
        return HStack(spacing: 2) {
            Text("\(index + 1).  \(title)")
                .font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary)
                .frame(width: 220, height: 28, alignment: .leading)
            icon("chevron.up", "Move \(title) up", off: index == 0) { model.movePipelineStep(pipelineId: pipe.id, from: index, to: index - 1) }
            icon("chevron.down", "Move \(title) down", off: index == pipe.steps.count - 1) { model.movePipelineStep(pipelineId: pipe.id, from: index, to: index + 1) }
            icon("xmark", "Remove \(title)", off: false) { model.removePipelineStep(pipelineId: pipe.id, index: index) }
        }
    }

    private func icon(_ symbol: String, _ label: String, off: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(theme.iconFont(11, weight: .medium))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 28, height: 28).background(FerroControlFill(.clear, radius: theme.buttonRadius)).contentShape(Rectangle())
        }
        .ferroButton().ferroDisabled(off, opacity: 0.35).accessibilityLabel(label).help(label)
    }
}

private struct PipelineRules: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroCaptureAppModel
    @State private var app = ""
    @State private var title = ""
    @State private var choice = ""

    private var chosen: PipelineDefinition? { model.pipelines.first { $0.id == choice } ?? model.pipelines.first }
    private var hasCondition: Bool { !(app + title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Run after a capture").font(theme.sansFont(14, weight: .semibold)).foregroundStyle(theme.textPrimary)
                Text("A rule looks at each picture of an area, a window or a long page. The first rule that fits runs its pipeline on that picture.")
                    .font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
            }
            ForEach(model.autoPipelineRules) { rule in
                FerroDivider()
                ruleRow(rule)
            }
            FerroDivider()
            if let chosen {
                HStack(alignment: .bottom, spacing: theme.spaceMd) {
                    field("App name contains, such as Safari") { TextField("", text: $app).accessibilityLabel("App name contains").pipelineInput(theme) }
                    field("Window title contains, such as Invoice") { TextField("", text: $title).accessibilityLabel("Window title contains").pipelineInput(theme) }
                    field("Then run") {
                        FerroDropdown(selection: Binding(get: { chosen.id }, set: { choice = $0 }), options: model.pipelines.map(\.id),
                                      label: { id in model.pipelines.first { $0.id == id }?.name ?? id }, minWidth: 190, height: 30)
                    }
                    .fixedSize()
                    FerroActionButton(title: "Add rule", height: 30, horizontalPadding: 12) {
                        model.addAutoPipelineRule(appNameContains: app, windowTitleContains: title, pipelineId: chosen.id)
                        app = ""
                        title = ""
                    }
                    .ferroDisabled(!hasCondition)
                }
                if !hasCondition {
                    Text("Fill in the app name, the window title or both.").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                } else if let note = model.uploadNote(for: chosen) {
                    UploadNote(note: note.works ? ("\(note.text) The rule uploads every picture that fits, without asking.", true) : note)
                }
            } else {
                Text("Make a pipeline first.").font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
            }
        }
        .pipelinePanel(theme)
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
            content()
        }
    }

    private func ruleRow(_ rule: PipelineTriggerRule) -> some View {
        let pipeline = model.pipelines.first { $0.id == rule.pipelineId }
        return HStack(spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 4) {
                Text(condition(rule)).font(theme.labelFont(12.5, weight: .medium)).foregroundStyle(theme.textPrimary)
                if let pipeline {
                    Text(pipeline.enabled ? "Runs \(pipeline.name)." : "\(pipeline.name) is turned off, so this rule does nothing.")
                        .font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                    if let note = model.uploadNote(for: pipeline) { UploadNote(note: note) }
                } else {
                    Text("Its pipeline was deleted, so this rule does nothing.").font(theme.sansFont(12)).foregroundStyle(theme.warning)
                }
            }
            Spacer(minLength: 12)
            FerroActionButton(title: "Delete", height: 26) { model.removeAutoPipelineRule(id: rule.id) }
            FerroToggleSwitch(isOn: rule.enabled) { model.toggleAutoPipelineRule(id: rule.id) }
                .accessibilityLabel("Use the rule \(condition(rule))")
        }
    }

    private func condition(_ rule: PipelineTriggerRule) -> String {
        let title = rule.windowTitleContains.map { "the window title contains “\($0)”" }
            ?? rule.windowTitlePattern.map { "the window title matches \($0)" }
        let parts = [rule.appNameContains.map { "the app name contains “\($0)”" }, title].compactMap { $0 }
        return parts.isEmpty ? "No condition, so it never runs" : "When " + parts.joined(separator: " and ")
    }
}

private struct WatchFolderSection: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroCaptureAppModel

    private var path: String { model.watchFolderConfig.folderPath }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Collect pictures from a folder").font(theme.sansFont(14, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Text("Adds the pictures in this folder to the vault, and each new one that arrives. The files stay where they are.")
                        .font(theme.sansFont(12.5)).foregroundStyle(theme.textSecondary)
                }
                Spacer(minLength: 12)
                FerroToggleSwitch(isOn: model.isWatchingFolder) { model.setWatchFolder(path: path, on: !model.isWatchingFolder) }
                    .accessibilityLabel("Collect pictures from a folder")
                    .ferroDisabled(path.isEmpty)
            }
            HStack(spacing: theme.spaceSm) {
                Text(path.isEmpty ? "No folder chosen" : (path as NSString).abbreviatingWithTildeInPath)
                    .font(theme.sansFont(12.5)).foregroundStyle(path.isEmpty ? theme.textSecondary : theme.textPrimary)
                    .lineLimit(1).truncationMode(.middle).help(path)
                FerroActionButton(title: path.isEmpty ? "Choose folder…" : "Change…", height: 26) { model.chooseWatchFolder() }
                if !path.isEmpty, !model.isWatchingFolder {
                    FerroActionButton(title: "Add once", height: 26) { model.addWatchFolderPicturesOnce() }
                }
                Text(model.watchFolderNote).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary).lineLimit(1)
            }
        }
        .pipelinePanel(theme)
    }
}
