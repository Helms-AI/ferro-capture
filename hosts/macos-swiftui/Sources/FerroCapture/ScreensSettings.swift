import AppKit
import FerroCaptureKit
import SwiftUI

struct SettingsShellScreen: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    private let tabs: [(String, String)] = [
        ("settings_hotkeys", "General & Hotkeys"),
        ("settings_security", "Privacy & Security"),
        ("settings_capture", "Capture & Audio"),
        ("settings_storage", "Storage Providers"),
        ("settings_appearance", "Appearance"),
        ("settings_mcp", "Advanced & CLI/MCP"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(tabs, id: \.0) { id, label in
                    let active = model.activeScreen == id
                    Button { model.navigate(id) } label: {
                        HStack(spacing: 8) {
                            Text(label)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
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
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(active ? theme.elevated : .clear))
                        .overlay(alignment: .leading) {
                            if active {
                                Rectangle().fill(theme.accent).frame(width: 2)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(12)
            .frame(width: 220)
            .background(theme.rail)
            .overlay(alignment: .trailing) { Rectangle().fill(theme.borderSubtle).frame(width: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
                .padding(24)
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
                    Text("Global Hotkeys & System Tray")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Every capture mode, video control, tool, window, and custom pipeline supports a global shortcut with live conflict checks.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                FerroActionButton(title: "Save Profile", height: 28, isPrimary: true) {
                    model.saveHotkeyProfile()
                }
            }

            HStack(spacing: 24) {
                HStack { Text("Launch at login").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.launchAtLogin) { model.setLaunchAtLogin(!model.launchAtLogin) } }
                HStack { Text("Keep running in system tray").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.keepInTray) { model.keepInTray.toggle() } }
                HStack { Text("Show shortcuts in tray menu").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showTrayShortcuts) { model.showTrayShortcuts.toggle(); model.onTrayStateChanged?() } }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

            HStack(spacing: 10) {
                TextField("Filter actions or shortcuts…", text: $model.hotkeySearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 185, height: 28)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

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
                    FerroActionButton(title: "macOS Shortcuts", height: 28) {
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

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(HotkeyCategory.allCases, id: \.self) { cat in
                    let rows = model.hotkeys.bindings(in: cat).filter { b in
                        q.isEmpty || b.action.title.lowercased().contains(q) || b.displayString.lowercased().contains(q)
                    }
                    VStack(spacing: 0) {
                        HStack {
                            Text(cat.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.textPrimary)
                            Spacer()
                            Text("\(rows.count) bindings").font(theme.monoFont(10.5)).foregroundStyle(theme.textMuted)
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
                                    case .appLocal: return "App-only"
                                    case .duplicateConflict: return "Duplicate"
                                    case .osConflict: return "OS conflict"
                                    case .unsupportedPlatform: return "Non-macOS"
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
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                if let noteText {
                                    Text(noteText)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(noteColor)
                                        .lineLimit(1)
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
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(isEmpty && !recording ? theme.textMuted : theme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .frame(minWidth: 74, minHeight: 22)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(recording ? theme.accent.opacity(0.16) : theme.canvas))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(recording ? theme.accent : (regState?.isConflict == true ? theme.danger : theme.borderStrong), lineWidth: 1))
                                }
                                .buttonStyle(.plain)

                                if !b.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recording {
                                    Button {
                                        model.clearHotkey(b.action)
                                    } label: {
                                        Text("×")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(theme.textMuted)
                                            .frame(width: 20, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Clear \(b.action.title) shortcut")
                                    .help("Clear shortcut")
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .overlay(alignment: .top) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
            }

            if !filteredPipelines.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Text("Custom Pipelines").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.textPrimary)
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
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                            if !pipe.enabled {
                                Text("Paused")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(theme.textMuted)
                            } else if let regState, regState.isConflict {
                                Text(regState.shortLabel)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(theme.danger)
                            } else if let sysNote = HotkeyRegistry.knownMacOSSystemShortcutNote(for: pipe.shortcut) {
                                Text(sysNote)
                                    .font(.system(size: 10.5))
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
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(isEmpty && !recording ? theme.textMuted : theme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .frame(minWidth: 74, minHeight: 22)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(recording ? theme.accent.opacity(0.16) : theme.canvas))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(recording ? theme.accent : (regState?.isConflict == true ? theme.danger : theme.borderStrong), lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            if !isEmpty && !recording {
                                Button {
                                    model.clearPipelineShortcut(id: pipe.id)
                                } label: {
                                    Text("×")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 20, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear \(pipe.name) shortcut")
                                .help("Clear shortcut")
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .overlay(alignment: .top) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }

            HStack {
                Text("Presets: Ferro · macOS Native · CleanShot · ShareX")
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                Spacer()
                Text("Click any keycap to rebind · Delete clears · Esc cancels")
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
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
                    Text("Capture & Audio Defaults")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Configure still, video, post-capture editor behavior, clipboard, overlay, and AI defaults.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                FerroActionButton(title: "Reset Defaults", height: 28) {
                    model.resetCaptureDefaults()
                }
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Still Capture & After Capture")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Default Format").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                        Text("Clipboard Preset").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                        Text("Retina Scale").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.defaultRetinaScale, options: ["2×", "1×"], label: { $0 }, minWidth: 120, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Filename Template").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("{date}_{time}_{app}.{ext}", text: $model.filenameTemplate)
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(11.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                    HStack { Text("Include window shadow").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.includeWindowShadow) { model.includeWindowShadow.toggle() } }
                    HStack { Text("Include cursor in screenshots").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.includeCursorInStillCapture) { model.includeCursorInStillCapture.toggle() } }
                    HStack { Text("Play capture sound").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.playCaptureSound) { model.playCaptureSound.toggle() } }
                    HStack { Text("Open Image Studio after capturing").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.openInEditorAfterCapture) { model.openInEditorAfterCapture.toggle() } }
                    HStack { Text("Auto-copy screenshots to clipboard").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoCopyToClipboard) { model.autoCopyToClipboard.toggle() } }
                    HStack { Text("Show Quick-Access shelf after capture").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showQuickShelfAfterCapture) { model.showQuickShelfAfterCapture.toggle() } }
                    if model.showQuickShelfAfterCapture {
                        HStack {
                            Text("Auto-hide Quick-Access shelf").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text("Auto-upload to default cloud provider").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoUploadAfterCapture) { model.autoUploadAfterCapture.toggle() } }
                        if model.defaultProvider == .local {
                            Text("Select a cloud provider in Storage Providers to auto-upload.")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted)
                        }
                    }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Default Image Editor")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            FerroStatusLabel(
                                text: model.defaultEditorStatus.statusSummary,
                                color: model.defaultEditorStatus.isDefaultForAll ? theme.success : theme.textMuted
                            )
                        }
                        HStack(spacing: 8) {
                            FerroActionButton(
                                title: model.isSettingDefaultEditor ? "Registering…" : "Set as Default Image Editor",
                                height: 28,
                                fullWidth: true
                            ) {
                                model.setAsDefaultImageEditor()
                            }
                            .disabled(model.isSettingDefaultEditor)
                            .opacity(model.isSettingDefaultEditor ? 0.6 : 1.0)
                        }
                    }
                    .onAppear {
                        model.refreshDefaultEditorStatus()
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Video, Audio & After Recording")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Hardware Codec").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.videoCodec, options: ["H.264 Hardware", "HEVC 10-bit", "ProRes 422"], label: { $0 }, minWidth: 140, height: 28)
                    }
                    HStack {
                        Text("Frame Rate").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.videoFps, options: ["60 fps", "30 fps", "24 fps"], label: { $0 }, minWidth: 140, height: 28)
                    }
                    HStack {
                        Text("Replay Ring Buffer").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                        Text("Self-Timer Countdown").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(selection: $model.countdownSeconds, options: [0, 3, 5, 10], label: { $0 == 0 ? "Off" : "\($0) s" }, minWidth: 140, height: 28)
                    }
                    HStack { Text("Open Video Studio after recording").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.openVideoInEditorAfterRecording) { model.openVideoInEditorAfterRecording.toggle() } }
                    HStack { Text("Auto-copy recordings to clipboard").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.autoCopyVideoToClipboard) { model.autoCopyVideoToClipboard.toggle() } }
                    HStack { Text("Record system audio by default").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.systemAudioOn) { model.systemAudioOn.toggle() } }
                    HStack { Text("Record microphone by default").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.micOn) { model.setMicrophoneEnabled(!model.micOn) } }
                    HStack { Text("Separate system & mic tracks").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.separateAudioTracks) { model.separateAudioTracks.toggle() } }
                    HStack { Text("Show cursor in video recordings").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.showCursorInVideo) { model.showCursorInVideo.toggle() } }
                    HStack { Text("Hide desktop icons on capture").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.hideDesktopIcons) { model.toggleHideDesktopIcons() } }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Live Privacy Exclusions")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        ForEach(model.livePrivacyRules) { rule in
                            HStack {
                                Text(rule.label)
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                FerroToggleSwitch(isOn: rule.enabled) {
                                    model.toggleLivePrivacyRule(id: rule.id)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Video Studio & Overlays")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Export Format").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                        Text("Size Target").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                        Text("Webcam Layout").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        FerroDropdown(
                            selection: $model.videoWebcamLayout,
                            options: ["Circle · Bottom Right", "Rounded · Bottom Left", "Hidden"],
                            label: { $0 },
                            minWidth: 170,
                            height: 28
                        )
                    }
                    HStack { Text("Auto-zoom on click").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoAutoZoom) { model.videoAutoZoom.toggle() } }
                    HStack { Text("Cursor motion blur").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoMotionBlur) { model.videoMotionBlur.toggle() } }
                    HStack { Text("Click ripples & keys HUD").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.videoClickRipples) { model.videoClickRipples.toggle() } }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Cursor Smoothing").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            Spacer()
                            Text("\(Int((model.videoCursorSmoothing * 100).rounded()))%").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                        }
                        FerroSlider(value: $model.videoCursorSmoothing, in: 0...1)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

                VStack(alignment: .leading, spacing: 12) {
                    Text("AI Studio & Privacy Defaults")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack { Text("Offline-only AI mode").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.aiOfflineOnly) { model.aiOfflineOnly.toggle() } }
                    HStack { Text("Require approval before applying AI proposals").font(.system(size: 12)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.aiProposeMode) { model.aiProposeMode.toggle() } }

                    Rectangle().fill(theme.borderSubtle).frame(height: 1)

                    HStack {
                        Text("Default Storage").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(defaultProviderName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        Text("Vault Location").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer(minLength: 8)
                        Text(model.localVaultPathDisplay)
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack {
                        Text("Watch Folder").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(model.watchFolderConfig.enabled ? "Active" : "Paused")
                            .font(theme.monoFont(11))
                            .foregroundStyle(model.watchFolderConfig.enabled ? theme.success : theme.textMuted)
                    }
                    HStack {
                        Text("Retention Policy").font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(model.retentionPolicy.maxAgeDays.map { "\($0)d · protected" } ?? "Manual")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
        }
    }

    // MARK: - Tab 3: Storage Providers (07-storage-settings.png)

    private var storageTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Storage Providers")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Local, iCloud, Google Drive, Google Photos, Nextcloud & S3 ready. OneDrive, Dropbox & Box unlock automatically when configured.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                if model.pendingUploadsCount > 0 {
                    FerroActionButton(title: "Retry Queue (\(model.pendingUploadsCount))", height: 28) {
                        model.retryPendingUploads()
                    }
                }
                FerroActionButton(title: model.isTestingProvider ? "Testing…" : "Test Default", height: 28, isPrimary: true) {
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
                        if isSigningIn { return "Signing In…" }
                        if isComingSoon { return "Coming Soon" }
                        if isDefault { return isConnected ? "Default · Active" : "Default · Ready" }
                        if p.id == .icloud { return isConnected ? "Native" : "Unavailable" }
                        return isConnected ? "Connected" : "Ready"
                    }()
                    let actionLabel: String = {
                        if isSigningIn { return "Cancel" }
                        switch p.id {
                        case .local: return "Choose Folder"
                        case .icloud: return "Folder"
                        case .nextcloud, .s3: return "Configure"
                        default: return isConnected ? "Manage" : "Sign In"
                        }
                    }()

                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Text(p.code)
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textPrimary)
                                .frame(width: 32, height: 32)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                                Text(p.id == .local ? model.localVaultPathDisplay : p.defaultDestination)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(width: 196, alignment: .leading)

                            Text(p.note)
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(1)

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
                                    Text("Default")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 100, alignment: .center)
                                } else {
                                    FerroActionButton(title: "Set Default", height: 26, fullWidth: true) {
                                        model.setDefaultProvider(p.id)
                                    }
                                    .frame(width: 100)
                                }
                            }

                            Group {
                                if isComingSoon {
                                    Text("Not configured")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 104, alignment: .center)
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
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                }
            }
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

            let overrideProviderBinding = Binding<StorageProviderId>(
                get: { model.storageOverrideProvider },
                set: { newId in
                    model.storageOverrideProvider = newId
                    model.loadCustomOAuthOverrideInputs(for: newId)
                }
            )
            let configStatus = model.oauthConfigStatus(for: model.storageOverrideProvider)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Custom OAuth App Override (Optional)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    FerroStatusLabel(
                        text: configStatus.label,
                        color: configStatus.isConfigured ? theme.success : theme.textMuted
                    )
                }

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Provider").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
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
                        Text("Client ID").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("Use bundled client ID…", text: $model.customClientIdOverride)
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.hasStoredCustomClientSecret ? "Client Secret (Saved in Keychain)" : "Client Secret (Optional)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        SecureField(
                            model.hasStoredCustomClientSecret ? "Leave blank to keep saved" : "Stored in macOS Keychain",
                            text: $model.customClientSecretOverride
                        )
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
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
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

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
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isS3 ? "S3 Endpoint URL" : "Nextcloud Server URL")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "https://s3.us-east-1.amazonaws.com" : "https://cloud.example.org", text: $model.providerEndpointInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(isS3 ? "Bucket Name" : "Remote Folder")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "my-ferro-captures" : "/FerroCapture", text: $model.providerBucketOrFolderInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(isS3 ? "Access Key ID" : "Username")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    TextField(isS3 ? "AKIA…" : "username", text: $model.providerIdentityInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(isS3 ? "Secret Access Key" : "App Password")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    SecureField("Stored in macOS Keychain", text: $model.providerSecretInput)
                        .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                if isS3 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Region")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("us-east-1", text: $model.providerRegionInput)
                            .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("CDN Base URL (Optional)")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        TextField("https://cdn.example.org", text: $model.providerCdnInput)
                            .textFieldStyle(.plain).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                    }
                }
            }
            HStack(spacing: 8) {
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
        .padding(.vertical, 12)
        .background(theme.elevated.opacity(0.6))
    }

    private func providerManageDrawer(for p: StorageProviderDescriptor) -> some View {
        let conn = model.connectionStore.connection(for: p.id)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(conn?.accountLabel ?? "Connected")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.textPrimary)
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
            Text("Appearance").font(theme.displayFont(15)).foregroundStyle(theme.textPrimary)
            HStack(spacing: theme.spaceSm) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appearance.selectedID == nil ? "Following shared appearance" : "Local appearance")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text(theme.name).font(.system(size: 12)).foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if appearance.selectedID != nil && appearance.lastError != .engineUnavailable {
                    FerroActionButton(title: "Follow shared appearance") { model.setTheme(nil) }
                }
            }
            if let message = appearance.notice {
                Text(message).font(.system(size: 12)).foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if appearance.lastError != .engineUnavailable {
                Text("Choose a theme for FerroCapture only. Other Ferro apps will keep their shared appearance.")
                    .font(.system(size: 12)).foregroundStyle(theme.textSecondary)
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
                    Text(preset.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(theme.accent).accessibilityHidden(true)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius)
                .strokeBorder(selected ? theme.accent : theme.borderSubtle, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Tab 5: Advanced & CLI/MCP (11-mcp-cli-settings.png)

    private var mcpTab: some View {
        let harnesses = ["Antigravity", "Claude Code", "Codex", "Cursor"]
        let installCmd: String = {
            switch model.selectedPluginHarness {
            case "Claude Code":
                return "claude plugin add ferro-capture@helms-ai"
            case "Codex":
                return "codex mcp add ferro-capture -- ferro-capture mcp"
            case "Cursor":
                return "cursor --install-plugin ./plugin"
            default:
                return "/plugin install ferro-capture --marketplace Helms-AI/marketplace"
            }
        }()

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent connections")
                        .font(theme.displayFont(15))
                        .foregroundStyle(theme.textPrimary)
                    Text("Review text in Vault → Agent brief before granting access. Test MCP checks this server and library.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                FerroActionButton(title: model.isTestingMcp ? "Testing…" : "Test MCP", height: 28) {
                    model.testMcpConnection()
                }
                FerroActionButton(title: "Copy MCP Config", height: 28, isPrimary: true) {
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
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Install Universal Plugin").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text("Local server").foregroundStyle(theme.textMuted)
                    }
                    HStack(spacing: 2) {
                        ForEach(harnesses, id: \.self) { h in
                            let active = model.selectedPluginHarness == h
                            Button { model.selectedPluginHarness = h } label: {
                                Text(h)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: max(2, theme.radiusSm - 1)).fill(active ? theme.elevated : .clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                    Text("One-Line Harness Command")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)

                    Text("\(installCmd)\n# CLI cheat sheet for agents:\nferro-capture help --llms   # < 2 KB context card\nferro-capture help --json   # RFC 8259 tool schemas")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 10) {
                    Text("AI-Native Help Sample · ferro-capture capture-region --help --json")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textSecondary)
                    Text("""
                    {
                      "schema_version": 1,
                      "command": "capture-region",
                      "mcp_tool": "capture_region",
                      "side_effects": "local_write",
                      "requires_permission": ["screen_recording"],
                      "requires_policy": [],
                      "examples": ["ferro-capture capture-region --snap smart --json"],
                      "error_hint_mode": "fix_command + docs_command"
                    }
                    """)
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textSecondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))

            // 2×2 Process-Level Safety Gates
            VStack(alignment: .leading, spacing: 10) {
                Text("Process-Level Harness Safety Gates (Cannot be overridden by MCP tool calls)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], spacing: 12) {
                    HStack { Text("Auto-redact PII before MCP return").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.autoRedactPii) { model.toggleMcpAutoRedactPii() } }
                    HStack { Text("Pulse tray icon on MCP activity").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.pulseTrayOnActivity) { model.toggleMcpPulseTray() } }
                    HStack { Text("Allow MCP cloud uploads").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.allowUpload) { model.toggleMcpAllowUpload() } }
                    HStack { Text("Allow MCP mic & camera").font(.system(size: 12.5)).foregroundStyle(theme.textPrimary); Spacer(); FerroToggleSwitch(isOn: model.mcpPolicy.allowAv) { model.toggleMcpAllowAv() } }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }

            // Recent Audit Log Table
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Recent CLI & MCP Audit Log")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    FerroActionButton(title: "Refresh Log", height: 24) {
                        model.reloadAuditLog()
                    }
                }

                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("TIME").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 72, alignment: .leading)
                        Text("HARNESS").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 96, alignment: .leading)
                        Text("TOOL").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 184, alignment: .leading)
                        Text("TARGET").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                        Text("STATUS").font(theme.monoFont(10)).foregroundStyle(theme.textMuted).frame(width: 130, alignment: .leading)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(theme.elevated.opacity(0.6))
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

                    if model.auditLog.isEmpty {
                        Text("No CLI or MCP activity recorded yet.")
                            .font(.system(size: 12))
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
                            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderSubtle, lineWidth: 1))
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
