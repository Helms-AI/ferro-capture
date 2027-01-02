import FerroCaptureKit
import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroCapture

final class CaptureAppearanceTests: XCTestCase {
    private func midnight() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "midnight.ferro-theme", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testAFontListUsesTheFirstFontThisMacHas() {
        let installed: Set<String> = ["Syne", "Menlo"]
        func family(_ list: String) -> String? { FontList.family(in: list, isInstalled: installed.contains) }
        XCTAssertEqual(family("\"Syne\", -apple-system, sans-serif"), "Syne")
        XCTAssertEqual(family("'Missing Sans', Menlo, monospace"), "Menlo")
        XCTAssertEqual(family("Syne"), "Syne")
        XCTAssertNil(family("-apple-system, BlinkMacSystemFont, Menlo"), "the system font comes first")
        XCTAssertNil(family("\"Missing Mono\", ui-monospace, Menlo"), "the system monospaced font comes first")
        XCTAssertNil(family("Missing Sans"))
        XCTAssertNil(family(""))
    }

    @MainActor
    func testOfficialCatalogMatchesTheEngine() async throws {
        let expected = ["ferro", "ferro-light", "obsidian", "paper", "cobalt", "cobalt-light", "high-contrast"]
        XCTAssertEqual(CaptureAppearance.presets.map(\.id), expected)
        XCTAssertEqual(CaptureAppearance.presets.map(\.id), FerroThemeResolver.builtInIDs)
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let appearance = CaptureAppearance(settings: .default, home: home)
        for preset in CaptureAppearance.presets {
            let mode: FerroThemePreferences.Mode = switch preset.id {
            case "ferro-light", "paper", "cobalt-light": .light
            case "high-contrast": .highContrast
            default: .dark
            }
            let preferences = FerroThemePreferences(theme: preset.id, mode: mode)
            let snapshot = try FerroThemeResolver.shared.resolve(preferences: preferences, system: .init(isDark: false))
            XCTAssertEqual(preset.name, snapshot.name)
            XCTAssertEqual(preset.isDark, mode != .light)
            XCTAssertEqual(preset.canvas, Color(ferroHex: snapshot.tokens.bgCanvas))
            XCTAssertEqual(preset.accent, Color(ferroHex: snapshot.tokens.accent))
            XCTAssertEqual(preset.radiusSm, CGFloat(snapshot.tokens.radiusSm))
            XCTAssertEqual(preset.buttonRadius, CGFloat(snapshot.tokens.atomButtonRadiusPx))
            XCTAssertEqual(preset.displayFont(16), .custom("Syne", size: 16))
            XCTAssertEqual(preset.monoFont(13), .custom("IBM Plex Mono", size: 13))
            XCTAssertTrue(appearance.select(preset.id))
            XCTAssertNil(appearance.lastError)
            let active = try FerroThemeResolver.shared.resolve(preferences: preferences, system: .current)
            XCTAssertEqual(appearance.style, UiThemeStyle(from: active))
        }
        XCTAssertFalse(appearance.select("../unknown"))
        XCTAssertEqual(appearance.selectedID, "high-contrast")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
    }

    @MainActor
    func testPortableMidnightLocalChoiceAndResumeAreReadOnly() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let config = home.appending(path: "appearance.json")
        let theme = home.appending(path: "themes/ada.midnight.ferro-theme.json")
        try FileManager.default.createDirectory(at: theme.deletingLastPathComponent(), withIntermediateDirectories: true)
        let package = try midnight()
        try package.write(to: theme, options: .atomic)
        let prefs = FerroThemePreferences(theme: "ada.midnight", mode: .dark, density: .compact, motion: .reduced)
        let data = try JSONEncoder().encode(prefs)
        try data.write(to: config, options: .atomic)
        var settings = AppSettings(themeId: "paper")
        let appearance = CaptureAppearance(settings: settings, home: home)
        XCTAssertEqual(appearance.selectedID, "paper")
        XCTAssertEqual(appearance.style.id, FerroThemeSystem.current.highContrast ? "high-contrast" : "paper")
        XCTAssertTrue(appearance.select(nil))
        XCTAssertNil(appearance.selectedID)
        XCTAssertNil(appearance.lastError)
        XCTAssertEqual(appearance.style.name, "Midnight")
        XCTAssertEqual(appearance.style.id, "ada.midnight")
        XCTAssertNil(appearance.style.fastAnimation)
        let snapshot = try FerroThemeResolver.shared.resolve(preferences: prefs, source: package, system: .current)
        XCTAssertEqual(appearance.style, UiThemeStyle(from: snapshot))
        if snapshot.mode == .dark {
            XCTAssertEqual(appearance.style.accent, Color(ferroHex: "#1d4ed8"))
            XCTAssertEqual(appearance.style.radiusSm, 6)
        }
        appearance.apply(to: &settings)
        XCTAssertTrue(settings.followsSharedAppearance)
        XCTAssertEqual(settings.themeId, "paper")
        XCTAssertEqual(CaptureAppearance(settings: settings, home: home).style, appearance.style)
        XCTAssertEqual(try Data(contentsOf: config), data)
        XCTAssertEqual(try Data(contentsOf: theme), package)

        let lastValid = appearance.style
        try Data("{}".utf8).write(to: theme, options: .atomic)
        appearance.refresh()
        XCTAssertEqual(appearance.lastError, .invalidTheme)
        XCTAssertEqual(appearance.style, lastValid)
        let cold = CaptureAppearance(settings: .default, home: home)
        XCTAssertEqual(cold.lastError, .invalidTheme)
        XCTAssertEqual(cold.style, UiThemeStyle(from: try FerroThemeResolver.shared.fallback(system: .current)))
        try package.write(to: theme, options: .atomic)
        cold.refresh()
        XCTAssertNil(cold.lastError)
        XCTAssertEqual(cold.style, lastValid)
    }

    @MainActor
    func testAbsentMalformedAndAtomicallyReplacedPreferences() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let appearance = CaptureAppearance(settings: .default, home: home)
        let fallback = UiThemeStyle(from: try FerroThemeResolver.shared.fallback(system: .current))
        XCTAssertNil(appearance.lastError)
        XCTAssertEqual(appearance.style, fallback)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let config = home.appending(path: "appearance.json")
        try Data("invalid".utf8).write(to: config, options: .atomic)
        appearance.refresh()
        XCTAssertEqual(appearance.lastError, .invalidPreferences)
        XCTAssertEqual(appearance.style, fallback)
        let prefs = FerroThemePreferences(theme: "cobalt", mode: .dark)
        try JSONEncoder().encode(prefs).write(to: config, options: .atomic)
        for _ in 0..<100 where appearance.lastError != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(appearance.lastError)
        XCTAssertEqual(appearance.style.id, FerroThemeSystem.current.highContrast ? "high-contrast" : "cobalt")
    }

    @MainActor
    func testLegacyBlueUsesCobaltWithoutRewritingTheSavedID() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        var saved = AppSettings(themeId: "helms")
        let appearance = CaptureAppearance(settings: saved, home: home)
        XCTAssertEqual(appearance.selectedID, "cobalt")
        XCTAssertEqual(appearance.style.id, FerroThemeSystem.current.highContrast ? "high-contrast" : "cobalt")
        appearance.apply(to: &saved)
        XCTAssertEqual(saved.themeOverrideID, "helms")
        let missing = CaptureAppearance(settings: AppSettings(themeId: "absent"), home: home)
        XCTAssertEqual(missing.lastError, .invalidTheme)
        missing.apply(to: &saved)
        XCTAssertEqual(saved.themeOverrideID, "absent")
        XCTAssertTrue(missing.select(nil))
        XCTAssertNil(missing.lastError)
        missing.apply(to: &saved)
        XCTAssertNil(saved.themeOverrideID)
    }

    func testFreshSettingsAndExplicitSharedChoiceSurviveUnrelatedSaves() throws {
        struct SavedChoice: Decodable {
            let followsSharedAppearance: Bool?
            let themeId: String
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppSettingsStore(stateDirectory: dir)
        for json in ["{}", #"{"themeId":"paper","followsSharedAppearance":true}"#] {
            var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            settings.keepInTray.toggle()
            try store.save(settings)
            let saved = try JSONDecoder().decode(SavedChoice.self, from: Data(contentsOf: store.fileURL))
            XCTAssertEqual(saved.followsSharedAppearance, true)
            XCTAssertEqual(saved.themeId, json == "{}" ? "ferro" : "paper")
        }
    }

    func testLegacyChoicesSurviveFallbackAndCanResumeSharedAppearance() throws {
        for id in ["ferro", "paper", "helms", "ada.midnight", "missing"] {
            let data = Data(#"{"themeId":"\#(id)"}"#.utf8)
            var settings = try JSONDecoder().decode(AppSettings.self, from: data)
            XCTAssertEqual(settings.themeOverrideID, id)
            settings.followsSharedAppearance = true
            XCTAssertNil(settings.themeOverrideID)
            XCTAssertEqual(settings.themeId, id)
            settings.themeId = "obsidian"
            XCTAssertEqual(settings.themeOverrideID, "obsidian")
        }
    }
}
