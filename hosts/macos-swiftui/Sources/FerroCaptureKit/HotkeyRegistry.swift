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

    public mutating func applyPreset(_ newPreset: HotkeyPreset) {
        preset = newPreset
        bindings = Self.presetBindings(for: newPreset)
    }

    public func detectConflicts() -> [HotkeyConflict] {
        var grouped: [String: [HotkeyAction]] = [:]
        for b in bindings {
            let key = b.displayString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            grouped[key, default: []].append(b.action)
        }
        return grouped
            .filter { $0.value.count > 1 }
            .map { HotkeyConflict(shortcut: $0.key, actions: $0.value) }
            .sorted { $0.shortcut < $1.shortcut }
    }

    /// Returns any other actions currently bound to `shortcut`.
    public func conflicts(ifSetting action: HotkeyAction, to shortcut: String) -> [HotkeyAction] {
        let key = shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        return bindings
            .filter { $0.action != action && $0.displayString.trimmingCharacters(in: .whitespacesAndNewlines) == key }
            .map(\.action)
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
        let needsScreenSuffix: String? = screenRecordingGranted ? nil : "Permissions needed"
        var appItems: [TrayMenuItem] = [
            TrayMenuItem(
                id: "open_main_app",
                title: "Open FerroCapture",
                shortcut: shortcut(for: .openMainApp),
                statusSuffix: isRecording ? "Recording" : (screenRecordingGranted ? "Replay \(replaySeconds)s · Ready" : "Permissions needed")
            ),
        ]
        if !screenRecordingGranted {
            appItems.append(
                TrayMenuItem(
                    id: "open_permissions",
                    title: "Setup Privacy & Security…",
                    statusSuffix: "Required"
                )
            )
        }

        var footerItems: [TrayMenuItem] = [
            TrayMenuItem(id: "save_target", title: "Save Target", statusSuffix: "\(defaultProviderName) ▸"),
            TrayMenuItem(id: "recent_captures", title: "Recent Captures", statusSuffix: "\(recentCount) items ▸"),
            TrayMenuItem(id: "run_pipeline", title: "Run Pipeline", statusSuffix: "▸"),
            TrayMenuItem(id: "open_vault", title: "Vault", shortcut: shortcut(for: .openVault)),
        ]
        if screenRecordingGranted {
            footerItems.append(
                TrayMenuItem(id: "open_permissions", title: "Privacy & Security…")
            )
        }
        footerItems.append(contentsOf: [
            TrayMenuItem(id: "open_settings", title: "Settings", shortcut: shortcut(for: .openSettings)),
            TrayMenuItem(id: "quit", title: "Quit", shortcut: "⌘Q"),
        ])

        return [
            TrayMenuSection(id: "app", heading: "FerroCapture", items: appItems),
            TrayMenuSection(id: "still", heading: "Capture Still", items: [
                TrayMenuItem(id: "capture_region", title: "Capture Region", shortcut: shortcut(for: .captureRegion), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_window", title: "Smart Window", shortcut: shortcut(for: .captureWindow), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_display", title: "Fullscreen / Display", shortcut: shortcut(for: .captureDisplay), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "capture_scroll", title: "Scrolling 2D Capture", shortcut: shortcut(for: .captureScroll), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "repeat_last_region", title: "Repeat Last Region", shortcut: shortcut(for: .repeatLastRegion), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "self_timer_capture", title: "Self-Timer Capture", shortcut: "3s / 5s ▸", statusSuffix: needsScreenSuffix),
            ]),
            TrayMenuSection(id: "video", heading: "Video & Motion", items: [
                TrayMenuItem(id: "record_video", title: "Record Video 4K", shortcut: shortcut(for: .recordVideo), statusSuffix: isRecording ? "Recording" : needsScreenSuffix),
                TrayMenuItem(id: "record_gif", title: "Record GIF / WebP", shortcut: shortcut(for: .recordGif), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "save_replay", title: "Save Rolling Replay (\(replaySeconds)s)", shortcut: shortcut(for: .saveReplay), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "pause_resume_record", title: "Pause / Resume Recording", shortcut: shortcut(for: .pauseResumeRecord)),
                TrayMenuItem(id: "presenter_draw", title: "Presenter Draw & Laser", shortcut: shortcut(for: .presenterDraw)),
            ]),
            TrayMenuSection(id: "tools", heading: "Tools & Utilities", items: [
                TrayMenuItem(id: "ask_ai_region", title: "Ask AI About Region", shortcut: shortcut(for: .askAiRegion)),
                TrayMenuItem(id: "grab_text_ocr", title: "Grab Text (Offline OCR)", shortcut: shortcut(for: .grabTextOcr), statusSuffix: needsScreenSuffix),
                TrayMenuItem(id: "decode_qr", title: "Decode QR / Barcode", shortcut: shortcut(for: .decodeQr)),
                TrayMenuItem(id: "pin_clipboard", title: "Pin Clipboard to Screen", shortcut: shortcut(for: .pinClipboard)),
                TrayMenuItem(id: "ruler_color_picker", title: "Ruler & Color Picker", shortcut: shortcut(for: .rulerColorPicker), statusSuffix: needsScreenSuffix),
                TrayMenuItem(
                    id: "hide_desktop_icons",
                    title: "Hide Desktop Icons",
                    shortcut: shortcut(for: .hideDesktopIcons),
                    statusSuffix: hideDesktopIcons ? "On" : "Off"
                ),
            ]),
            TrayMenuSection(id: "footer", heading: "Destinations & App", items: footerItems),
        ]
    }

    public static func presetBindings(for preset: HotkeyPreset) -> [HotkeyBinding] {
        switch preset {
        case .ferro:
            return [
                HotkeyBinding(action: .captureRegion, displayString: "⇧⌘4"),
                HotkeyBinding(action: .captureWindow, displayString: "⇧⌘W"),
                HotkeyBinding(action: .captureDisplay, displayString: "⇧⌘3"),
                HotkeyBinding(action: .captureScroll, displayString: "⇧⌘S"),
                HotkeyBinding(action: .repeatLastRegion, displayString: "⇧⌘L"),
                HotkeyBinding(action: .selfTimerCapture, displayString: "⇧⌘T"),
                HotkeyBinding(action: .recordVideo, displayString: "⇧⌘5"),
                HotkeyBinding(action: .recordGif, displayString: "⇧⌘G"),
                HotkeyBinding(action: .saveReplay, displayString: "⇧⌘R"),
                HotkeyBinding(action: .pauseResumeRecord, displayString: "⇧⌘Space"),
                HotkeyBinding(action: .presenterDraw, displayString: "⇧⌘D"),
                HotkeyBinding(action: .toggleMic, displayString: "⇧⌘M"),
                HotkeyBinding(action: .askAiRegion, displayString: "⇧⌘A"),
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
