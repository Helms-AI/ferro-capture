import AppKit
import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroCapture

final class ThemeValuesTests: XCTestCase {
    private struct Package: Encodable {
        struct Variant: Encodable {
            let mode: String
            let base: String
            let tokens: [String: Value]
        }
        let schema_version = 1
        let contract_id = "@ferro/theme-schema@1"
        let id = "sample"
        let name = "Sample"
        let version = "1.0.0"
        let variants: [Variant]
    }

    private enum Value: Encodable, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral {
        case number(Int)
        case text(String)
        init(integerLiteral value: Int) { self = .number(value) }
        init(stringLiteral value: String) { self = .text(value) }
        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let value): try container.encode(value)
            case .text(let value): try container.encode(value)
            }
        }
    }

    private func snapshot(_ tokens: [String: Value], motion: FerroThemePreferences.Motion = .system) throws -> FerroThemeSnapshot {
        let package = Package(variants: [.init(mode: "dark", base: "ferro", tokens: tokens)])
        return try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.sample", mode: .dark, motion: motion),
            source: JSONEncoder().encode(package), system: .init(isDark: true)
        )
    }

    private func style(_ tokens: [String: Value]) throws -> UiThemeStyle { UiThemeStyle(from: try snapshot(tokens)) }

    func testCornersScaleFromTheSmallCorner() throws {
        let square = try style(["radius_sm": 0, "atom_button_radius_px": 0, "atom_input_radius_px": 0, "atom_badge_radius_px": 0])
        XCTAssertEqual([square.radiusXs, square.radiusInner, square.radiusSm, square.radiusMd, square.radiusLg], [0, 0, 0, 0, 0])
        XCTAssertEqual([square.buttonRadius, square.inputRadius, square.badgeRadius], [0, 0, 0])

        let round = try style(["radius_sm": 12, "atom_button_radius_px": 16, "atom_input_radius_px": 10, "atom_badge_radius_px": 6])
        XCTAssertEqual([round.radiusXs, round.radiusInner, round.radiusSm, round.radiusMd, round.radiusLg], [2, 11, 12, 24, 36])
        XCTAssertEqual([round.buttonRadius, round.inputRadius, round.badgeRadius], [16, 10, 6])

        let missing = UiThemeStyle(from: nil)
        XCTAssertEqual([missing.radiusXs, missing.radiusInner, missing.radiusSm, missing.radiusMd, missing.radiusLg], [2, 3, 4, 8, 12])
    }

    func testSpacingFollowsTheThemeUpToTwiceTheDefault() throws {
        func steps(_ style: UiThemeStyle) -> [CGFloat] {
            [style.spaceXs, style.spaceSm, style.spaceMd, style.spaceLg, style.spaceXl]
        }
        XCTAssertEqual(steps(UiThemeStyle(from: nil)), [4, 8, 12, 16, 24])
        XCTAssertEqual(steps(try style([:])), [4, 8, 12, 16, 24])
        XCTAssertEqual(
            steps(try style(["space_xs": 6, "space_sm": 10, "space_md": 18, "space_lg": 22, "space_xl": 40])),
            [6, 10, 18, 22, 40]
        )
        XCTAssertEqual(
            steps(try style(["space_xs": 128, "space_sm": 128, "space_md": 128, "space_lg": 128, "space_xl": 128])),
            [8, 16, 24, 32, 48]
        )
    }

    func testMotionStopsForZeroDurationsReducedMotionAndAMissingTheme() throws {
        let timed: [String: Value] = ["dur_fast_ms": 100, "dur_med_ms": 250, "dur_slow_ms": 500]
        let moving = UiThemeStyle(from: try snapshot(timed))
        XCTAssertEqual(moving.fastAnimation, .easeOut(duration: 0.1))
        XCTAssertEqual(moving.mediumSeconds, 0.25)
        XCTAssertEqual(moving.slowSeconds, 0.5)
        let still = [
            UiThemeStyle(from: try snapshot(["dur_fast_ms": 0, "dur_med_ms": 0, "dur_slow_ms": 0])),
            UiThemeStyle(from: try snapshot(timed, motion: .reduced)),
            UiThemeStyle(from: nil),
        ]
        for style in still {
            XCTAssertNil(style.fastAnimation)
            XCTAssertNil(style.mediumAnimation)
            XCTAssertNil(style.slowAnimation)
            XCTAssertEqual([style.mediumSeconds, style.slowSeconds], [0, 0])
        }
    }

    func testTextUsesTheThemeSansAndMonoFamilies() throws {
        let themed = try style(["font_sans": "Georgia", "font_mono": "Menlo"])
        XCTAssertEqual(themed.sansFont(12), .custom("Georgia", size: 12).weight(.regular))
        XCTAssertEqual(themed.sansFont(12, weight: .semibold), .custom("Georgia", size: 12).weight(.semibold))
        XCTAssertEqual(themed.inheritedFont, .custom("Georgia", size: 13))
        XCTAssertEqual(themed.appKitSansFont(12, weight: .semibold).familyName, "Georgia")
        XCTAssertEqual(themed.appKitMonoFont(11).familyName, "Menlo")
        for style in [try style([:]), UiThemeStyle(from: nil)] {
            XCTAssertEqual(style.sansFont(12, weight: .medium), .system(size: 12, weight: .medium))
            XCTAssertNil(style.inheritedFont, "controls keep their own size with the system font")
            XCTAssertEqual(style.appKitSansFont(12, weight: .semibold), .systemFont(ofSize: 12, weight: .semibold))
        }
    }

    func testColorsComeFromTheirOwnValues() throws {
        let themed = try style([
            "border_row": "#010203", "focus_ring": "#ffee00", "accent_soft": "#200000", "success_soft": "#002000",
            "warning_soft": "#202000", "danger_soft": "#300000", "info": "#60a0ff", "info_soft": "#000020",
            "chart_series_2": "#70c0ff", "chart_series_3": "#70ffc0",
            "terminal_bg": "#000000", "terminal_fg": "#fafafa", "terminal_ansi_muted": "#b0b0b0", "terminal_ansi_blue": "#80b0ff",
        ])
        let expected: [(Color, String)] = [
            (themed.borderRow, "#010203"), (themed.focusRing, "#ffee00"), (themed.accentSoft, "#200000"),
            (themed.successSoft, "#002000"), (themed.warningSoft, "#202000"), (themed.dangerSoft, "#300000"),
            (themed.info, "#60a0ff"), (themed.infoSoft, "#000020"),
            (themed.systemAudioTrack, "#70c0ff"), (themed.microphoneTrack, "#70ffc0"),
            (themed.terminalBg, "#000000"), (themed.terminalFg, "#fafafa"),
            (themed.terminalMuted, "#b0b0b0"), (themed.terminalBlue, "#80b0ff"),
        ]
        for (color, hex) in expected { XCTAssertEqual(color, Color(ferroHex: hex)) }
    }

    /// Every text and background pair that the themed fills introduce.
    func testTextStaysReadableOnThemedFills() throws {
        typealias Key = KeyPath<FerroResolvedTokens, String>
        let pairs: [(text: Key, fill: Key)] = [
            (\.textPrimary, \.accentSoft), (\.textSecondary, \.accentSoft), (\.textPrimary, \.warningSoft),
            (\.textPrimary, \.dangerSoft), (\.textPrimary, \.infoSoft), (\.success, \.successSoft), (\.warning, \.warningSoft),
            (\.textPrimary, \.bgRail), (\.textSecondary, \.bgRail),
            (\.terminalFg, \.terminalBg), (\.terminalAnsiMuted, \.terminalBg), (\.terminalAnsiBlue, \.terminalBg),
        ]
        for id in FerroThemeResolver.builtInIDs {
            let mode = builtInMode(id)
            let tokens = try builtIn(id).tokens
            for pair in pairs {
                let text = tokens[keyPath: pair.text], fill = tokens[keyPath: pair.fill]
                XCTAssertGreaterThanOrEqual(
                    contrast(text, fill), mode == .highContrast ? 7 : 4.5, "\(id): \(text) on \(fill)"
                )
            }
        }
    }

    /// Small words and links use the accent text color. In dark Ferro the plain accent is too dark for them.
    func testAccentTextComesFromTheThemeAndStaysReadable() throws {
        for id in FerroThemeResolver.builtInIDs {
            let snapshot = try builtIn(id)
            XCTAssertEqual(UiThemeStyle(from: snapshot).accentText, Color(ferroHex: snapshot.accentText), id)
            for fill in [snapshot.tokens.bgCanvas, snapshot.tokens.bgSurface, snapshot.tokens.bgElevated] {
                XCTAssertGreaterThanOrEqual(
                    contrast(snapshot.accentText, fill), 4.5, "\(id): \(snapshot.accentText) on \(fill)"
                )
            }
        }
        let ferro = UiThemeStyle(from: try builtIn("ferro"))
        XCTAssertEqual(ferro.accentText, Color(ferroHex: "#ff978b"))
        XCTAssertEqual(ferro.accent, Color(ferroHex: "#dc2626"), "fills and icons keep the plain accent")
    }

    /// Reads the app's source, so a new label in the plain accent fails here.
    func testSmallTextDoesNotUseThePlainAccent() throws {
        let host = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let sources = host.appending(path: "Sources/FerroCapture")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            for line in plainAccentText(in: try String(contentsOf: file, encoding: .utf8)) {
                XCTFail("\(file.lastPathComponent):\(line) draws text in theme.accent. Use theme.accentText.")
            }
        }
    }

    func testThePlainAccentCheckTellsTextFromIcons() {
        func lines(_ view: String, _ color: String) -> [Int] {
            plainAccentText(in: "\(view)\n    .font(theme.sansFont(11))\n    .foregroundStyle(\(color))")
        }
        XCTAssertEqual(lines("Text(\"Open\")", "theme.accent"), [3])
        XCTAssertEqual(lines("Button(\"Open\") {\n    open()\n}", "on ? theme.accent : theme.textMuted"), [5])
        XCTAssertEqual(lines("Text(\"Open\")", "theme.accentText"), [])
        XCTAssertEqual(lines("Text(\"Open\")", "theme.accentFg"), [])
        XCTAssertEqual(lines("Image(systemName: \"checkmark\")", "theme.accent"), [])
        XCTAssertEqual(lines("Text(\"CAPTURE\")", "theme.accent"), [], "the wordmark keeps the accent")
        XCTAssertEqual(lines("Text(\"\u{25C6}\")", "theme.accent"), [], "the diamond is an icon")
    }

    /// Line numbers where a text view's `foregroundStyle` names the plain accent.
    private func plainAccentText(in source: String) -> [Int] {
        let drawnInAccent = [#"Text("CAPTURE")"#, "Text(\"\u{25C6}\")"]
        let lines = source.components(separatedBy: "\n")
        return lines.indices.filter { index in
            guard lines[index].range(of: #"foreground(Style|Color)\(.*theme\.accent\b"#, options: .regularExpression) != nil,
                  let view = lines[...index].last(where: {
                      $0.range(of: #"\b(Text|Button|Label|Link|Image|Circle|Rectangle)\("#, options: .regularExpression) != nil
                  })
            else { return false }
            return view.range(of: #"\b(Image|Circle|Rectangle)\("#, options: .regularExpression) == nil
                && !drawnInAccent.contains { view.contains($0) }
        }.map { $0 + 1 }
    }

    private func builtInMode(_ id: String) -> FerroThemePreferences.Mode {
        switch id {
        case "ferro-light", "paper", "cobalt-light": .light
        case "high-contrast": .highContrast
        default: .dark
        }
    }

    private func builtIn(_ id: String) throws -> FerroThemeSnapshot {
        try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: id, mode: builtInMode(id)), system: .init(isDark: false)
        )
    }

    private func contrast(_ first: String, _ second: String) -> Double {
        func luminance(_ hex: String) -> Double {
            let value = Int(hex.dropFirst(), radix: 16) ?? 0
            let parts = [16, 8, 0].map { shift -> Double in
                let part = Double((value >> shift) & 0xFF) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let values = [luminance(first), luminance(second)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }
}
