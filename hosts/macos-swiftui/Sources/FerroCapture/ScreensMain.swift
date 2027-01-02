import AppKit
import AVFoundation
import FerroCaptureKit
import ImageIO
import SwiftUI

struct CaptureHubScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: theme.spaceMd), count: 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: theme.spaceMd) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Capture Modes")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Launch any still, scrolling, video, or developer precision tool locally.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer(minLength: 12)
                if !model.isScreenRecordingGranted {
                    HStack(spacing: theme.spaceSm) {
                        FerroStatusLabel(
                            text: "Screen Recording needed",
                            color: theme.warning
                        )
                        FerroActionButton(title: "Setup Permissions", height: 24, horizontalPadding: 10) {
                            model.openPermissionsSheet(actionTitle: "Screen Capture")
                        }
                    }
                } else {
                    Text(model.statusNotice.isEmpty ? "ferro-capture-core · macOS ScreenCaptureKit + Vision" : model.statusNotice)
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }

            // The cards scroll when a theme's spacing makes them taller than the window.
            ScrollView {
                LazyVGrid(columns: columns, spacing: theme.spaceMd) {
                    ForEach(CaptureMode.allCases) { mode in
                        let isLocked = !model.isScreenRecordingGranted && mode != .video4k
                        let isRecordingCard = mode == .video4k && model.isRecording
                        Button { handleModeTap(mode) } label: {
                            VStack(alignment: .leading, spacing: theme.spaceMd) {
                                HStack {
                                    Image(systemName: isRecordingCard ? "stop.circle.fill" : symbolForMode(mode))
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle((mode == .region || isRecordingCard) ? theme.accent : theme.textPrimary)
                                        .frame(width: 34, height: 34)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill((mode == .region || isRecordingCard) ? theme.accentSoft : theme.elevated))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder((mode == .region || isRecordingCard) ? theme.accent : theme.borderSubtle, lineWidth: 1))
                                    Spacer()
                                    FerroCategoryTag(label: isRecordingCard ? "Live" : mode.categoryTag)
                                }
                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    Text(mode.title)
                                        .font(theme.sansFont(14, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                    Text(mode.detail)
                                        .font(theme.sansFont(12))
                                        .foregroundStyle(theme.textSecondary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 5) {
                                    if isLocked {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.warning)
                                    }
                                    if isRecordingCard {
                                        Text("Recording · Click to Stop")
                                            .font(theme.sansFont(11.5, weight: .semibold))
                                            .foregroundStyle(theme.accentText)
                                    } else {
                                        let sc = model.hotkeys.shortcut(for: mode.hotkeyAction)
                                        Text(sc.isEmpty ? "Not set" : sc)
                                            .font(theme.sansFont(11.5, weight: .medium))
                                            .foregroundStyle(theme.textMuted)
                                    }
                                    Spacer()
                                    Text(mode.formatHint)
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.top, 8)
                                .overlay(alignment: .top) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                            }
                            .padding(theme.spaceLg)
                            .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(isRecordingCard ? theme.accent : theme.borderSubtle, lineWidth: 1))
                            .opacity(isLocked ? 0.76 : 1.0)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Docked Hardware Readiness Bar
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("System Audio")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() }
                }
                HStack(spacing: 6) {
                    Text("Microphone")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.micOn) { model.toggleMicrophone() }
                }
                HStack(spacing: 6) {
                    Text("Webcam")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroDropdown(
                        selection: Binding(
                            get: { model.webcamMode },
                            set: { model.setWebcamMode($0) }
                        ),
                        options: ["Circle", "Rounded", "Off"],
                        label: { $0 },
                        minWidth: 84,
                        height: 28
                    )
                }
                HStack(spacing: 6) {
                    Text("Replay")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroDropdown(
                        selection: Binding(
                            get: { model.replaySeconds },
                            set: { model.setReplaySeconds($0) }
                        ),
                        options: [30, 60, 120, 0],
                        label: { $0 == 0 ? "Off" : "\($0) s" },
                        minWidth: 64,
                        height: 28
                    )
                }
                HStack(spacing: 6) {
                    Text("Countdown")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroDropdown(
                        selection: $model.countdownSeconds,
                        options: [0, 3, 5, 10],
                        label: { $0 == 0 ? "Off" : "\($0) s" },
                        minWidth: 64,
                        height: 28
                    )
                }
                HStack(spacing: 6) {
                    Text("Window Lock")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroDropdown(
                        selection: Binding<Int>(
                            get: { model.lockedWindowID ?? 0 },
                            set: { model.lockedWindowID = $0 == 0 ? nil : $0 }
                        ),
                        options: [0] + model.availableWindows.map(\.id),
                        label: { id in
                            if id == 0 { return "Display" }
                            return model.availableWindows.first { $0.id == id }.map { "\($0.ownerName)" } ?? "Win \(id)"
                        },
                        minWidth: 88,
                        height: 28
                    )
                    .onAppear { model.refreshAvailableWindows() }
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text("Hide desktop icons")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.hideDesktopIcons) { model.toggleHideDesktopIcons() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
        }
        // The hardware bar needs this width in the smallest window.
        .padding(.horizontal, 24)
        .padding(.vertical, theme.spaceXl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func handleModeTap(_ mode: CaptureMode) {
        switch mode.hubRoute {
        case .captureRegion: model.triggerCapture(mode: "region")
        case .captureWindow: model.triggerCapture(mode: "window")
        case .captureDisplay: model.triggerCapture(mode: "display")
        case .scrollStitch: model.triggerScrollStitch()
        case .openVideoStudio:
            if model.isRecording {
                model.toggleRecordingState()
            } else {
                model.navigate("studio_video")
            }
        case .captureGif: model.captureRegionGifOrExport()
        case .saveReplay: model.saveRollingReplay()
        case .directOcrQr: model.triggerDirectOcrCapture()
        case .pixelRuler: model.openPixelRulerOverlay()
        }
    }

    private func symbolForMode(_ mode: CaptureMode) -> String {
        switch mode {
        case .region: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        case .scroll2d: return "arrow.up.and.down.text.horizontal"
        case .video4k: return "video"
        case .gifWebp: return "play.circle"
        case .replaySave: return "arrow.counterclockwise"
        case .ocrDirect: return "text.viewfinder"
        case .rulerEyedropper: return "ruler"
        }
    }
}

struct VaultScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        VaultLibrary(model: model, state: model.workspace)
            .task {
                model.workspace.loadViews(in: URL(fileURLWithPath: model.localVaultPath))
                while !Task.isCancelled {
                    model.refreshLibrary()
                    do { try await Task.sleep(for: .seconds(2)) } catch { break }
                }
            }
            .task(id: model.workspace.filter) {
                if !model.workspace.filter.query.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                }
                await model.refreshVaultResults()
            }
            .task(id: model.workspace.catalogVersion) { await model.refreshVaultResults() }
    }
}

struct VaultResultCell: View {
    @Environment(\.uiTheme) private var theme
    let hit: VaultHit
    @Bindable var model: FerroCaptureAppModel
    @Bindable var state: VaultWorkspace
    let grid: Bool
    @State private var available: Bool?
    @State private var requestDelete = false

    private var entry: VaultEntry { hit.entry }
    private var selected: Bool { state.selected.contains(hit.id) }
    private var detail: String {
        let kind = switch entry.mediaType {
        case .image: "Image"
        case .video: "Video"
        case .ocr: "Text capture"
        case .gif: "GIF"
        }
        let date = entry.vaultDate.formatted(date: .abbreviated, time: .shortened)
        let detail = entry.friendlyTitle.hasSuffix(" · \(entry.appName)") ? date : "\(entry.appName) · \(date)"
        if grid { return "\(entry.appName) · \(entry.vaultDate.formatted(date: .omitted, time: .standard))" }
        return "\(kind) · \(detail)"
    }

    private var thumbnail: some View {
        AsyncVaultThumbnailView(entry: entry)
            .frame(width: grid ? nil : 94, height: grid ? 118 : 58)
            .frame(maxWidth: grid ? .infinity : 94)
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
            .accessibilityHidden(true)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if entry.isKept { Image(systemName: "bookmark.fill").accessibilityLabel("Kept") }
                Text(entry.friendlyTitle).font(theme.sansFont(13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
            }
            Text(detail).font(theme.sansFont(11.5)).foregroundStyle(theme.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            if available == false {
                Text("File unavailable").font(theme.sansFont(10)).foregroundStyle(theme.warning)
            } else if state.processing.contains(entry.id) {
                Text("Reading text…").font(theme.sansFont(10)).foregroundStyle(theme.textSecondary)
            } else if !hit.reason.isEmpty {
                Text(hit.reason).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary).lineLimit(1).help(hit.reason)
            } else if let name = entry.sessionName {
                Text(name).font(theme.sansFont(10)).foregroundStyle(theme.textSecondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selection: some View {
        Toggle("Select \(entry.title)", isOn: Binding(get: { selected }, set: { _ in state.toggle(hit.id) }))
            .toggleStyle(.checkbox).labelsHidden().accessibilityLabel("Select \(entry.title)")
    }

    var body: some View {
        Group {
            if grid {
                VStack(alignment: .leading, spacing: 10) {
                    thumbnail
                    HStack { selection; labels }
                }
            } else {
                HStack(spacing: theme.spaceMd) { selection; thumbnail; labels }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(theme.textPrimary)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(selected ? theme.elevated : theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(selected ? theme.borderStrong : theme.borderSubtle))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { state.select(hit.id); state.showFullPreview = available == true }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) { state.toggle(hit.id) } else { state.select(hit.id) }
        }
        .contextMenu {
            if available == true {
                Button("Open in Studio") { model.openEntryInStudio(entry) }
                Button("Reveal in Finder") { model.revealVaultEntry(entry) }
                Button("Copy path") { model.copyVaultPath(entry) }
            }
            if !entry.ocrText.isEmpty { Button("Copy text") { model.copyVaultEntryText(entry) } }
            Button("Ask AI") { state.select(entry.id); model.askVault([entry]) }
            Divider()
            Button("Delete…", role: .destructive) { requestDelete = true }
        }
        .confirmationDialog("Remove \(entry.title)?", isPresented: $requestDelete, titleVisibility: .visible) {
            Button("Remove from Vault only") { model.deleteVaultEntry(entry, deleteFile: false) }
            if available == true && !entry.isLinked && !entry.isKept {
                Button("Move to Trash", role: .destructive) { model.deleteVaultEntry(entry) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: entry.revision) { available = entry.availableURL != nil }
    }

}

struct PipelinesScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel
    @State private var newRuleName: String = ""
    @State private var newRuleApp: String = ""
    @State private var newRuleWindow: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spaceLg) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Post-Capture Pipelines")
                            .font(theme.displayFont(15))
                            .foregroundStyle(theme.textPrimary)
                        Text("Composable rule chains runnable from hotkeys, tray menu, CLI, or MCP.")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    FerroCategoryTag(label: "Rule Chains")
                    FerroActionButton(title: "+ New Pipeline", height: 28, isPrimary: true) {
                        model.addCustomPipeline()
                    }
                }

                if model.pipelines.isEmpty {
                    VStack(spacing: 10) {
                        Text("No Pipelines Configured")
                            .font(theme.displayFont(15))
                            .foregroundStyle(theme.textPrimary)
                        Text("Create a pipeline to chain capture, OCR, secret redaction, local save, and upload actions.")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                } else {
                    ForEach(model.pipelines) { pipe in
                        PipelineBuilderCard(pipe: pipe, model: model)
                    }
                }

                // Auto-Triggers (App / Window)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Auto-Triggers (App / Window)")
                            .font(theme.sansFont(13.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroCategoryTag(label: "\(model.autoPipelineRules.count) rules")
                    }
                    HStack(spacing: theme.spaceSm) {
                        TextField("Rule name…", text: $newRuleName)
                            .textFieldStyle(.plain)
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .ferroField()
                        TextField("App name…", text: $newRuleApp)
                            .textFieldStyle(.plain)
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(width: 140, height: 28)
                            .ferroField()
                        TextField("Window regex…", text: $newRuleWindow)
                            .textFieldStyle(.plain)
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(width: 150, height: 28)
                            .ferroField()
                        FerroActionButton(title: "Add Trigger", height: 28, horizontalPadding: 10) {
                            let targetId = model.pipelines.first?.id ?? "share-safe-capture"
                            model.addAutoPipelineRule(
                                name: newRuleName,
                                appNameContains: newRuleApp,
                                windowTitlePattern: newRuleWindow,
                                pipelineId: targetId
                            )
                            newRuleName = ""
                            newRuleApp = ""
                            newRuleWindow = ""
                        }
                    }
                    if model.autoPipelineRules.isEmpty {
                        Text("No context triggers configured yet. Match apps or window titles to run pipelines automatically.")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        ForEach(model.autoPipelineRules) { rule in
                            HStack(spacing: 10) {
                                Text(rule.name)
                                    .font(theme.sansFont(12.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                if let app = rule.appNameContains {
                                    Text(app).font(theme.monoFont(11)).foregroundStyle(theme.textSecondary)
                                }
                                if let pat = rule.windowTitlePattern {
                                    Text(pat).font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                                }
                                Spacer()
                                FerroToggleSwitch(isOn: rule.enabled) {
                                    model.toggleAutoPipelineRule(id: rule.id)
                                }
                                FerroActionButton(title: "Delete", height: 24, horizontalPadding: 8) {
                                    model.removeAutoPipelineRule(id: rule.id)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(theme.spaceLg)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                // Watch Folder Auto-Ingest
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Watch Folder Auto-Ingest")
                            .font(theme.sansFont(13.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroToggleSwitch(isOn: model.watchFolderConfig.enabled) {
                            model.watchFolderConfig.enabled.toggle()
                        }
                        FerroActionButton(title: "Scan Now", height: 26, horizontalPadding: 10) {
                            model.scanWatchFolderNow()
                        }
                    }
                    TextField("Watch folder path…", text: $model.watchFolderConfig.folderPath)
                        .textFieldStyle(.plain)
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .ferroField()
                    if let report = model.watchFolderReport {
                        Text("Last scan: \(report.ingestedEntryIds.count) ingested · \(report.skippedDuplicateCount) deduplicated · \(report.piiFindingCount) PII findings")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textSecondary)
                    } else {
                        Text("Drops matching PNG/JPEG/WebP/HEIC/TIFF/GIF files into the Vault with SHA-256 deduplication and PII scrubbing.")
                            .font(theme.sansFont(11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(theme.spaceLg)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                // Event Bus (`events.jsonl`)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Lifecycle Event Bus (events.jsonl)")
                            .font(theme.sansFont(13.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroActionButton(title: "Refresh", height: 26, horizontalPadding: 10) {
                            model.reloadLifecycleEvents()
                        }
                    }
                    if model.recentLifecycleEvents.isEmpty {
                        Text("No lifecycle events recorded yet. Shell/interpreter hooks are blocked by default; only allowlisted executables run.")
                            .font(theme.sansFont(11.5))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        VStack(alignment: .leading, spacing: theme.spaceSm) {
                            ForEach(model.recentLifecycleEvents.suffix(5).reversed(), id: \.eventId) { ev in
                                HStack(spacing: 10) {
                                    Text(ev.kind.rawValue)
                                        .foregroundStyle(theme.terminalBlue)
                                    Text(ev.summary)
                                        .foregroundStyle(theme.terminalFg)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                }
                            }
                        }
                        .font(theme.monoFont(11))
                        .padding(theme.spaceMd)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.terminalBg))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                }
                .padding(theme.spaceLg)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
            .padding(theme.spaceXl)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct PipelineStepFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + horizontalSpacing + size.width > maxWidth {
                totalWidth = max(totalWidth, currentX)
                currentX = size.width
                currentY += rowHeight + verticalSpacing
                rowHeight = size.height
            } else {
                currentX = currentX == 0 ? size.width : currentX + horizontalSpacing + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        totalWidth = max(totalWidth, currentX)
        return CGSize(width: maxWidth.isFinite ? maxWidth : totalWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX: CGFloat = bounds.minX
        var currentY: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + horizontalSpacing + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            if currentX > bounds.minX {
                currentX += horizontalSpacing
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct PipelineBuilderCard: View {
    @Environment(\.uiTheme) private var theme
    let pipe: PipelineDefinition
    @Bindable var model: FerroCaptureAppModel

    @State private var nameDraft: String
    @State private var selectedNewStep: String = PipelineStepCatalog.availableSteps.first ?? "Offline Vision OCR"

    init(pipe: PipelineDefinition, model: FerroCaptureAppModel) {
        self.pipe = pipe
        self.model = model
        self._nameDraft = State(initialValue: pipe.name)
    }

    var body: some View {
        let uploadProviders = model.providers.filter { $0.id != .local }
        let selectedProvider = PipelineStepCatalog.resolveDestinationProvider(
            for: pipe,
            defaultProvider: model.defaultProvider
        )
        let providerBinding = Binding<StorageProviderId>(
            get: { uploadProviders.contains(where: { $0.id == selectedProvider }) ? selectedProvider : (uploadProviders.first?.id ?? .oneDrive) },
            set: { model.setPipelineDestination(id: pipe.id, providerId: $0) }
        )

        return VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(spacing: 10) {
                TextField("Pipeline name…", text: $nameDraft)
                    .textFieldStyle(.plain)
                    .font(theme.sansFont(13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: 260, minHeight: 28, maxHeight: 28)
                    .ferroField()
                    .onSubmit {
                        model.renamePipeline(id: pipe.id, name: nameDraft)
                    }
                    .onChange(of: pipe.name) { _, newValue in
                        if nameDraft != newValue { nameDraft = newValue }
                    }

                if nameDraft.trimmingCharacters(in: .whitespacesAndNewlines) != pipe.name {
                    FerroActionButton(title: "Save Name", height: 24, horizontalPadding: 8) {
                        model.renamePipeline(id: pipe.id, name: nameDraft)
                    }
                }

                FerroStatusLabel(
                    text: pipe.enabled ? "Enabled" : "Paused",
                    color: pipe.enabled ? theme.success : theme.textMuted
                )

                Spacer()

                let isRecording = model.recordingPipelineHotkeyId == pipe.id
                let isEmptyShortcut = pipe.shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let regState = model.pipelineHotkeyStates[pipe.id]
                HStack(spacing: 5) {
                    if pipe.enabled, let regState, regState.isConflict, !isRecording {
                        Text(regState.shortLabel)
                            .font(theme.sansFont(10.5))
                            .foregroundStyle(theme.danger)
                            .lineLimit(1)
                    }
                    Button {
                        if isRecording {
                            model.cancelHotkeyCapture()
                        } else {
                            model.beginPipelineHotkeyCapture(for: pipe.id)
                        }
                    } label: {
                        let captureLabel = model.liveCapturedModifiers.isEmpty ? "Press keys…" : model.liveCapturedModifiers
                        Text(isRecording ? captureLabel : (isEmptyShortcut ? "Not set" : pipe.shortcut))
                            .font(theme.monoFont(11))
                            .foregroundStyle(isEmptyShortcut && !isRecording ? theme.textMuted : theme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: theme.inputRadius).fill(isRecording ? theme.accentSoft : (pipe.enabled && regState?.isConflict == true ? theme.dangerSoft : theme.canvas)))
                            .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).strokeBorder(isRecording ? theme.accent : (pipe.enabled && regState?.isConflict == true ? theme.danger : theme.borderSubtle), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Click to rebind shortcut · Delete clears · Esc cancels")

                    if !isEmptyShortcut && !isRecording {
                        Button {
                            model.clearPipelineShortcut(id: pipe.id)
                        } label: {
                            Text("×")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 18, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear \(pipe.name) shortcut")
                        .help("Clear shortcut")
                    }
                }

                FerroActionButton(title: "Run Now", height: 26, horizontalPadding: 10) {
                    model.runPipeline(pipe)
                }

                FerroActionButton(title: "Delete", height: 26, horizontalPadding: 8) {
                    model.deletePipeline(id: pipe.id)
                }

                FerroToggleSwitch(isOn: pipe.enabled) {
                    model.togglePipelineEnabled(pipe.id)
                }
            }

            PipelineStepFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(pipe.steps.enumerated()), id: \.offset) { idx, step in
                    HStack(spacing: theme.spaceSm) {
                        if idx > 0 {
                            Text("→").foregroundStyle(theme.textMuted)
                        }
                        HStack(spacing: 6) {
                            Text("\(idx + 1). \(step)")
                                .font(theme.sansFont(12))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)

                            HStack(spacing: 2) {
                                Button {
                                    model.movePipelineStep(pipelineId: pipe.id, from: idx, to: idx - 1)
                                } label: {
                                    Text("←")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(idx > 0 ? theme.textSecondary : theme.textMuted.opacity(0.4))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)
                                .help("Move step left")

                                Button {
                                    model.movePipelineStep(pipelineId: pipe.id, from: idx, to: idx + 1)
                                } label: {
                                    Text("→")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(idx < pipe.steps.count - 1 ? theme.textSecondary : theme.textMuted.opacity(0.4))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx >= pipe.steps.count - 1)
                                .help("Move step right")

                                Button {
                                    model.removePipelineStep(pipelineId: pipe.id, index: idx)
                                } label: {
                                    Text("×")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .help("Remove step")
                            }
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 5)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(idx == 0 ? theme.accent : theme.borderSubtle, lineWidth: 1))
                    }
                }
            }

            HStack(spacing: 10) {
                Text("Add Step")
                    .font(theme.sansFont(11, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)

                FerroDropdown(
                    selection: $selectedNewStep,
                    options: PipelineStepCatalog.availableSteps,
                    label: { $0 },
                    minWidth: 188,
                    height: 26
                )

                FerroActionButton(title: "Add", height: 26, horizontalPadding: 10) {
                    let stepToAdd: String
                    if selectedNewStep == "Upload to Provider" {
                        let pName = model.providers.first { $0.id == providerBinding.wrappedValue }?.displayName ?? providerBinding.wrappedValue.rawValue
                        stepToAdd = PipelineStepCatalog.uploadStepLabel(for: pName)
                    } else {
                        stepToAdd = selectedNewStep
                    }
                    model.addPipelineStep(pipelineId: pipe.id, step: stepToAdd)
                }

                Spacer()

                if !uploadProviders.isEmpty {
                    Text("Upload Target")
                        .font(theme.sansFont(11, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)

                    FerroDropdown(
                        selection: providerBinding,
                        options: uploadProviders.map(\.id),
                        label: { id in model.providers.first { $0.id == id }?.displayName ?? id.rawValue },
                        minWidth: 148,
                        height: 26
                    )
                }
            }
            .padding(.top, 2)
        }
        .padding(theme.spaceLg)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }
}

final class VaultThumbnailCache: @unchecked Sendable {
    static let shared = VaultThumbnailCache()

    private final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let lock = NSLock()
    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.countLimit = 128
        return c
    }()

    private init() {}

    func image(forPath path: String) -> CGImage? {
        lock.withLock {
            cache.object(forKey: path as NSString)?.image
        }
    }

    func set(_ image: CGImage, forPath path: String) {
        lock.withLock {
            cache.setObject(CGImageBox(image), forKey: path as NSString)
        }
    }

    func remove(forPath path: String) {
        lock.withLock {
            cache.removeObject(forKey: path as NSString)
        }
    }

    func evictAll() {
        lock.withLock {
            cache.removeAllObjects()
        }
    }

    nonisolated static func generateThumbnail(atPath path: String, mediaType: MediaType, maxPixelSize: Int = 512) async -> CGImage? {
        if let cached = shared.image(forPath: path) {
            return cached
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let cg: CGImage?
        switch mediaType {
        case .video:
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            if #available(macOS 15.0, *) {
                cg = (try? await generator.image(at: .zero))?.image
            } else {
                cg = try? generator.copyCGImage(at: .zero, actualTime: nil)
            }
        case .image, .gif, .ocr:
            cg = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
        }
        if let cg {
            shared.set(cg, forPath: path)
        }
        return cg
    }
}

private struct AsyncVaultThumbnailView: View {
    let entry: VaultEntry
    @Environment(\.uiTheme) private var theme

    @State private var loadedCGImage: CGImage?

    var body: some View {
        ZStack {
            if let cg = loadedCGImage {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                theme.elevated
                Image(systemName: entry.availableURL == nil ? "doc.questionmark" : entry.mediaType == .video ? "film" : "photo")
                    .font(.title2).foregroundStyle(theme.textMuted)
            }

        }
        .task(id: entry.filePath ?? entry.id) {
            guard let path = entry.availableURL?.path else {
                loadedCGImage = nil
                return
            }
            if let cached = VaultThumbnailCache.shared.image(forPath: path) {
                loadedCGImage = cached
                return
            }
            let generated = await VaultThumbnailCache.generateThumbnail(atPath: path, mediaType: entry.mediaType)
            if !Task.isCancelled {
                loadedCGImage = generated
            }
        }
    }
}
