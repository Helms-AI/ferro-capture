import Combine
import FerroCaptureKit
import FerroUIThemeKit
import Foundation
import Observation

/// The app model owns one reader. Only explicit choices change Capture's settings.
@MainActor
@Observable
final class CaptureAppearance {
    private let reader: FerroThemeReader?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored var didApply: ((UiThemeStyle) -> Void)?

    private var localID: String
    private(set) var selectedID: String?
    private(set) var style: UiThemeStyle
    private(set) var lastError: FerroThemeError?
    /// What became of the theme's optional style file. Nil without a theme engine.
    private(set) var styleFile: FerroThemeStyle?

    // Resolve each swatch in its own mode, independently of this Mac's appearance.
    static let presets: [UiThemeStyle] = FerroThemeResolver.builtInIDs.compactMap { id in
        guard let snapshot = try? FerroThemeResolver.shared.resolve(
            preferences: preferences(for: id), system: .init(isDark: false)
        ) else { return nil }
        return UiThemeStyle(from: snapshot)
    }

    init(settings: AppSettings, home: URL? = nil) {
        localID = settings.themeId
        // The former blue preset is now Cobalt. Keep the saved ID until a new choice.
        let selection = settings.themeOverrideID.map { $0 == "helms" ? "cobalt" : $0 }
        selectedID = selection
        let source = try? FerroThemeReader(home: home, override: selection.map(Self.preferences))
        reader = source
        style = UiThemeStyle(from: source?.snapshot)
        styleFile = source?.snapshot.style
        guard let source else {
            lastError = .engineUnavailable
            return
        }
        lastError = source.lastError
        source.$snapshot.dropFirst().sink { [weak self] snapshot in
            guard let self else { return }
            let updated = UiThemeStyle(from: snapshot)
            style = updated
            styleFile = snapshot.style
            didApply?(updated)
        }.store(in: &subscriptions)
        source.$lastError.dropFirst().sink { [weak self] error in
            self?.lastError = error
        }.store(in: &subscriptions)
    }

    func select(_ id: String?) -> Bool {
        guard let reader else { return false }
        if let id {
            guard FerroThemeResolver.builtInIDs.contains(id) else { return false }
            localID = id
        }
        selectedID = id
        reader.override = id.map(Self.preferences)
        return true
    }

    var notice: String? {
        switch lastError {
        case nil: Self.styleNotice(styleFile)
        case .engineUnavailable: "The theme engine is unavailable. Using system colors."
        case .invalidPreferences: "The shared appearance settings could not be read. Keeping the current theme."
        case .invalidTheme, .invalidSnapshot: "The selected theme is unavailable. Keeping the current theme."
        }
    }

    /// Why the theme's style file is not in use. Nil if it is, or if there is none.
    static func styleNotice(_ file: FerroThemeStyle?) -> String? {
        let problem: String
        switch file?.status {
        case nil, .none?, .applied: return nil
        case .mismatch: problem = "Its style file belongs to another theme or version, so it is not used."
        case .invalid: problem = "Its style file has a mistake, so it is not used."
        case .contrastFailed: problem = "Its style file has text that cannot be read on its background, so it is not used."
        }
        guard let reason = file?.reason, !reason.isEmpty else { return "The theme works. " + problem }
        return "The theme works. \(problem) Details: \(reason)"
    }

    func refresh() {
        reader?.refresh()
    }

    func apply(to settings: inout AppSettings) {
        settings.themeId = localID
        settings.followsSharedAppearance = selectedID == nil
    }

    private nonisolated static func preferences(for id: String) -> FerroThemePreferences {
        let mode: FerroThemePreferences.Mode = switch id {
        case "paper", "ferro-light", "cobalt-light": .light
        case "high-contrast": .highContrast
        case "ferro", "obsidian", "cobalt": .dark
        default: .system
        }
        return FerroThemePreferences(theme: id, mode: mode)
    }
}
