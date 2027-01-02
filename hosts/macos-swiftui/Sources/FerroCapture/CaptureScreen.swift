import FerroCaptureKit
import SwiftUI

/// The first screen: what you can capture, what a recording includes, and what you captured last.
struct CaptureHubScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private static let latestWidth: CGFloat = 272

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceLg) {
            header
            HStack(alignment: .top, spacing: theme.spaceXl) {
                ScrollView {
                    VStack(alignment: .leading, spacing: theme.spaceXl) {
                        CaptureGroup(title: "Pictures", modes: [.region, .window, .display, .scroll2d], columns: 4, model: model)
                        VStack(alignment: .leading, spacing: theme.spaceMd) {
                            CaptureGroup(title: "Video", modes: [.video4k, .gifWebp, .replaySave], columns: 3, model: model)
                            RecordingOptions(model: model)
                        }
                        CaptureGroup(title: "Tools", modes: [.ocrDirect, .rulerEyedropper], columns: 2, model: model)
                        desktopIcons
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                LatestCaptures(model: model).frame(width: Self.latestWidth)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, theme.spaceXl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.refreshMacState() }
    }

    private var header: some View {
        HStack(spacing: theme.spaceMd) {
            Text("What do you want to capture?")
                .ferroHeading(18)
                .foregroundStyle(theme.textPrimary)
            Spacer(minLength: 12)
            if !model.isScreenRecordingGranted {
                FerroStatusLabel(text: "macOS does not let FerroCapture see the screen yet", color: theme.warning)
                FerroActionButton(title: "Allow it…", height: 28, isPrimary: true, horizontalPadding: 12) {
                    model.openPermissionsSheet(actionTitle: "Screen Capture")
                }
            } else if !model.statusNotice.isEmpty {
                Text(model.statusNotice)
                    .font(theme.sansFont(12))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.statusNotice)
            }
        }
        .frame(minHeight: 28)
    }

    private var desktopIcons: some View {
        HStack(spacing: theme.spaceSm) {
            FerroToggleSwitch(isOn: model.hideDesktopIcons) { model.toggleHideDesktopIcons() }
                .accessibilityLabel("Hide desktop icons")
            Text("Hide desktop icons").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary)
            Text("Stays until you change it. Finder restarts.").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
        }
    }
}

private struct CaptureGroup: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    let modes: [CaptureMode]
    let columns: Int
    let model: FerroCaptureAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceSm) {
            Text(title).font(theme.sansFont(13, weight: .semibold)).foregroundStyle(theme.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: theme.spaceMd), count: columns), spacing: theme.spaceMd) {
                ForEach(modes) { CaptureCard(mode: $0, model: model) }
            }
        }
    }
}

private struct CaptureCard: View {
    @Environment(\.uiTheme) private var theme
    let mode: CaptureMode
    let model: FerroCaptureAppModel
    @State private var hovers = false

    private var isLive: Bool { (mode == .video4k && model.isRecording) || (mode == .replaySave && model.replay.isOn) }
    private var title: String { mode == .video4k && model.isRecording ? "Stop recording" : mode.title }
    private var shortcut: String { model.hotkeys.shortcut(for: mode.hotkeyAction) }
    private var detail: String {
        if mode == .video4k, model.isRecording { return "FerroCapture is recording now." }
        return mode.detail(countdown: model.countdownSeconds, replay: model.replaySeconds, preferred: model.preferredReplaySeconds)
    }

    var body: some View {
        Button(action: press) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: symbol)
                        .font(theme.iconFont(17, weight: .medium))
                        .foregroundStyle(isLive ? theme.accent : theme.textPrimary)
                        .frame(height: 22)
                    Spacer(minLength: 6)
                    if !shortcut.isEmpty {
                        Text(shortcut).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                    }
                }
                Text(title)
                    .font(theme.sansFont(14, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.top, 4)
                ZStack(alignment: .topLeading) {
                    // Room for two lines, so the cards of a row are equally high with any line spacing.
                    Text("\n").hidden().accessibilityHidden(true)
                    Text(detail)
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .minimumScaleFactor(theme.textFit)
                }
                .font(theme.sansFont(12))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(FerroControlFill(hovers ? theme.elevated : theme.surface, radius: theme.radiusMd))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(isLive ? theme.accent : theme.borderSubtle, lineWidth: theme.borderWidth))
            .contentShape(Rectangle())
        }
        .ferroButton()
        .onHover { hovers = $0 }
        .accessibilityLabel("\(title). \(detail)")
    }

    private var symbol: String {
        switch mode {
        case .region: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        case .scroll2d: return "arrow.up.and.down.text.horizontal"
        case .video4k: return model.isRecording ? "stop.circle.fill" : "record.circle"
        case .gifWebp: return "photo.stack"
        case .replaySave: return "arrow.counterclockwise"
        case .ocrDirect: return "text.viewfinder"
        case .rulerEyedropper: return "ruler"
        }
    }

    private func press() {
        switch mode.hubRoute {
        case .captureRegion: model.triggerCapture(mode: "region")
        case .captureWindow: model.triggerCapture(mode: "window")
        case .captureDisplay: model.triggerCapture(mode: "display")
        case .scrollStitch: model.triggerScrollStitch()
        case .openVideoStudio:
            if model.isRecording { model.toggleRecordingState() } else { model.navigate("studio_video") }
        case .captureGif: model.captureRegionGifOrExport()
        case .saveReplay:
            if model.replay.isOn { model.saveRollingReplay() } else { model.setReplaySeconds(model.preferredReplaySeconds) }
        case .directOcrQr: model.triggerDirectOcrCapture()
        case .pixelRuler: model.openPixelRulerOverlay()
        }
    }
}

/// What a recording includes. Pictures ignore these, except for the countdown.
private struct RecordingOptions: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 3), alignment: .leading, spacing: 10) {
            row("Computer sound") {
                FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() }.accessibilityLabel("Record computer sound")
            }
            row("Microphone") {
                FerroToggleSwitch(isOn: model.micOn) { model.toggleMicrophone() }.accessibilityLabel("Record the microphone")
            }
            row("Camera") {
                FerroDropdown(
                    selection: Binding(get: { model.webcamMode }, set: { model.setWebcamMode($0) }),
                    options: ["Off", "Circle", "Rounded"], label: { $0 }, minWidth: 84, height: 28
                )
            }
            row("Record") {
                FerroDropdown(
                    selection: Binding(get: { model.lockedWindowID ?? 0 }, set: { model.lockedWindowID = $0 == 0 ? nil : $0 }),
                    options: [0] + model.availableWindows.map(\.id),
                    label: { id in id == 0 ? "Whole screen" : model.availableWindows.first { $0.id == id }?.ownerName ?? "Closed window" },
                    minWidth: 84, height: 28
                )
                .onAppear { model.refreshAvailableWindows() }
            }
            row("Countdown") {
                FerroDropdown(
                    selection: $model.countdownSeconds, options: [0, 3, 5, 10],
                    label: { $0 == 0 ? "Off" : "\($0) seconds" }, minWidth: 84, height: 28
                )
            }
            row("Replay") {
                FerroDropdown(
                    selection: Binding(get: { model.replaySeconds }, set: { model.setReplaySeconds($0) }),
                    options: [0, 30, 60, 120], label: { $0 == 0 ? "Off" : "Last \($0) seconds" }, minWidth: 84, height: 28
                )
            }
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: theme.spaceSm) {
            Text(title).font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary).lineLimit(1)
            Spacer(minLength: 6)
            control()
        }
        .frame(minHeight: 28)
    }
}

private struct LatestCaptures: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroCaptureAppModel

    private var latest: [VaultEntry] { Array(model.vaultEntries.sorted { $0.createdAtISO > $1.createdAtISO }.prefix(8)) }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceSm) {
            HStack {
                Text("Latest").font(theme.sansFont(13, weight: .semibold)).foregroundStyle(theme.textSecondary)
                Spacer()
                if !latest.isEmpty {
                    FerroActionButton(title: "Show all \(model.vaultEntries.count)", height: 24) { model.navigate("vault") }
                }
            }
            if latest.isEmpty {
                Text("Your captures appear here. They stay on this Mac unless you upload them.")
                    .font(theme.sansFont(12.5))
                    .foregroundStyle(theme.textSecondary)
            } else {
                GeometryReader { space in
                    VStack(spacing: 4) {
                        ForEach(latest.prefix(max(1, Int((space.size.height + 4) / 64)))) { entry in
                            Button { model.openEntryInStudio(entry) } label: { row(entry) }
                                .ferroButton()
                                .help("Open in Studio")
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ entry: VaultEntry) -> some View {
        HStack(spacing: 10) {
            AsyncVaultThumbnailView(entry: entry)
                .frame(width: 76, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.windowTitle.isEmpty ? entry.friendlyTitle : entry.windowTitle)
                    .font(theme.labelFont(12.5, weight: .medium)).foregroundStyle(theme.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                Text("\(entry.appName), \(entry.vaultDate.formatted(.relative(presentation: .named)))")
                    .font(theme.sansFont(12)).foregroundStyle(theme.textSecondary).ferroOneLine()
            }
            Spacer(minLength: 0)
        }
        .frame(height: 60)
        .contentShape(Rectangle())
    }
}
