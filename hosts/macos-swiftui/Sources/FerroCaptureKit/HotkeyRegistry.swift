import Foundation

/// Modifier mask for cross-platform parsed shortcuts (pure Foundation, zero Carbon dependency).
public struct ShortcutModifiers: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option  = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift   = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)
}

/// Canonical parsed representation of a hotkey chord (e.g. `⇧⌘4` -> `[.shift, .command]`, `"4"`).
public struct ParsedShortcut: Sendable, Equatable, Hashable {
    public let modifiers: ShortcutModifiers
    public let keyToken: String

    public init(modifiers: ShortcutModifiers, keyToken: String) {
        self.modifiers = modifiers
        self.keyToken = keyToken
    }
}

/// Universal `@ferro/hotkeys@1` registry, conflict detector, preset strategy, and full tray menu builder.
public struct HotkeyRegistry: Codable, Sendable, Equatable {
    public private(set) var preset: HotkeyPreset
    public private(set) var bindings: [HotkeyBinding]

    public init(preset: HotkeyPreset = .ferro) {
        self.preset = preset
        self.bindings = Self.presetBindings(for: preset)
    }

    public func binding(for action: HotkeyAction) -> HotkeyBinding? {
        bindings.first { $0.action == action }
    }

    public func shortcut(for action: HotkeyAction) -> String {
        binding(for: action)?.displayString ?? ""
    }

    public mutating func updateBinding(action: HotkeyAction, shortcut: String) {
        let trimmed = shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = bindings.firstIndex(where: { $0.action == action }) {
            bindings[idx].displayString = trimmed
        } else {
            bindings.append(HotkeyBinding(action: action, displayString: trimmed))
        }
    }

    public mutating func clearBinding(action: HotkeyAction) {
        if let idx = bindings.firstIndex(where: { $0.action == action }) {
            bindings[idx].displayString = ""
        } else {
            bindings.append(HotkeyBinding(action: action, displayString: ""))
        }
    }

    public mutating func restore(from profile: PersistedHotkeyProfile) {
        applyPreset(profile.preset)
        for binding in profile.bindings {
            if binding.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clearBinding(action: binding.action)
            } else {
                updateBinding(action: binding.action, shortcut: binding.displayString)
            }
        }
    }

    public mutating func applyPreset(_ newPreset: HotkeyPreset) {
        preset = newPreset
        bindings = Self.presetBindings(for: newPreset)
    }

    /// Normalizes a shortcut string into canonical modifier order (`⌃⌥⇧⌘<key>`).
    /// Returns `nil` when empty; returns trimmed raw text for non-macOS chords (e.g. `Ctrl+Print`).
    public static func canonicalShortcut(_ displayString: String) -> String? {
        let trimmed = displayString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let parsed = parseShortcut(trimmed) {
            return formatShortcut(modifiers: parsed.modifiers, keyToken: parsed.keyToken)
        }
        return trimmed
    }

    /// Bare single-Command OS app shortcuts must stay app-local so global Carbon registration never hijacks other apps.
    public static func isAppLocalOnlyShortcut(_ displayString: String) -> Bool {
        guard let parsed = parseShortcut(displayString) else { return false }
        guard parsed.modifiers == [.command] else { return false }
        switch parsed.keyToken.uppercased() {
        case ",", "Q", "W", "H", "M":
            return true
        default:
            return false
        }
    }

    /// Human-readable advisory when a chord matches a standard macOS system shortcut.
    public static func knownMacOSSystemShortcutNote(for displayString: String) -> String? {
        guard let canonical = canonicalShortcut(displayString) else { return nil }
        switch canonical {
        case "⇧⌘3", "⇧⌘4", "⇧⌘5", "⌃⇧⌘3", "⌃⇧⌘4":
            return "macOS Screenshot"
        case "⇧⌘Q":
            return "macOS Log Out"
        default:
            return nil
        }
    }

    public func detectConflicts() -> [HotkeyConflict] {
        var grouped: [String: [HotkeyAction]] = [:]
        for b in bindings {
            guard let key = Self.canonicalShortcut(b.displayString) else { continue }
            grouped[key, default: []].append(b.action)
        }
        return grouped
            .filter { $0.value.count > 1 }
            .map { HotkeyConflict(shortcut: $0.key, actions: $0.value) }
            .sorted { $0.shortcut < $1.shortcut }
    }

    /// Returns any other actions currently bound to the canonical equivalent of `shortcut`.
    public func conflicts(ifSetting action: HotkeyAction, to shortcut: String) -> [HotkeyAction] {
        guard let key = Self.canonicalShortcut(shortcut) else { return [] }
        return bindings
            .filter { $0.action != action && Self.canonicalShortcut($0.displayString) == key }
            .map(\.action)
    }

    /// Detects collisions involving enabled custom pipelines (against built-in actions or other enabled pipelines).
    /// `"share-safe-capture"` is linked to `.runPipelineSafeShare` when their canonical chords match.
    public func detectPipelineConflicts(pipelines: [PipelineDefinition]) -> [PipelineHotkeyConflict] {
        var actionsByKey: [String: [HotkeyAction]] = [:]
        for b in bindings {
            guard let key = Self.canonicalShortcut(b.displayString) else { continue }
            actionsByKey[key, default: []].append(b.action)
        }

        let safeShareKey = Self.canonicalShortcut(shortcut(for: .runPipelineSafeShare))
        var pipelinesByKey: [String: [String]] = [:]
        for pipe in pipelines where pipe.enabled {
            guard let key = Self.canonicalShortcut(pipe.shortcut) else { continue }
            if pipe.id == "share-safe-capture", let safeShareKey, key == safeShareKey {
                continue
            }
            pipelinesByKey[key, default: []].append(pipe.id)
        }

        return pipelinesByKey
            .compactMap { key, pipeIds -> PipelineHotkeyConflict? in
                let matchedActions = actionsByKey[key] ?? []
                guard (matchedActions.count + pipeIds.count) > 1 else { return nil }
                return PipelineHotkeyConflict(shortcut: key, pipelineIds: pipeIds, actions: matchedActions)
            }
            .sorted { $0.shortcut < $1.shortcut }
    }

    /// Counts distinct actively registered global hotkey slots across built-in actions and custom pipelines,
    /// avoiding double-counting `"share-safe-capture"` when it mirrors `.runPipelineSafeShare`.
    public static func countActiveGlobalBindings(
        actionStates: [HotkeyAction: HotkeyRegistrationState],
        pipelineStates: [String: HotkeyRegistrationState],
        pipelines: [PipelineDefinition],
        safeShareShortcut: String
    ) -> Int {
        let activeBuiltIn = actionStates.values.filter(\.isRegistered).count
        let activePipelines = pipelineStates.values.filter(\.isRegistered).count
        let safeShareKey = canonicalShortcut(safeShareShortcut)
        let mirrorsSafeShare = pipelines.contains { pipe in
            pipe.id == "share-safe-capture" &&
            pipe.enabled &&
            safeShareKey != nil &&
            canonicalShortcut(pipe.shortcut) == safeShareKey
        }
        let subtractMirror = mirrorsSafeShare &&
            actionStates[.runPipelineSafeShare]?.isRegistered == true &&
            pipelineStates["share-safe-capture"]?.isRegistered == true
        return max(0, activeBuiltIn + activePipelines - (subtractMirror ? 1 : 0))
    }

    /// Parses macOS glyph chords (`⇧⌘4`, `⌃⇧⌘Space`, `⌘,`, `⌥F5`). Returns `nil` for non-macOS chords (e.g. `Ctrl+Print`).
    public static func parseShortcut(_ displayString: String) -> ParsedShortcut? {
        var remaining = displayString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remaining.isEmpty else { return nil }
        var mods: ShortcutModifiers = []

        while let first = remaining.first {
            switch first {
            case "⌃":
                mods.insert(.control)
                remaining.removeFirst()
            case "⌥":
                mods.insert(.option)
                remaining.removeFirst()
            case "⇧":
                mods.insert(.shift)
                remaining.removeFirst()
            case "⌘":
                mods.insert(.command)
                remaining.removeFirst()
            default:
                let token = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { return nil }
                // Reject Windows/Linux word-style chords such as "Ctrl+Print" or "Alt+Print".
                if token.contains("+") || token == "Print" { return nil }
                let isFunctionKey = token.hasPrefix("F") && Int(token.dropFirst()) != nil
                guard !mods.isEmpty || isFunctionKey else { return nil }
                return ParsedShortcut(modifiers: mods, keyToken: token)
            }
        }
        return nil
    }

    /// Formats modifier flags and key token into canonical macOS display order (`⌃⌥⇧⌘<key>`).
    public static func formatShortcut(modifiers: ShortcutModifiers, keyToken: String) -> String {
        var out = ""
        if modifiers.contains(.control) { out.append("⌃") }
        if modifiers.contains(.option) { out.append("⌥") }
        if modifiers.contains(.shift) { out.append("⇧") }
        if modifiers.contains(.command) { out.append("⌘") }
        out.append(keyToken)
        return out
    }

    /// Formats currently held modifiers as a live key-capture preview (e.g. `"⌘…"`, `"⇧⌘…"`).
    public static func formatModifierPreview(modifiers: ShortcutModifiers) -> String {
        guard !modifiers.isEmpty else { return "" }
        return formatShortcut(modifiers: modifiers, keyToken: "…")
    }

    public func bindings(in category: HotkeyCategory) -> [HotkeyBinding] {
        bindings.filter { $0.action.category == category }
    }

    /// Full categorized System Tray / Menu-Bar projection exposing Open FerroCapture + every feature.
    public func buildTrayMenu(
        defaultProviderName: String,
        replaySeconds: Int,
        isRecording: Bool,
        hideDesktopIcons: Bool,
        recentCount: Int,
        screenRecordingGranted: Bool = true
    ) -> [TrayMenuSection] {
        func nonEmptyShortcut(for action: HotkeyAction) -> String? {
            let value = shortcut(for: action).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }

        let needsScreenSuffix: String? = screenRecordingGranted ? nil : "Permissions needed"
        var appItems: [TrayMenuItem] = []
        if isRecording {
            appItems.append(
                TrayMenuItem(
                    id: "stop_recording",
                    title: "Stop recording",
                    shortcut: nonEmptyShortcut(for: .recordVideo),
                    statusSuffix: "Active"
                )
            )
            appItems.append(
                TrayMenuItem(
                    id: "pause_resume_record",
                    title: HotkeyAction.pauseResumeRecord.title,
                    shortcut: nonEmptyShortcut(for: .pauseResumeRecord)
                )
            )
        }
        appItems.append(
            TrayMenuItem(
                id: "open_main_app",
                title: "Open FerroCapture",
                shortcut: nonEmptyShortcut(for: .openMainApp),
                statusSuffix: isRecording ? "Recording" : (!screenRecordingGranted ? "Permissions needed" : (replaySeconds > 0 ? "Replay \(replaySeconds)s · Ready" : "Ready"))
            )
        )
        if !screenRecordingGranted {
            appItems.append(
                TrayMenuItem(
                    id: "open_permissions",
                    title: "Allow access…",
                    statusSuffix: "Required"
                )
            )
        }

        var footerItems: [TrayMenuItem] = [
            TrayMenuItem(id: "save_target", title: "Save to", statusSuffix: "\(defaultProviderName) ▸"),
            TrayMenuItem(id: "recent_captures", title: "Recent captures", statusSuffix: "\(recentCount) items ▸"),
            TrayMenuItem(id: "run_pipeline", title: "Run a pipeline", statusSuffix: "▸"),
            TrayMenuItem(id: "open_vault", title: "Vault", shortcut: nonEmptyShortcut(for: .openVault)),
        ]
        if screenRecordingGranted {
            footerItems.append(
                TrayMenuItem(id: "open_permissions", title: "Privacy & Security…")
            )
        }
        footerItems.append(contentsOf: [
            TrayMenuItem(id: "open_settings", title: "Settings", shortcut: nonEmptyShortcut(for: .openSettings)),
            TrayMenuItem(id: "quit", title: "Quit", shortcut: "⌘Q"),
        ])

        return [
            TrayMenuSection(id: "app", heading: "FerroCapture", items: appItems),
            TrayMenuSection(id: "still", heading: "Pictures", items: [
                TrayMenuItem(id: "capture_region", title: HotkeyAction.captureRegion.title, shortcut: nonEmptyShortcut(for: .captureRegion), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_region_image", title: HotkeyAction.captureRegionImage.title, shortcut: nonEmptyShortcut(for: .captureRegionImage), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_window", title: HotkeyAction.captureWindow.title, shortcut: nonEmptyShortcut(for: .captureWindow), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_display", title: HotkeyAction.captureDisplay.title, shortcut: nonEmptyShortcut(for: .captureDisplay), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_scroll", title: HotkeyAction.captureScroll.title, shortcut: nonEmptyShortcut(for: .captureScroll), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "repeat_last_region", title: HotkeyAction.repeatLastRegion.title, shortcut: nonEmptyShortcut(for: .repeatLastRegion), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "self_timer_capture", title: HotkeyAction.selfTimerCapture.title, shortcut: "3s / 5s ▸", statusSuffix: needsScreenSuffix),
            ]),
            TrayMenuSection(id: "video", heading: "Recording and replay", items: [
                TrayMenuItem(id: "record_video", title: HotkeyAction.recordVideo.title, shortcut: nonEmptyShortcut(for: .recordVideo), statusSuffix: isRecording ? "Recording" : needsScreenSuffix),
                TrayMenuItem(id: "record_region_video", title: HotkeyAction.recordRegionVideo.title, shortcut: nonEmptyShortcut(for: .recordRegionVideo), statusSuffix: isRecording ? "Recording" : needsScreenSuffix),
                TrayMenuItem(id: "record_gif", title: HotkeyAction.recordGif.title, shortcut: nonEmptyShortcut(for: .recordGif), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "save_replay", title: replaySeconds > 0 ? "\(HotkeyAction.saveReplay.title) (\(replaySeconds)s)" : HotkeyAction.saveReplay.title, shortcut: nonEmptyShortcut(for: .saveReplay), statusSuffix: needsScreenSuffix ?? (replaySeconds > 0 ? nil : "Off")),
                TrayMenuItem(id: "pause_resume_record", title: HotkeyAction.pauseResumeRecord.title, shortcut: nonEmptyShortcut(for: .pauseResumeRecord)),
                TrayMenuItem(id: "presenter_draw", title: HotkeyAction.presenterDraw.title, shortcut: nonEmptyShortcut(for: .presenterDraw)),
            ]),
            TrayMenuSection(id: "tools", heading: "Tools", items: [
                TrayMenuItem(id: "ask_ai_region", title: HotkeyAction.askAiRegion.title, shortcut: nonEmptyShortcut(for: .askAiRegion)),
                TrayMenuItem(id: "ask_ai_replay", title: HotkeyAction.askAiReplay.title, shortcut: nonEmptyShortcut(for: .askAiReplay)),
                TrayMenuItem(id: "grab_text_ocr", title: HotkeyAction.grabTextOcr.title, shortcut: nonEmptyShortcut(for: .grabTextOcr), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "decode_qr", title: HotkeyAction.decodeQr.title, shortcut: nonEmptyShortcut(for: .decodeQr)),
                TrayMenuItem(id: "pin_clipboard", title: HotkeyAction.pinClipboard.title, shortcut: nonEmptyShortcut(for: .pinClipboard)),
                TrayMenuItem(id: "ruler_color_picker", title: HotkeyAction.rulerColorPicker.title, shortcut: nonEmptyShortcut(for: .rulerColorPicker), statusSuffix: needsScreenSuffix),
                TrayMenuItem(
                    id: "hide_desktop_icons",
                    title: HotkeyAction.hideDesktopIcons.title,
                    shortcut: nonEmptyShortcut(for: .hideDesktopIcons),
                    statusSuffix: hideDesktopIcons ? "On" : "Off"
                ),
            ]),
            TrayMenuSection(id: "footer", heading: "App", items: footerItems),
        ]
    }

    public static func presetBindings(for preset: HotkeyPreset) -> [HotkeyBinding] {
        switch preset {
        case .ferro:
            return [
                HotkeyBinding(action: .captureRegion, displayString: "⇧⌘4"),
                HotkeyBinding(action: .captureRegionImage, displayString: "⌥⌘4"),
                HotkeyBinding(action: .captureWindow, displayString: "⇧⌘W"),
                HotkeyBinding(action: .captureDisplay, displayString: "⇧⌘3"),
                HotkeyBinding(action: .captureScroll, displayString: "⇧⌘S"),
                HotkeyBinding(action: .repeatLastRegion, displayString: "⇧⌘L"),
                HotkeyBinding(action: .selfTimerCapture, displayString: "⇧⌘T"),
                HotkeyBinding(action: .recordVideo, displayString: "⇧⌘5"),
                HotkeyBinding(action: .recordRegionVideo, displayString: "⌥⌘5"),
                HotkeyBinding(action: .recordGif, displayString: "⇧⌘G"),
                HotkeyBinding(action: .saveReplay, displayString: "⇧⌘R"),
                HotkeyBinding(action: .pauseResumeRecord, displayString: "⇧⌘Space"),
                HotkeyBinding(action: .presenterDraw, displayString: "⇧⌘D"),
                HotkeyBinding(action: .toggleMic, displayString: "⇧⌘M"),
                HotkeyBinding(action: .askAiRegion, displayString: "⇧⌘A"),
                HotkeyBinding(action: .askAiReplay, displayString: "⌥⌘A"),
                HotkeyBinding(action: .grabTextOcr, displayString: "⇧⌘O"),
                HotkeyBinding(action: .decodeQr, displayString: "⇧⌘Q"),
                HotkeyBinding(action: .pinClipboard, displayString: "⌘⌥P"),
                HotkeyBinding(action: .rulerColorPicker, displayString: "⇧⌘P"),
                HotkeyBinding(action: .hideDesktopIcons, displayString: "⇧⌘H"),
                HotkeyBinding(action: .openMainApp, displayString: "⌘⌥F"),
                HotkeyBinding(action: .openVault, displayString: "⇧⌘V"),
                HotkeyBinding(action: .quickUploadLast, displayString: "⇧⌘U"),
                HotkeyBinding(action: .runPipelineSafeShare, displayString: "⇧⌘1"),
                HotkeyBinding(action: .openSettings, displayString: "⌘,"),
            ]
        case .macosNative:
            return presetBindings(for: .ferro).map { b in
                switch b.action {
                case .captureRegion: return HotkeyBinding(action: b.action, displayString: "⌃⇧⌘4")
                case .captureDisplay: return HotkeyBinding(action: b.action, displayString: "⌃⇧⌘3")
                case .recordVideo: return HotkeyBinding(action: b.action, displayString: "⌃⇧⌘5")
                default: return b
                }
            }
        case .cleanShot:
            return presetBindings(for: .ferro).map { b in
                switch b.action {
                case .captureRegion: return HotkeyBinding(action: b.action, displayString: "⇧⌘2")
                case .captureScroll: return HotkeyBinding(action: b.action, displayString: "⇧⌘6")
                case .grabTextOcr: return HotkeyBinding(action: b.action, displayString: "⇧⌘7")
                case .pinClipboard: return HotkeyBinding(action: b.action, displayString: "⇧⌘8")
                default: return b
                }
            }
        case .shareX:
            return presetBindings(for: .ferro).map { b in
                switch b.action {
                case .captureRegion: return HotkeyBinding(action: b.action, displayString: "Ctrl+Print")
                case .captureWindow: return HotkeyBinding(action: b.action, displayString: "Alt+Print")
                case .captureDisplay: return HotkeyBinding(action: b.action, displayString: "Print")
                case .recordVideo: return HotkeyBinding(action: b.action, displayString: "Shift+Print")
                default: return b
                }
            }
        }
    }
}
