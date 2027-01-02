import AppKit
import FerroCaptureKit
import FerroUIWindow
import SwiftUI

struct SettingsShellScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private let tabs: [(String, String)] = [
        ("settings_hotkeys", "General and shortcuts"),
        ("settings_security", "Privacy and security"),
        ("settings_capture", "Capture and audio"),
        ("settings_storage", "Storage"),
        ("settings_appearance", "Appearance"),
        ("settings_mcp", "Agents"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: theme.spaceXs) {
                ForEach(tabs, id: \.0) { id, label in
                    let active = model.activeScreen == id
                    Button { model.navigate(id) } label: {
                        HStack(spacing: theme.spaceSm) {
                            Text(label)
                                .font(theme.labelFont(12.5, weight: .medium))
                                .foregroundStyle(active ? theme.selectedText(theme.textPrimary) : theme.textSecondary)
                            Spacer(minLength: 0)
                            if id == "settings_security" && !model.isScreenRecordingGranted {
                                Circle()
                                    .fill(theme.warning)
                                    .frame(width: 6, height: 6)
                                    .accessibilityLabel("Action needed")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(FerroControlFill(active ? theme.selectedFill(theme.elevated) : .clear, radius: theme.radiusSm, keepsColor: active))
                        .overlay(alignment: .leading) {
                            if active {
                                Rectangle().fill(theme.accent).frame(width: 2)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                        .contentShape(Rectangle())
                    }
                    .ferroButton()
                }
                Spacer()
                FerroVersionLabel(BuildIdentity.version)
                    .font(theme.labelFont(11.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 12)
            }
            .padding(theme.spaceMd)
            .frame(width: 220)
            .background(theme.rail)
            .overlay(alignment: .trailing) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: theme.spaceLg) {
                    switch model.activeScreen {
                    case "settings_security":
                        securityTab
                    case "settings_capture":
                        captureAudioTab
                    case "settings_storage":
                        storageTab
                    case "settings_appearance":
                        appearanceTab
                    case "settings_mcp":
                        mcpTab
                    default:
                        hotkeysTab
                    }
                }
                .padding(theme.spaceXl)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Tab 2: Privacy & Security

    private var securityTab: some View {
        MacPermissionsPanelContent(
            model: model,
            blockedContext: nil,
            showDismissButton: false
        )
    }

    // MARK: - Tab 1: General & Hotkeys (08-hotkeys-settings.png)

    private var hotkeysTab: some View {
        let builtInConflicts = model.hotkeys.detectConflicts()
        let pipelineConflicts = model.hotkeys.detectPipelineConflicts(pipelines: model.pipelines)
        let actionStates = model.hotkeyRegistrationStates
        let pipeStates = model.pipelineHotkeyStates
        let activeCount = HotkeyRegistry.countActiveGlobalBindings(
            actionStates: actionStates,
            pipelineStates: pipeStates,
            pipelines: model.pipelines,
            safeShareShortcut: model.hotkeys.shortcut(for: .runPipelineSafeShare)
        )
        let osConflictCount = actionStates.values.filter {
            if case .osConflict = $0 { return true }
            return false
        }.count + pipeStates.values.filter {
            if case .osConflict = $0 { return true }
            return false
        }.count
        let totalProblems = builtInConflicts.count + pipelineConflicts.count + osConflictCount
        let hasSystemHint = osConflictCount > 0 || model.hotkeys.bindings.contains {
            HotkeyRegistry.knownMacOSSystemShortcutNote(for: $0.displayString) != nil
        }
        let q = model.hotkeySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredPipelines = model.pipelines.filter { pipe in
            q.isEmpty || pipe.name.lowercased().contains(q) || pipe.shortcut.lowercased().contains(q)
        }
        let presetBinding = Binding<HotkeyPreset>(
            get: { model.hotkeys.preset },
            set: { model.applyHotkeyPreset($0) }
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("General and shortcuts")
                        .ferroHeading(15)
                        .foregroundStyle(theme.textPrimary)
                    Text("Click a shortcut, then press the new keys. Changes are saved at once.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
            }

            HStack(spacing: theme.spaceXl) {
                HStack { Text("Launch at login").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.launchAtLogin) { model.setLaunchAtLogin(!model.launchAtLogin) } }
                HStack { Text("Keep in the menu bar").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.keepInTray) { model.keepInTray.toggle() } }
                HStack { Text("Show shortcuts in the menu").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showTrayShortcuts) { model.showTrayShortcuts.toggle(); model.onTrayStateChanged?() } }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            HStack(spacing: 10) {
                TextField("Find a shortcut…", text: $model.hotkeySearchQuery)
                    .textFieldStyle(.plain)
                    .font(theme.sansFont(12))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 185, height: 28)
                    .ferroField(.prompt)

                FerroDropdown(
                    selection: presetBinding,
                    options: HotkeyPreset.allCases,
                    label: { $0.displayName },
                    prefix: "Preset",
                    minWidth: 148,
                    height: 28
                )

                FerroActionButton(title: "Reset", height: 28) {
                    model.resetHotkeysToDefault()
                }
                .fixedSize(horizontal: true, vertical: false)

                if hasSystemHint {
                    FerroActionButton(title: "macOS shortcuts", height: 28) {
                        model.openMacKeyboardShortcutsSettings()
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 6)

                FerroStatusLabel(
                    text: totalProblems == 0
                        ? "\(activeCount) active · 0 conflicts"
                        : "\(activeCount) active · \(totalProblems) conflict\(totalProblems == 1 ? "" : "s")",
                    color: totalProblems == 0 ? theme.success : theme.danger
                )
                .fixedSize(horizontal: true, vertical: false)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: theme.spaceMd, alignment: .top), GridItem(.flexible(), spacing: theme.spaceMd, alignment: .top)], spacing: theme.spaceMd) {
                ForEach(HotkeyCategory.allCases, id: \.self) { cat in
                    let rows = model.hotkeys.bindings(in: cat).filter { b in
                        q.isEmpty || b.action.title.lowercased().contains(q) || b.displayString.lowercased().contains(q)
                    }
                    VStack(spacing: 0) {
                        HStack {
                            Text(cat.title).font(theme.labelFont(12, weight: .semibold)).foregroundStyle(theme.textPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(theme.elevated)

                        ForEach(rows) { b in
                            let recording = model.recordingHotkeyAction == b.action
                            let regState = actionStates[b.action]
                            let sysNote = HotkeyRegistry.knownMacOSSystemShortcutNote(for: b.displayString)
                            let noteText: String? = {
                                if let regState {
                                    switch regState {
                                    case .appLocal: return "Only in this app"
                                    case .duplicateConflict: return "Used twice"
                                    case .osConflict: return "Used by another app"
                                    case .unsupportedPlatform: return "Not on macOS"
                                    case .registered, .unbound: break
                                    }
                                }
                                return sysNote
                            }()
                            let noteColor: Color = {
                                if let regState, regState.isConflict { return theme.danger }
                                if case .unsupportedPlatform = regState { return theme.warning }
                                return theme.textMuted
                            }()
                            HStack(spacing: 6) {
                                Text(b.action.title)
                                    .font(theme.sansFont(12))
                                    .foregroundStyle(theme.textPrimary)
                                    .ferroOneLine()
                                if let noteText {
                                    Text(noteText)
                                        .font(theme.sansFont(10.5))
                                        .foregroundStyle(noteColor)
                                        .ferroOneLine()
                                }
                                Spacer(minLength: 6)
                                Button {
                                    if recording {
                                        model.cancelHotkeyCapture()
                                    } else {
                                        model.beginHotkeyCapture(for: b.action)
                                    }
                                } label: {
                                    let isEmpty = b.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    let captureLabel = model.liveCapturedModifiers.isEmpty ? "Press keys…" : model.liveCapturedModifiers
                                    Text(recording ? captureLabel : (isEmpty ? "Not set" : b.displayString))
                                        .font(theme.labelFont(11.5, weight: .medium))
                                        .foregroundStyle(isEmpty && !recording ? theme.textMuted : theme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .frame(minWidth: 74, minHeight: 22)
                                        .background(FerroControlFill(
                                            recording ? theme.accentSoft : regState?.isConflict == true ? theme.dangerSoft : theme.canvas,
                                            radius: theme.inputRadius, keepsColor: recording || regState?.isConflict == true
                                        ))
                                        .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).strokeBorder(recording ? theme.accent : (regState?.isConflict == true ? theme.danger : theme.borderStrong), lineWidth: theme.borderWidth))
                                }
                                .ferroButton()

                                if !b.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recording {
                                    Button {
                                        model.clearHotkey(b.action)
                                    } label: {
                                        Text("×")
                                            .font(theme.iconFont(12, weight: .medium))
                                            .foregroundStyle(theme.textMuted)
                                            .frame(width: 20, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .ferroButton()
                                    .accessibilityLabel("Clear \(b.action.title) shortcut")
                                    .help("Clear shortcut")
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .overlay(alignment: .top) { Rectangle().fill(theme.borderRow).frame(height: 1) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
                }
            }

            if !filteredPipelines.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Text("Custom Pipelines").font(theme.labelFont(12, weight: .semibold)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text("\(filteredPipelines.count) bindings").font(theme.monoFont(10.5)).foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(theme.elevated)

                    ForEach(filteredPipelines) { pipe in
                        let recording = model.recordingPipelineHotkeyId == pipe.id
                        let regState = pipeStates[pipe.id]
                        let isEmpty = pipe.shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        HStack(spacing: 6) {
                            Text(pipe.name)
                                .font(theme.sansFont(12))
                                .foregroundStyle(theme.textPrimary)
                                .ferroOneLine()
                            if !pipe.enabled {
                                Text("Paused")
                                    .font(theme.sansFont(10.5))
                                    .foregroundStyle(theme.textMuted)
                            } else if let regState, regState.isConflict {
                                Text(regState.shortLabel)
                                    .font(theme.sansFont(10.5))
                                    .foregroundStyle(theme.danger)
                            } else if let sysNote = HotkeyRegistry.knownMacOSSystemShortcutNote(for: pipe.shortcut) {
                                Text(sysNote)
                                    .font(theme.sansFont(10.5))
                                    .foregroundStyle(theme.textMuted)
                            }
                            Spacer(minLength: 6)
                            Button {
                                if recording {
                                    model.cancelHotkeyCapture()
                                } else {
                                    model.beginPipelineHotkeyCapture(for: pipe.id)
                                }
                            } label: {
                                let captureLabel = model.liveCapturedModifiers.isEmpty ? "Press keys…" : model.liveCapturedModifiers
                                Text(recording ? captureLabel : (isEmpty ? "Not set" : pipe.shortcut))
                                    .font(theme.labelFont(11.5, weight: .medium))
                                    .foregroundStyle(isEmpty && !recording ? theme.textMuted : theme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .frame(minWidth: 74, minHeight: 22)
                                    .background(FerroControlFill(
                                            recording ? theme.accentSoft : regState?.isConflict == true ? theme.dangerSoft : theme.canvas,
                                            radius: theme.inputRadius, keepsColor: recording || regState?.isConflict == true
                                        ))
                                    .overlay(RoundedRectangle(cornerRadius: theme.inputRadius).strokeBorder(recording ? theme.accent : (regState?.isConflict == true ? theme.danger : theme.borderStrong), lineWidth: theme.borderWidth))
                            }
                            .ferroButton()

                            if !isEmpty && !recording {
                                Button {
                                    model.clearPipelineShortcut(id: pipe.id)
                                } label: {
                                    Text("×")
                                        .font(theme.iconFont(12, weight: .medium))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 20, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .ferroButton()
                                .accessibilityLabel("Clear \(pipe.name) shortcut")
                                .help("Clear shortcut")
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .overlay(alignment: .top) { Rectangle().fill(theme.borderRow).frame(height: 1) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
            }

            HStack {
                Text("Presets: Ferro · macOS Native · CleanShot · ShareX")
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
                    .ferroOneLine()
                Spacer()
                Text("Click any keycap to rebind · Delete clears · Esc cancels")
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
                    .ferroOneLine()
            }
            .padding(.top, 4)
        }
    }

    // MARK: - Tab 2: Capture & Audio

    private var captureAudioTab: some View {
        let defaultProviderName = model.providers.first(where: { $0.id == model.defaultProvider })?.displayName ?? "Local Folder"
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capture and audio")
                        .ferroHeading(15)
                        .foregroundStyle(theme.textPrimary)
                    Text("What happens when you take a picture or record.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                FerroActionButton(title: "Reset", height: 28) {
                    model.resetCaptureDefaults()
                }
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("Pictures")
                        .font(theme.sansFont(13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("File format").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.defaultImageFormat,
                            options: ["PNG", "PNG (Optimized)", "WebP (Lossless)", "HEIC (Small)", "JPEG"],
                            label: { $0 },
                            minWidth: 150,
                            height: 28
                        )
                    }
                    HStack {
                        Text("Copy as").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.clipboardFormatPreset,
                            options: ClipboardFormatPreset.allCases,
                            label: { $0.displayName },
                            minWidth: 150,
                            height: 28
                        )
                    }
                    HStack {
                        Text("Size on Retina screens").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.defaultRetinaScale, options: ["2×", "1×"], label: { $0 }, minWidth: 120, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("File name").font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("{date}_{time}_{app}.{ext}", text: $model.filenameTemplate)
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(11.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .ferroField()
                    }
                    HStack { Text("Keep the window shadow").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.includeWindowShadow) { model.includeWindowShadow.toggle() } }
                    HStack { Text("Show the pointer").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.includeCursorInStillCapture) { model.includeCursorInStillCapture.toggle() } }
                    HStack { Text("Play a sound").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.playCaptureSound) { model.playCaptureSound.toggle() } }
                    HStack { Text("Open in Studio afterwards").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.openInEditorAfterCapture) { model.openInEditorAfterCapture.toggle() } }
                    HStack { Text("Copy to the clipboard").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoCopyToClipboard) { model.autoCopyToClipboard.toggle() } }
                    HStack { Text("Show a preview afterwards").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showQuickShelfAfterCapture) { model.showQuickShelfAfterCapture.toggle() } }
                    if model.showQuickShelfAfterCapture {
                        HStack {
                            Text("Hide the preview after").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                            Spacer()
                            FerroDropdown(
                                selection: $model.quickShelfAutoDismissSeconds,
                                options: QuickShelfPolicy.durationOptions,
                                label: { QuickShelfPolicy.durationLabel(for: $0) },
                                minWidth: 120,
                                height: 28
                            )
                        }
                    }
                    VStack(alignment: .leading, spacing: theme.spaceXs) {
                        HStack { Text("Upload every picture").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoUploadAfterCapture) { model.autoUploadAfterCapture.toggle() } }
                        if model.defaultProvider == .local {
                            Text("Choose a cloud service under Storage first.")
                                .font(theme.sansFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                    }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    VStack(alignment: .leading, spacing: theme.spaceSm) {
                        HStack {
                            Text("Open pictures with")
                                .font(theme.labelFont(12, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            FerroStatusLabel(
                                text: model.defaultEditorStatus.statusSummary,
                                color: model.defaultEditorStatus.isDefaultForAll ? theme.success : theme.textMuted
                            )
                        }
                        HStack(spacing: theme.spaceSm) {
                            FerroActionButton(
                                title: model.isSettingDefaultEditor ? "Registering…" : "Set as Default Image Editor",
                                height: 28,
                                fullWidth: true
                            ) {
                                model.setAsDefaultImageEditor()
                            }
                            .ferroDisabled(model.isSettingDefaultEditor, opacity: 0.6)
                        }
                    }
                    .onAppear {
                        model.refreshDefaultEditorStatus()
                    }
                }
                .padding(theme.spaceLg)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

                VStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("Recordings")
                        .font(theme.sansFont(13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Video format").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.videoCodec, options: ["H.264 Hardware", "HEVC 10-bit", "ProRes 422"], label: { $0 }, minWidth: 140, height: 28)
                    }
                    HStack {
                        Text("Frames per second").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.videoFps, options: ["60 fps", "30 fps", "24 fps"], label: { $0 }, minWidth: 140, height: 28)
                    }
                    HStack {
                        Text("Replay keeps the last").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: Binding<Int>(
                                get: { model.replaySeconds },
                                set: { model.setReplaySeconds($0) }
                            ),
                            options: [30, 60, 120, 0],
                            label: { $0 == 0 ? "Off" : "\($0) s" },
                            minWidth: 140,
                            height: 28
                        )
                    }
                    HStack {
                        Text("Delay before a picture").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.countdownSeconds, options: [0, 3, 5, 10], label: { $0 == 0 ? "Off" : "\($0) s" }, minWidth: 140, height: 28)
                    }
                    HStack { Text("Open in Studio afterwards").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.openVideoInEditorAfterRecording) { model.openVideoInEditorAfterRecording.toggle() } }
                    HStack { Text("Copy to the clipboard").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoCopyVideoToClipboard) { model.autoCopyVideoToClipboard.toggle() } }
                    HStack { Text("Record the sound of the Mac").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() } }
                    HStack { Text("Record the microphone").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.micOn) { model.setMicrophoneEnabled(!model.micOn) } }
                    HStack { Text("Keep both sounds on separate tracks").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.separateAudioTracks) { model.separateAudioTracks.toggle() } }
                    HStack { Text("Show the pointer").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showCursorInVideo) { model.showCursorInVideo.toggle() } }
                    HStack { Text("Hide desktop icons. Finder restarts.").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.hideDesktopIcons) { model.toggleHideDesktopIcons() } }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    VStack(alignment: .leading, spacing: theme.spaceSm) {
                        Text("Leave out of captures")
                            .font(theme.labelFont(12, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        ForEach(model.livePrivacyRules) { rule in
                            HStack {
                                Text(rule.title)
                                    .font(theme.sansFont(12))
                                    .foregroundStyle(theme.textPrimary)
                                    .ferroOneLine()
                                Spacer()
                                FerroToggleSwitch(isOn: rule.enabled) {
                                    model.toggleLivePrivacyRule(id: rule.id)
                                }
                            }
                        }
                    }
                }
                .padding(theme.spaceLg)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("Video Studio & Overlays")
                        .font(theme.sansFont(13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Export Format").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.videoExportFormat,
                            options: ["MP4 · H.264 Hardware", "MOV · HEVC 10-bit", "Smart GIF · Palette"],
                            label: { $0 },
                            minWidth: 170,
                            height: 28
                        )
                    }
                    HStack {
                        Text("Largest file").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.videoSizeTarget,
                            options: ["GitHub ≤ 10 MB", "Discord ≤ 25 MB", "Original Quality"],
                            label: { $0 },
                            minWidth: 170,
                            height: 28
                        )
                    }
                    HStack {
                        Text("Camera picture").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.videoWebcamLayout,
                            options: ["Circle · Bottom Right", "Rounded · Bottom Left", "Hidden"],
                            label: { $0 },
                            minWidth: 170,
                            height: 28
                        )
                    }
                    HStack { Text("Zoom in on clicks").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoAutoZoom) { model.videoAutoZoom.toggle() } }
                    HStack { Text("Blur movement").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoMotionBlur) { model.videoMotionBlur.toggle() } }
                    HStack { Text("Show clicks and keys").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoClickRipples) { model.videoClickRipples.toggle() } }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Smooth zooming").font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            Spacer()
                            Text("\(Int((model.videoCursorSmoothing * 100).rounded()))%").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                        }
                        FerroSlider(value: $model.videoCursorSmoothing, in: 0...1)
                    }
                }
                .padding(theme.spaceLg)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

                VStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("AI and privacy")
                        .font(theme.sansFont(13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack { Text("Use AI only on this Mac").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.aiOfflineOnly) { model.aiOfflineOnly.toggle() } }
                    HStack { Text("Let AI suggest changes").font(theme.sansFont(12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.aiProposeMode) { model.aiProposeMode.toggle() } }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Save to").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(defaultProviderName)
                            .font(theme.labelFont(12, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                    }
                    HStack(alignment: .top, spacing: theme.spaceMd) {
                        Text("Vault Location").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer(minLength: 8)
                        Text(model.localVaultPathDisplay)
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                            .ferroOneLine()
                            .truncationMode(.middle)
                    }
                    HStack {
                        Text("Watch Folder").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(model.isWatchingFolder ? "On" : "Off")
                            .font(theme.monoFont(11))
                            .foregroundStyle(model.isWatchingFolder ? theme.success : theme.textMuted)
                    }
                    HStack {
                        Text("Retention Policy").font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(model.retentionPolicy.maxAgeDays.map { "\($0)d · protected" } ?? "Manual")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(theme.spaceLg)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
            }
        }
    }

    // MARK: - Tab 3: Storage Providers (07-storage-settings.png)

    private var storageTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Storage")
                        .ferroHeading(15)
                        .foregroundStyle(theme.textPrimary)
                    Text("Choose where your captures go when you upload them.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                if model.pendingUploadsCount > 0 {
                    FerroActionButton(title: "Retry uploads (\(model.pendingUploadsCount))", height: 28) {
                        model.retryPendingUploads()
                    }
                }
                FerroActionButton(title: model.isTestingProvider ? "Testing…" : "Test connection", height: 28) {
                    model.testDefaultStorageProvider()
                }
            }

            VStack(spacing: 0) {
                ForEach(model.providers) { p in
                    let isConnected = model.connectedProviders.contains(p.id)
                    let isSigningIn = model.isSigningInProvider == p.id
                    let isDefault = model.defaultProvider == p.id
                    let isComingSoon = model.isProviderComingSoon(p.id)
                    let statusText: String = {
                        if isSigningIn { return "Signing in…" }
                        if isComingSoon { return "Not available yet" }
                        if isDefault { return isConnected ? "Default" : "Default, not signed in" }
                        if p.id == .icloud { return isConnected ? "Ready" : "Unavailable" }
                        return isConnected ? "Signed in" : "Not signed in"
                    }()
                    let actionLabel: String = {
                        if isSigningIn { return "Cancel" }
                        switch p.id {
                        case .local: return "Choose folder"
                        case .icloud: return "Open folder"
                        case .nextcloud, .s3: return "Set up"
                        default: return isConnected ? "Manage" : "Sign in"
                        }
                    }()

                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).font(theme.sansFont(13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                                Text(p.note)
                                    .font(theme.sansFont(12))
                                    .foregroundStyle(theme.textSecondary)
                                Text(p.id == .local ? model.localVaultPathDisplay : p.defaultDestination)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 8)

                            FerroStatusLabel(
                                text: statusText,
                                color: isSigningIn ? theme.warning : (isComingSoon ? theme.textMuted : (isDefault ? theme.accent : (isConnected ? theme.success : theme.textMuted)))
                            )
                            .frame(width: 112, alignment: .trailing)

                            Group {
                                if isComingSoon {
                                    Color.clear.frame(width: 100, height: 26)
                                } else if isDefault {
                                    Color.clear.frame(width: 100, height: 26)
                                } else {
                                    FerroActionButton(title: "Make default", height: 26, fullWidth: true) {
                                        model.setDefaultProvider(p.id)
                                    }
                                    .frame(width: 100)
                                }
                            }

                            Group {
                                if isComingSoon {
                                    Color.clear.frame(width: 104, height: 26)
                                } else {
                                    FerroActionButton(title: actionLabel, height: 26, fullWidth: true) {
                                        if isSigningIn {
                                            model.cancelOAuthSignIn(for: p.id)
                                        } else {
                                            switch p.id {
                                            case .local:
                                                model.chooseLocalVaultFolder()
                                            case .icloud:
                                                model.openICloudFolder()
                                            case .nextcloud, .s3:
                                                model.toggleConfigureProvider(p.id)
                                            default:
                                                if isConnected {
                                                    model.toggleManageProvider(p.id)
                                                } else {
                                                    model.beginOAuthSignIn(for: p)
                                                }
                                            }
                                        }
                                    }
                                    .frame(width: 104)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if model.configuringProviderId == p.id {
                            providerConfigureDrawer(for: p)
                        } else if model.managingProviderId == p.id {
                            providerManageDrawer(for: p)
                        }
                    }
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.borderRow).frame(height: 1) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            let overrideProviderBinding = Binding<StorageProviderId>(
                get: { model.storageOverrideProvider },
                set: { newId in
                    model.storageOverrideProvider = newId
                    model.loadCustomOAuthOverrideInputs(for: newId)
                }
            )
            let configStatus = model.oauthConfigStatus(for: model.storageOverrideProvider)

            VStack(alignment: .leading, spacing: theme.spaceMd) {
                HStack {
                    Text("Use your own sign-in app (optional)")
                        .font(theme.labelFont(12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    FerroStatusLabel(
                        text: configStatus.label,
                        color: configStatus.isConfigured ? theme.success : theme.textMuted
                    )
                }

                HStack(alignment: .bottom, spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Provider").font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        FerroDropdown(
                            selection: overrideProviderBinding,
                            options: model.providers.filter { $0.authKind == .oauthPkce }.map(\.id),
                            label: { id in model.providers.first { $0.id == id }?.displayName ?? id.rawValue },
                            minWidth: 168,
                            height: 30
                        )
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Client ID").font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("Use bundled client ID…", text: $model.customClientIdOverride)
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .ferroField()
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.hasStoredCustomClientSecret ? "Client Secret (Saved in Keychain)" : "Client Secret (Optional)")
                            .font(theme.labelFont(11, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        SecureField(
                            model.hasStoredCustomClientSecret ? "Leave blank to keep saved" : "Stored in macOS Keychain",
                            text: $model.customClientSecretOverride
                        )
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .ferroField()
                    }
                    .frame(maxWidth: .infinity)
                }

                HStack(spacing: 10) {
                    Text("Token & secret storage: macOS Keychain · Protected")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    if !model.customClientIdOverride.isEmpty || model.hasStoredCustomClientSecret {
                        FerroActionButton(title: "Clear", height: 26) {
                            model.clearCustomOAuthOverride()
                        }
                    }
                    FerroActionButton(title: "Save Override", height: 26) {
                        model.saveCustomOAuthOverride()
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            if !model.oauthStatusMessage.isEmpty {
                Text(model.oauthStatusMessage)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.success)
            }
        }
    }

    private func providerConfigureDrawer(for p: StorageProviderDescriptor) -> some View {
        let isS3 = p.id == .s3
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: theme.spaceMd, alignment: .top), GridItem(.flexible(), spacing: theme.spaceMd, alignment: .top)], spacing: 10) {
                VStack(alignment: .leading, spacing: theme.spaceXs) {
                    Text(isS3 ? "S3 Endpoint URL" : "Nextcloud Server URL")
                        .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "https://s3.us-east-1.amazonaws.com" : "https://cloud.example.org", text: $model.providerEndpointInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .ferroField()
                }
                VStack(alignment: .leading, spacing: theme.spaceXs) {
                    Text(isS3 ? "Bucket Name" : "Remote Folder")
                        .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "my-ferro-captures" : "/FerroCapture", text: $model.providerBucketOrFolderInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .ferroField()
                }
                VStack(alignment: .leading, spacing: theme.spaceXs) {
                    Text(isS3 ? "Access Key ID" : "Username")
                        .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "AKIA…" : "username", text: $model.providerIdentityInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .ferroField()
                }
                VStack(alignment: .leading, spacing: theme.spaceXs) {
                    Text(isS3 ? "Secret Access Key" : "App Password")
                        .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    SecureField("Stored in macOS Keychain", text: $model.providerSecretInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .ferroField()
                }
                if isS3 {
                    VStack(alignment: .leading, spacing: theme.spaceXs) {
                        Text("Region")
                            .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("us-east-1", text: $model.providerRegionInput)
                            .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .ferroField()
                    }
                    VStack(alignment: .leading, spacing: theme.spaceXs) {
                        Text("CDN Base URL (Optional)")
                            .font(theme.labelFont(11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("https://cdn.example.org", text: $model.providerCdnInput)
                            .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .ferroField()
                    }
                }
            }
            HStack(spacing: theme.spaceSm) {
                FerroActionButton(title: "Save & Test", height: 26) {
                    model.saveProviderConfiguration(for: p.id)
                }
                if model.connectedProviders.contains(p.id) {
                    FerroActionButton(title: "Disconnect", height: 26) {
                        model.disconnectProvider(p.id)
                    }
                }
                Spacer()
                FerroActionButton(title: "Close", height: 26) {
                    model.configuringProviderId = nil
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, theme.spaceMd)
        .background(theme.elevated.opacity(0.6))
    }

    private func providerManageDrawer(for p: StorageProviderDescriptor) -> some View {
        let conn = model.connectionStore.connection(for: p.id)
        return HStack(spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 2) {
                Text(conn?.accountLabel ?? "Connected")
                    .font(theme.labelFont(12, weight: .medium)).foregroundStyle(theme.textPrimary)
                Text("Scopes: \(p.scopes.joined(separator: ", "))")
                    .font(theme.monoFont(10.5)).foregroundStyle(theme.textMuted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            FerroActionButton(title: "Test Health", height: 26) {
                model.testProvider(p.id)
            }
            FerroActionButton(title: "Reconnect", height: 26) {
                model.beginOAuthSignIn(for: p)
            }
            FerroActionButton(title: "Disconnect", height: 26) {
                model.disconnectProvider(p.id)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(theme.elevated.opacity(0.6))
    }

    // MARK: - Appearance

    private var appearanceTab: some View {
        let appearance = model.appearance
        return VStack(alignment: .leading, spacing: theme.spaceMd) {
            Text("Appearance").ferroHeading(15).foregroundStyle(theme.textPrimary)
            HStack(spacing: theme.spaceSm) {
                VStack(alignment: .leading, spacing: theme.spaceXs) {
                    Text(appearance.selectedID == nil ? "Following shared appearance" : "Local appearance")
                        .font(theme.sansFont(13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text(theme.name).font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if appearance.selectedID != nil && appearance.lastError != .engineUnavailable {
                    FerroActionButton(title: "Follow shared appearance") { model.setTheme(nil) }
                }
            }
            if let message = appearance.notice {
                Text(message).font(theme.sansFont(12)).foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if appearance.lastError != .engineUnavailable {
                Text("Choose a theme for FerroCapture only. Other Ferro apps will keep their shared appearance.")
                    .font(theme.sansFont(12)).foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 184), spacing: theme.spaceMd)], spacing: theme.spaceMd) {
                    ForEach(CaptureAppearance.presets, id: \.id) { preset in
                        themeOption(preset, selected: appearance.selectedID == preset.id)
                    }
                }
            }
        }
    }

    private func themeOption(_ preset: UiThemeStyle, selected: Bool) -> some View {
        Button { model.setTheme(preset.id) } label: {
            VStack(alignment: .leading, spacing: theme.spaceSm) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: theme.radiusSm).fill(preset.canvas)
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle))
                    RoundedRectangle(cornerRadius: theme.radiusSm).fill(preset.surface)
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle))
                    RoundedRectangle(cornerRadius: theme.radiusSm).fill(preset.accent).frame(width: 28)
                }
                .frame(height: 28)
                HStack {
                    Text(preset.name).font(theme.sansFont(13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(theme.accent).accessibilityHidden(true)
                    }
                }
            }
            .padding(theme.spaceMd)
            .background(FerroControlFill(theme.surface, radius: theme.buttonRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius)
                .strokeBorder(selected ? theme.accent : theme.borderSubtle, lineWidth: selected ? max(2, theme.borderWidth) : theme.borderWidth))
        }
        .ferroButton()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Tab 5: Advanced & CLI/MCP (11-mcp-cli-settings.png)

    private var mcpTab: some View {
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent connections")
                        .ferroHeading(15)
                        .foregroundStyle(theme.textPrimary)
                    Text("Let a coding agent take and read captures, within the limits below.")
                        .font(theme.sansFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                FerroActionButton(title: model.isTestingMcp ? "Testing…" : "Test connection", height: 28) {
                    model.testMcpConnection()
                }
                FerroActionButton(title: "Copy server settings", height: 28, isPrimary: true) {
                    model.copyMcpConfig()
                }
            }

            if !model.mcpTestStatus.isEmpty {
                Text(model.mcpTestStatus)
                    .font(theme.monoFont(11))
                    .foregroundStyle(model.mcpTestStatus.hasPrefix("Server verified") ? theme.success :
                                         model.mcpTestStatus.hasPrefix("Copied") || model.isTestingMcp ? theme.textSecondary : theme.warning)
            }

            // 2-Column Install & AI-Native Help Card
            HStack(alignment: .top, spacing: theme.spaceLg) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Connect an agent").font(theme.labelFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                        Spacer()
                    }
                    HStack(spacing: 2) {
                        ForEach(AgentConnection.allCases) { h in
                            let active = model.selectedAgent == h
                            Button { model.selectedAgent = h } label: {
                                Text(h.rawValue)
                                    .font(theme.labelFont(11.5, weight: .medium))
                                    .foregroundStyle(active ? theme.selectedText(theme.textPrimary) : theme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(FerroControlFill(active ? theme.selectedFill(theme.elevated) : .clear, radius: theme.radiusInner, keepsColor: active))
                            }
                            .ferroButton()
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

                    if let command = model.selectedAgent.installCommand {
                        Text("Run this in Terminal:")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textSecondary)
                        HStack(alignment: .top, spacing: theme.spaceMd) {
                            Text(verbatim: command)
                                .font(theme.monoFont(11.5))
                                .foregroundStyle(theme.terminalFg)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            FerroActionButton(title: "Copy", height: 26) { model.copyInstallCommand(command) }
                        }
                        .padding(theme.spaceMd)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.terminalBg))
                    } else {
                        Text("Press Copy server settings, then paste them into the MCP settings of \(model.selectedAgent.rawValue).")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(theme.spaceLg)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))

            // 2×2 Process-Level Safety Gates
            VStack(alignment: .leading, spacing: 10) {
                Text("What agents may do")
                    .font(theme.labelFont(12, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], spacing: theme.spaceMd) {
                    HStack { Text("Mask keys, tokens and email addresses").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.autoRedactPii) { model.toggleMcpAutoRedactPii() } }
                    HStack { Text("Show agent work in the menu bar").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.pulseTrayOnActivity) { model.toggleMcpPulseTray() } }
                    HStack { Text("Upload captures").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.allowUpload) { model.toggleMcpAllowUpload() } }
                    HStack { Text("Use the microphone and camera").font(theme.sansFont(12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.allowAv) { model.toggleMcpAllowAv() } }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
            }

            // Recent Audit Log Table
            VStack(alignment: .leading, spacing: theme.spaceSm) {
                HStack {
                    Text("Recent agent and command-line calls")
                        .font(theme.labelFont(12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    FerroActionButton(title: "Refresh", height: 24) {
                        model.reloadAuditLog()
                    }
                }

                VStack(spacing: 0) {
                    HStack(spacing: theme.spaceMd) {
                        Text("Time").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 72, alignment: .leading)
                        Text("Agent").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 96, alignment: .leading)
                        Text("Tool").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 184, alignment: .leading)
                        Text("Target").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Result").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 130, alignment: .leading)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(theme.elevated.opacity(0.6))
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

                    if model.auditLog.isEmpty {
                        Text("No calls yet.")
                            .font(theme.sansFont(12))
                            .foregroundStyle(theme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(model.auditLog) { row in
                            HStack(spacing: 12) {
                                Text(formatAuditTime(row.timeLabel))
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                                    .frame(width: 72, alignment: .leading)
                                HStack { FerroCategoryTag(label: row.harness); Spacer(minLength: 0) }.frame(width: 96, alignment: .leading)
                                Text(row.tool)
                                    .font(theme.monoFont(11.5))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(width: 184, alignment: .leading)
                                Text(row.target)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                FerroStatusLabel(text: row.status, color: row.isWarning ? theme.warning : theme.success)
                                    .lineLimit(1)
                                    .frame(width: 130, alignment: .leading)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderRow).frame(height: 1) }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: theme.borderWidth))
            }
            .onAppear {
                model.reloadAuditLog()
            }

            if !model.oauthStatusMessage.isEmpty {
                Text(model.oauthStatusMessage)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.success)
            }
        }
    }

    private func formatAuditTime(_ raw: String) -> String {
        if let tIdx = raw.firstIndex(of: "T") {
            let afterT = raw[raw.index(after: tIdx)...]
            let clock = afterT.prefix(8)
            if clock.count == 8 { return String(clock) }
        }
        return String(raw.prefix(8))
    }
}
