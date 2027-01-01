import AppKit
import AVFoundation
import FerroCaptureKit
import ImageIO
import SwiftUI

struct CaptureHubScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Capture Modes")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Launch any still, scrolling, video, or developer precision tool locally.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer(minLength: 12)
                if !model.isScreenRecordingGranted {
                    HStack(spacing: 8) {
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

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(CaptureMode.allCases) { mode in
                    let isLocked = !model.isScreenRecordingGranted && mode != .video4k
                    let isRecordingCard = mode == .video4k && model.isRecording
                    Button { handleModeTap(mode) } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: isRecordingCard ? "stop.circle.fill" : symbolForMode(mode))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle((mode == .region || isRecordingCard) ? theme.accent : theme.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill((mode == .region || isRecordingCard) ? theme.accent.opacity(0.14) : theme.elevated))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder((mode == .region || isRecordingCard) ? theme.accent : theme.borderSubtle, lineWidth: 1))
                                Spacer()
                                FerroCategoryTag(label: isRecordingCard ? "Live" : mode.categoryTag)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mode.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Text(mode.detail)
                                    .font(.system(size: 12))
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
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(theme.accent)
                                } else {
                                    let sc = model.hotkeys.shortcut(for: mode.hotkeyAction)
                                    Text(sc.isEmpty ? "Not set" : sc)
                                        .font(.system(size: 11.5, weight: .medium))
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
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(isRecordingCard ? theme.accent : theme.borderSubtle, lineWidth: 1))
                        .opacity(isLocked ? 0.76 : 1.0)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)

            // Docked Hardware Readiness Bar
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("System Audio")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() }
                }
                HStack(spacing: 6) {
                    Text("Microphone")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.micOn) { model.toggleMicrophone() }
                }
                HStack(spacing: 6) {
                    Text("Webcam")
                        .font(.system(size: 12))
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
                        .font(.system(size: 12))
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
                        .font(.system(size: 12))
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
                        .font(.system(size: 12))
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
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    FerroToggleSwitch(isOn: model.hideDesktopIcons) { model.toggleHideDesktopIcons() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
        }
        .padding(24)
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
    @State private var pendingDeleteEntry: VaultEntry?
    @State private var showRetentionSheet: Bool = false

    var body: some View {
        let entries = model.filteredVaultEntries()
        let providerOptions = ["All providers"] + model.providers.map(\.displayName)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search captures, apps, or OCR text…", text: $model.vaultQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: 240, minHeight: 28, maxHeight: 28)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                FerroDropdown(
                    selection: $model.vaultTypeFilter,
                    options: ["All types", "PNG", "MP4", "GIF", "OCR"],
                    label: { $0 },
                    minWidth: 100,
                    height: 28
                )

                FerroDropdown(
                    selection: $model.vaultProviderFilter,
                    options: providerOptions,
                    label: { $0 },
                    minWidth: 118,
                    height: 28
                )

                FerroActionButton(
                    title: model.vaultSemanticSearchEnabled ? "Semantic On" : "Semantic",
                    height: 28,
                    horizontalPadding: 8
                ) {
                    model.vaultSemanticSearchEnabled.toggle()
                }

                FerroActionButton(title: "Duplicates", height: 28, horizontalPadding: 8) {
                    model.findVaultDuplicates()
                }

                FerroActionButton(title: "Retention", height: 28, horizontalPadding: 8) {
                    model.previewRetentionPlan()
                    showRetentionSheet = true
                }

                Spacer(minLength: 4)

                FerroStatusLabel(
                    text: "\(entries.count) local · \(model.pendingUploadsCount) queued",
                    color: model.pendingUploadsCount > 0 ? theme.warning : theme.success
                )
            }
            .padding(.horizontal, 24)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            if model.isShowingDuplicates {
                HStack(spacing: 10) {
                    Text(model.duplicateClusters.isEmpty
                         ? "No near-duplicate captures detected (dHash <= 6)."
                         : "Found \(model.duplicateClusters.count) duplicate cluster(s) (\(model.duplicateClusters.reduce(0) { $0 + $1.memberIds.count }) items).")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    FerroActionButton(title: "Dismiss", height: 24, horizontalPadding: 8) {
                        model.isShowingDuplicates = false
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(theme.elevated.opacity(0.65))
                .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
            }

            if showRetentionSheet, let plan = model.retentionPlan {
                HStack(spacing: 10) {
                    Text("Retention dry-run: \(plan.candidates.count) candidate(s), \(plan.protectedCount) pinned/tagged protected, \(CaptureEngine.formatByteCount(Int(plan.reclaimableBytes))) reclaimable.")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    FerroActionButton(title: "Apply Retention", height: 24, horizontalPadding: 8) {
                        model.applyRetentionPlan()
                        showRetentionSheet = false
                    }
                    .disabled(plan.candidates.isEmpty)
                    .opacity(plan.candidates.isEmpty ? 0.5 : 1.0)
                    FerroActionButton(title: "Close", height: 24, horizontalPadding: 8) {
                        showRetentionSheet = false
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(theme.surface)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
            }

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Text("No Matching Captures")
                        .font(theme.displayFont(16))
                        .foregroundStyle(theme.textPrimary)
                    Text("Take a capture or clear your search/filter to view items in your offline Local Vault.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 296), spacing: 12)], spacing: 12) {
                        ForEach(entries) { entry in
                            vaultCard(entry)
                        }
                    }
                    .padding(24)
                }
            }

            if let activePipe = model.pipelines.first(where: \.enabled) ?? model.pipelines.first {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text("Active Pipeline: \(activePipe.name)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            FerroStatusLabel(
                                text: activePipe.enabled ? "Enabled" : "Paused",
                                color: activePipe.enabled ? theme.success : theme.textMuted
                            )
                            Spacer()
                            FerroActionButton(title: "Run Now", height: 26) {
                                model.runPipeline(activePipe)
                            }
                            FerroActionButton(title: "Configure Steps", height: 26) {
                                model.navigate("pipelines")
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(activePipe.steps.enumerated()), id: \.offset) { idx, step in
                                    if idx > 0 {
                                        Text("→").foregroundStyle(theme.textMuted).font(.system(size: 11))
                                    }
                                    Text("\(idx + 1). \(step)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(idx == 0 ? theme.accent : theme.borderSubtle, lineWidth: 1))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog(
            pendingDeleteEntry.map { "Delete \"\($0.fileName)\"?" } ?? "Delete Capture?",
            isPresented: Binding(
                get: { pendingDeleteEntry != nil },
                set: { if !$0 { pendingDeleteEntry = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingDeleteEntry {
                Button("Delete & Move to Trash", role: .destructive) {
                    model.deleteVaultEntry(target, deleteFile: true)
                    pendingDeleteEntry = nil
                }
                Button("Remove from Vault Only") {
                    model.deleteVaultEntry(target, deleteFile: false)
                    pendingDeleteEntry = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteEntry = nil
            }
        } message: {
            Text("Choose whether to move the file on disk to Trash or only remove it from the Vault index.")
        }
    }

    private func vaultCard(_ entry: VaultEntry) -> some View {
        let dims = entry.width > 0 && entry.height > 0 ? "\(entry.width) × \(entry.height)" : "Auto"
        let kb = max(1, entry.byteCount / 1024)
        let sizeText = kb >= 1024 ? String(format: "%.1f MB", Double(kb) / 1024.0) : "\(kb) KB"
        let providerLabel = entry.providerId == .local ? "Local Only" : (model.providers.first { $0.id == entry.providerId }?.displayName ?? entry.providerId.rawValue)
        let isPlayable = entry.mediaType == .video || entry.mediaType == .gif

        return VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                vaultThumbnail(entry, isPlayable: isPlayable)
                    .frame(height: 132)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.76), .black.opacity(0.94)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)

                Text("\(dims) · \(sizeText)")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 7)
            }
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            VStack(alignment: .leading, spacing: 8) {
                Text(entry.fileName)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack {
                    FerroStatusLabel(
                        text: providerLabel,
                        color: entry.providerId == .local ? theme.textMuted : theme.success
                    )
                    Spacer()
                    FerroCategoryTag(label: entry.mediaType.rawValue.uppercased())
                }

                HStack(spacing: 6) {
                    FerroActionButton(title: "Edit", height: 24, horizontalPadding: 8) {
                        model.openEntryInStudio(entry)
                    }
                    if entry.mediaType == .image {
                        FerroActionButton(title: "Diff", height: 24, horizontalPadding: 7) {
                            model.openVisualDiffWithPrevious(for: entry)
                        }
                    }
                    Spacer(minLength: 4)
                    if entry.mediaType == .ocr {
                        FerroActionButton(title: "Copy Text", height: 24, horizontalPadding: 8) {
                            model.copyVaultEntryText(entry)
                        }
                    } else {
                        FerroActionButton(title: "Pin", height: 24, horizontalPadding: 8) {
                            model.pinVaultEntry(entry)
                        }
                    }
                    FerroActionButton(title: "Copy Link", height: 24, horizontalPadding: 8) {
                        model.copyVaultEntryLink(entry)
                    }
                    VaultUploadButton(entry: entry, model: model)
                    VaultMoreMenuButton(
                        entry: entry,
                        onReveal: { model.revealVaultEntry(entry) },
                        onRequestDelete: { pendingDeleteEntry = entry }
                    )
                }
                .padding(.top, 2)
            }
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
        .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
    }

    @ViewBuilder
    private func vaultThumbnail(_ entry: VaultEntry, isPlayable: Bool) -> some View {
        AsyncVaultThumbnailView(
            entry: entry,
            isPlayable: isPlayable,
            gradientColors: thumbnailGradient(for: entry.mediaType),
            accentColor: theme.accent
        )
    }

    private func thumbnailGradient(for mediaType: MediaType) -> [Color] {
        switch mediaType {
        case .image: return [Color(ferroHex: "#1c2434"), Color(ferroHex: "#3a1b24")]
        case .video: return [Color(ferroHex: "#141d31"), Color(ferroHex: "#1f2e4c")]
        case .gif: return [Color(ferroHex: "#20172d"), Color(ferroHex: "#151926")]
        case .ocr: return [Color(ferroHex: "#172722"), Color(ferroHex: "#131924")]
        }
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
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Post-Capture Pipelines")
                            .font(theme.displayFont(15))
                            .foregroundStyle(theme.textPrimary)
                        Text("Composable rule chains runnable from hotkeys, tray menu, CLI, or MCP.")
                            .font(.system(size: 12))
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
                            .font(.system(size: 12))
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
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroCategoryTag(label: "\(model.autoPipelineRules.count) rules")
                    }
                    HStack(spacing: 8) {
                        TextField("Rule name…", text: $newRuleName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                        TextField("App name…", text: $newRuleApp)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(width: 140, height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                        TextField("Window regex…", text: $newRuleWindow)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .frame(width: 150, height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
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
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        ForEach(model.autoPipelineRules) { rule in
                            HStack(spacing: 10) {
                                Text(rule.name)
                                    .font(.system(size: 12.5, weight: .medium))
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
                .padding(16)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                // Watch Folder Auto-Ingest
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Watch Folder Auto-Ingest")
                            .font(.system(size: 13.5, weight: .semibold))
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
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    if let report = model.watchFolderReport {
                        Text("Last scan: \(report.ingestedEntryIds.count) ingested · \(report.skippedDuplicateCount) deduplicated · \(report.piiFindingCount) PII findings")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textSecondary)
                    } else {
                        Text("Drops matching PNG/JPEG/WebP/HEIC/TIFF/GIF files into the Vault with SHA-256 deduplication and PII scrubbing.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                // Event Bus (`events.jsonl`)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Lifecycle Event Bus (events.jsonl)")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        FerroActionButton(title: "Refresh", height: 26, horizontalPadding: 10) {
                            model.reloadLifecycleEvents()
                        }
                    }
                    if model.recentLifecycleEvents.isEmpty {
                        Text("No lifecycle events recorded yet. Shell/interpreter hooks are blocked by default; only allowlisted executables run.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        ForEach(model.recentLifecycleEvents.suffix(5).reversed(), id: \.eventId) { ev in
                            HStack(spacing: 10) {
                                Text(ev.kind.rawValue)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.accent)
                                Text(ev.summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
            .padding(24)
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

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("Pipeline name…", text: $nameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: 260, minHeight: 28, maxHeight: 28)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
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
                            .font(.system(size: 10.5))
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
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(isRecording ? theme.accent.opacity(0.16) : theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(isRecording ? theme.accent : (pipe.enabled && regState?.isConflict == true ? theme.danger : theme.borderSubtle), lineWidth: 1))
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
                    HStack(spacing: 8) {
                        if idx > 0 {
                            Text("→").foregroundStyle(theme.textMuted)
                        }
                        HStack(spacing: 6) {
                            Text("\(idx + 1). \(step)")
                                .font(.system(size: 12))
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
                    .font(.system(size: 11, weight: .semibold))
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
                        .font(.system(size: 11, weight: .semibold))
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
        .padding(16)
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
    let isPlayable: Bool
    let gradientColors: [Color]
    let accentColor: Color

    @State private var loadedCGImage: CGImage?

    var body: some View {
        ZStack {
            if let cg = loadedCGImage {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LinearGradient(
                    colors: gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.18)).frame(width: 110, height: 5)
                    RoundedRectangle(cornerRadius: 2).fill(accentColor.opacity(0.55)).frame(width: 155, height: 4)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.12), lineWidth: 1).frame(height: 28)
                        RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.12), lineWidth: 1).frame(height: 28)
                    }
                    Spacer()
                }
                .padding(14)
            }
            if isPlayable {
                Circle()
                    .fill(Color.black.opacity(0.62))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                    .frame(width: 34, height: 34)
                    .overlay(Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white))
            }
        }
        .task(id: entry.filePath ?? entry.id) {
            guard let path = entry.filePath else {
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

private struct VaultMoreMenuButton: View {
    @Environment(\.uiTheme) private var theme
    let entry: VaultEntry
    let onReveal: () -> Void
    let onRequestDelete: () -> Void
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            Text("⋯")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusSm)
                        .strokeBorder(isOpen ? theme.borderStrong : theme.borderSubtle, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("More actions for \(entry.fileName)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    isOpen = false
                    onReveal()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                        Text("Reveal in Finder")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: 156, minHeight: 26, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle().fill(theme.borderSubtle).frame(height: 1).padding(.vertical, 2)

                Button {
                    isOpen = false
                    onRequestDelete()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.danger)
                        Text("Delete…")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.danger)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: 156, minHeight: 26, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(6)
            .background(theme.surface)
        }
    }
}

private struct VaultUploadButton: View {
    @Environment(\.uiTheme) private var theme
    let entry: VaultEntry
    @Bindable var model: FerroCaptureAppModel
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 3) {
                Text("Upload")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Text("▾")
                    .font(.system(size: 9))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSm)
                    .strokeBorder(isOpen ? theme.borderStrong : theme.borderSubtle, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Upload Destination")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)

                ForEach(model.providers.filter { $0.id != .local }) { provider in
                    let isComingSoon = model.isProviderComingSoon(provider.id)
                    Button {
                        model.uploadVaultEntry(entry, to: provider.id)
                        isOpen = false
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(model.connectedProviders.contains(provider.id) ? theme.success : theme.textMuted)
                                .frame(width: 6, height: 6)
                            Text(provider.displayName)
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 10)
                            if isComingSoon {
                                Text("Coming Soon")
                                    .font(theme.monoFont(9.5))
                                    .foregroundStyle(theme.textMuted)
                            } else if provider.id == model.defaultProvider {
                                Text("Default")
                                    .font(theme.monoFont(9.5))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(minWidth: 170, minHeight: 26, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isComingSoon)
                    .opacity(isComingSoon ? 0.55 : 1.0)
                }
            }
            .padding(6)
            .background(theme.surface)
        }
    }
}
