import AppKit
import FerroCaptureKit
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
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Capture Modes")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Launch any still, scrolling, video, or developer precision tool locally.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                Text(model.statusNotice.isEmpty ? "ferro-capture-core · macOS ScreenCaptureKit + Vision" : model.statusNotice)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(CaptureMode.allCases) { mode in
                    Button { handleModeTap(mode) } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: symbolForMode(mode))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(mode == .region ? theme.accent : theme.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(mode == .region ? theme.accent.opacity(0.14) : theme.elevated))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(mode == .region ? theme.accent : theme.borderSubtle, lineWidth: 1))
                                Spacer()
                                FerroCategoryTag(label: mode.categoryTag)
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
                            HStack {
                                Text(model.hotkeys.shortcut(for: mode.hotkeyAction))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(theme.textMuted)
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
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)

            // Docked Hardware Readiness Bar
            HStack(spacing: 18) {
                HStack(spacing: 8) {
                    Text("System Audio").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                    FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() }
                }
                HStack(spacing: 8) {
                    Text("Microphone").font(.system(size: 12)).foregroundStyle(theme.textPrimary)
                    FerroToggleSwitch(isOn: model.micOn) { model.micOn.toggle() }
                }
                HStack(spacing: 8) {
                    Text("Webcam Bubble").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                    FerroDropdown(
                        selection: $model.webcamMode,
                        options: ["Circle", "Rounded", "Off"],
                        label: { $0 },
                        minWidth: 100,
                        height: 28
                    )
                }
                HStack(spacing: 8) {
                    Text("Replay Ring").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                    FerroDropdown(
                        selection: Binding(
                            get: { model.replaySeconds },
                            set: { model.setReplaySeconds($0) }
                        ),
                        options: [30, 60, 120, 0],
                        label: { $0 == 0 ? "Off" : "\($0) s" },
                        minWidth: 74,
                        height: 28
                    )
                }
                HStack(spacing: 8) {
                    Text("Countdown").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                    FerroDropdown(
                        selection: $model.countdownSeconds,
                        options: [0, 3, 5, 10],
                        label: { $0 == 0 ? "Off" : "\($0) s" },
                        minWidth: 68,
                        height: 28
                    )
                }
                Spacer()
                HStack(spacing: 8) {
                    Text("Hide desktop icons:").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                    Text(model.hideDesktopIcons ? "On" : "Off")
                        .font(theme.monoFont(11))
                        .foregroundStyle(model.hideDesktopIcons ? theme.textPrimary : theme.textMuted)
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
        case .openVideoStudio: model.navigate("studio_video")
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
        let entries = model.filteredVaultEntries()
        let providerOptions = ["All providers"] + model.providers.map(\.displayName)

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Search captures, apps, or OCR text…", text: $model.vaultQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: 300, minHeight: 28, maxHeight: 28)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                FerroDropdown(
                    selection: $model.vaultTypeFilter,
                    options: ["All types", "PNG", "MP4", "GIF", "OCR"],
                    label: { $0 },
                    minWidth: 112,
                    height: 28
                )

                FerroDropdown(
                    selection: $model.vaultProviderFilter,
                    options: providerOptions,
                    label: { $0 },
                    minWidth: 132,
                    height: 28
                )

                Spacer()

                FerroStatusLabel(
                    text: "\(entries.count) local items · \(model.pendingUploadsCount) queued",
                    color: model.pendingUploadsCount > 0 ? theme.warning : theme.success
                )

                FerroActionButton(title: "New Pipeline", height: 28) {
                    model.navigate("pipelines")
                }
            }
            .padding(.horizontal, 24)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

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
        if let path = entry.filePath,
           entry.mediaType == .image || entry.mediaType == .gif,
           let img = NSImage(contentsOfFile: path) {
            ZStack {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if isPlayable {
                    Circle()
                        .fill(Color.black.opacity(0.62))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                        .frame(width: 34, height: 34)
                        .overlay(Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white))
                }
            }
        } else {
            ZStack {
                LinearGradient(
                    colors: thumbnailGradient(for: entry.mediaType),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.18)).frame(width: 110, height: 5)
                    RoundedRectangle(cornerRadius: 2).fill(theme.accent.opacity(0.55)).frame(width: 155, height: 4)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.12), lineWidth: 1).frame(height: 28)
                        RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.12), lineWidth: 1).frame(height: 28)
                    }
                    Spacer()
                }
                .padding(14)
                if isPlayable {
                    Circle()
                        .fill(Color.black.opacity(0.62))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                        .frame(width: 34, height: 34)
                        .overlay(Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white))
                }
            }
        }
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Post-Capture Pipelines")
                            .font(theme.displayFont(15))
                            .foregroundStyle(theme.textPrimary)
                        Text("ShareX-style composable rule chains runnable from hotkeys, tray menu, CLI, or MCP.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    FerroCategoryTag(label: "EIP Pipes & Filters")
                    FerroActionButton(title: "+ New Pipeline", height: 28) {
                        model.addCustomPipeline()
                    }
                }

                ForEach(model.pipelines) { pipe in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Text(pipe.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                            FerroStatusLabel(text: pipe.enabled ? "Enabled" : "Paused", color: pipe.enabled ? theme.success : theme.textMuted)
                            Spacer()
                            Text(pipe.shortcut)
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                            FerroActionButton(title: "Run Now", height: 26, horizontalPadding: 10) {
                                model.runPipeline(pipe)
                            }
                            FerroToggleSwitch(isOn: pipe.enabled) {
                                model.togglePipelineEnabled(pipe.id)
                            }
                        }
                        HStack(spacing: 8) {
                            ForEach(Array(pipe.steps.enumerated()), id: \.offset) { idx, step in
                                if idx > 0 {
                                    Text("→").foregroundStyle(theme.textMuted)
                                }
                                Text("\(idx + 1). \(step)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(idx == 0 ? theme.accent : theme.borderSubtle, lineWidth: 1))
                            }
                        }
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                            if provider.id == model.defaultProvider {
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
                }
            }
            .padding(6)
            .background(theme.surface)
        }
    }
}
