import FerroCaptureKit
import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroCapture

/// The optional style file of a theme: what the app takes from it, and what it ignores.
@MainActor
final class ThemeStyleTests: XCTestCase {
    private func theme(radius: Int = 4) -> Data {
        Data("""
        {"schema_version":1,"contract_id":"@ferro/theme-schema@1","id":"sample","name":"Sample","version":"1.0.0",
         "variants":[{"mode":"dark","base":"ferro","tokens":{"radius_sm":\(radius)}}]}
        """.utf8)
    }

    private func styleFile(_ tokens: String, id: String = "sample") -> Data {
        Data("""
        {"schema_version":1,"contract_id":"@ferro/theme-style@1","id":"\(id)","version":"1.0.0",
         "variants":[{"mode":"dark","tokens":{\(tokens)}}]}
        """.utf8)
    }

    private func resolve(_ style: Data?, radius: Int = 4, motion: FerroThemePreferences.Motion = .full) throws -> FerroThemeSnapshot {
        try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.sample", mode: .dark, motion: motion),
            source: theme(radius: radius), style: style, system: .init(isDark: true)
        )
    }

    private func look(_ tokens: String, motion: FerroThemePreferences.Motion = .full) throws -> UiThemeStyle {
        let snapshot = try resolve(styleFile(tokens), motion: motion)
        XCTAssertEqual(snapshot.style?.status, .applied, snapshot.style?.reason ?? "")
        return UiThemeStyle(from: snapshot)
    }

    // MARK: Without a style file

    func testWithoutAStyleTheAppKeepsItsOwnLook() throws {
        var looks = CaptureAppearance.presets + [UiThemeStyle(from: nil)]
        looks.append(UiThemeStyle(from: try resolve(nil)))
        for look in looks {
            XCTAssertEqual(look.choices, ThemeStyleChoices(), look.id)
            XCTAssertEqual(look.borderWidth, 1)
            XCTAssertEqual(look.checkboxPlate, .clear)
            XCTAssertEqual(look.noteLines, 1)
            XCTAssertEqual(look.focusWidth, 1.5)
            XCTAssertEqual([look.radiusMd, look.radiusLg], [look.radiusSm * 2, look.radiusSm * 3])
            for size in [9.5, 11, 12.5, 14, 56] as [CGFloat] {
                XCTAssertEqual(look.textSize(size), size)
                XCTAssertEqual(look.codeSize(size), size)
            }
            XCTAssertEqual(look.headingSize(18), 18)
            XCTAssertEqual(look.headingFont(18), look.displayFont(18))
            XCTAssertEqual(look.labelFont(12, weight: .medium), look.sansFont(12, weight: .medium))
            XCTAssertEqual(look.iconFont(13), .system(size: 13))
            XCTAssertNil(look.headingTracking(18))
            XCTAssertNil(look.bodyLineSpacing)
            XCTAssertNil(look.headingLineSpacing(18))
            XCTAssertEqual(look.disabledOpacity(0.35), 0.35)
            XCTAssertEqual(look.pressScale, 1)
            XCTAssertFalse(look.restylesButtons)
            XCTAssertEqual(look.textFit, 1)
            XCTAssertEqual(look.selectedFill(look.elevated), look.elevated)
            XCTAssertEqual(look.selectedText(look.textPrimary), look.textPrimary)
            XCTAssertEqual(look.link(or: look.textPrimary), look.textPrimary)
            XCTAssertEqual(look.overlayFill(look.surface.opacity(0.96)), look.surface.opacity(0.96))
            XCTAssertEqual(look.overlayBorder, look.borderStrong)
            XCTAssertEqual(look.shadow(0.45), .black.opacity(0.45))
            XCTAssertEqual(look.onPanel, look)
            XCTAssertEqual(look.keepingTextSizes, look)
        }
    }

    func testAStyleChangesOnlyTheValuesItSets() throws {
        var expected = ThemeStyleChoices()
        expected.borderWidth = 2
        let plain = UiThemeStyle(from: try resolve(nil))
        let styled = try look(#""border_width_px":2"#)
        XCTAssertEqual(styled.choices, expected)
        XCTAssertEqual(styled.radiusMd, plain.radiusMd)
        XCTAssertEqual(styled.textSize(12.5), 12.5)
        XCTAssertEqual(styled.shadow(0.4), plain.shadow(0.4))
    }

    // MARK: Each value

    func testColorsComeFromTheStyle() throws {
        let look = try look("""
        "overlay_bg":"#101820","overlay_border":"#405060","shadow_color":"#000010","shadow_strength":30,
        "hover_bg":"#181c24","pressed_bg":"#202630","selected_bg":"#f0f0f0","selected_fg":"#101010","link":"#9fd0ff",
        "diff_added":"#7ccd8e","diff_added_bg":"#0a200f","diff_removed":"#fb9890","diff_removed_bg":"#2a0f0c"
        """)
        XCTAssertEqual(look.overlayFill(look.surface.opacity(0.9)), Color(ferroHex: "#101820"))
        XCTAssertEqual(look.overlayBorder, Color(ferroHex: "#405060"))
        XCTAssertEqual(look.shadow(0.45), Color(ferroHex: "#000010").opacity(0.3))
        XCTAssertEqual(look.choices.hoverFill, Color(ferroHex: "#181c24"))
        XCTAssertEqual(look.choices.pressedFill, Color(ferroHex: "#202630"))
        XCTAssertEqual(look.selectedFill(look.elevated), Color(ferroHex: "#f0f0f0"))
        XCTAssertEqual(look.selectedText(look.textPrimary), Color(ferroHex: "#101010"))
        XCTAssertEqual(look.checkboxPlate, look.surface, "the checkbox must stay visible on any selected fill")
        XCTAssertEqual(look.link(or: look.textPrimary), Color(ferroHex: "#9fd0ff"))
        XCTAssertEqual(look.choices.added, .init(text: Color(ferroHex: "#7ccd8e"), fill: Color(ferroHex: "#0a200f")))
        XCTAssertEqual(look.choices.removed, .init(text: Color(ferroHex: "#fb9890"), fill: Color(ferroHex: "#2a0f0c")))
        XCTAssertTrue(look.restylesButtons)
        // The engine checks the link color on the overlay, and not the accent or the quietest text.
        XCTAssertEqual(look.onPanel.accentText, Color(ferroHex: "#9fd0ff"))
        XCTAssertEqual(look.onPanel.textMuted, look.textSecondary)
    }

    func testCornersAndLinesComeFromTheStyle() throws {
        let look = try look(#""radius_md":10,"radius_lg":14,"border_width_px":0,"focus_ring_width_px":3"#)
        XCTAssertEqual([look.radiusSm, look.radiusMd, look.radiusLg], [4, 10, 14])
        XCTAssertEqual(look.borderWidth, 0)
        XCTAssertEqual(look.focusWidth, 3)
    }

    func testTextComesFromTheStyle() throws {
        let look = try look("""
        "body_size_px":14,"caption_size_px":12,"code_size_px":13,"heading_size_px":30,"heading_weight":800,"label_weight":700,
        "body_line_height_percent":150,"heading_line_height_percent":140,"heading_tracking":"wide"
        """)
        XCTAssertEqual(look.textSize(13), 14)
        XCTAssertEqual(look.textSize(12), 13)
        XCTAssertEqual(look.textSize(11), 12)
        XCTAssertEqual(look.textSize(56), 56, "the countdown has its own size")
        XCTAssertEqual(look.codeSize(11), 12)
        let title = 18 * 1.35 as CGFloat
        XCTAssertEqual(look.headingSize(18), title, accuracy: 0.001, "larger headings do not fit the panels")
        XCTAssertEqual(look.labelFont(12, weight: .medium), look.sansFont(12, weight: .bold))
        XCTAssertEqual(look.headingFont(18), .custom("Syne", size: look.headingSize(18)).weight(.heavy))
        XCTAssertEqual(try XCTUnwrap(look.headingTracking(18)), title * 0.04, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(look.bodyLineSpacing), 14 * 0.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(look.headingLineSpacing(18)), title * 0.2, accuracy: 0.001)
        XCTAssertEqual(look.inheritedFont, .system(size: 14))
        XCTAssertEqual(look.displayFont(13.5), .custom("Syne", size: 13.5), "the wordmark keeps its size")
    }

    func testBarsAndPanelsOfAFixedSizeKeepTheirTextSizes() throws {
        let look = try look(#""body_size_px":15,"caption_size_px":13,"code_size_px":14,"heading_size_px":26,"label_weight":700"#)
        for fixed in [look.keepingTextSizes, look.onPanel] {
            XCTAssertEqual([fixed.textSize(12), fixed.textSize(11), fixed.codeSize(11), fixed.headingSize(14)], [12, 11, 11, 14])
            XCTAssertEqual(fixed.labelFont(12, weight: .medium), UiThemeStyle(from: try resolve(nil)).sansFont(12, weight: .medium))
        }
    }

    func testIconsAndStatesComeFromTheStyle() throws {
        let look = try look(#""icon_stroke_percent":200,"disabled_opacity_percent":70,"press_scale_percent":96"#)
        XCTAssertEqual(look.iconFont(13), .system(size: 13, weight: .bold))
        XCTAssertEqual(look.disabledOpacity(0.5), 0.7)
        XCTAssertEqual(look.pressScale, 0.96)
        XCTAssertTrue(look.restylesButtons)
    }

    func testMotionFollowsTheCurveAndReducedMotionWins() throws {
        let tokens = #""motion_easing":"cubic-bezier(0.34, 1.45, 0.64, 1)","press_scale_percent":95"#
        let moving = try look(tokens)
        XCTAssertEqual(moving.choices.curve, MotionCurve(x1: 0.34, y1: 1.45, x2: 0.64, y2: 1))
        XCTAssertNotNil(moving.fastAnimation)
        XCTAssertNotEqual(moving.fastAnimation, .easeOut(duration: 0.12))
        XCTAssertNotNil(moving.choices.curve?.timingFunction)
        let still = try look(tokens, motion: .reduced)
        XCTAssertNil(still.fastAnimation)
        XCTAssertNil(still.mediumAnimation)
        XCTAssertNil(still.slowAnimation)
        XCTAssertEqual(still.pressScale, 1)
        XCTAssertNil(MotionCurve(css: "steps(4)"))
        XCTAssertNil(MotionCurve(css: "cubic-bezier(0.1, nan, 0.2, 1)"))
        XCTAssertNil(MotionCurve(css: "cubic-bezier(1.1, 0, 0.2, 1)"))
    }

    /// The engine accepts larger values than the smallest window can hold.
    func testLargeValuesStopBeforeTheyClip() throws {
        let look = try look("""
        "body_size_px":18,"caption_size_px":15,"code_size_px":18,"heading_size_px":32,"radius_md":48,"radius_lg":48,"border_width_px":4,
        "body_line_height_percent":180
        """)
        XCTAssertEqual([look.textSize(12), look.textSize(13), look.textSize(11), look.codeSize(11)], [14, 15, 13, 13])
        XCTAssertEqual(look.headingSize(18), 18 * 1.35, accuracy: 0.001)
        XCTAssertEqual([look.radiusMd, look.radiusLg], [24, 36])
        XCTAssertEqual(look.borderWidth, 3)
        XCTAssertEqual(try XCTUnwrap(look.bodyLineSpacing), 15 * 0.3, accuracy: 0.001)
        // Small text stays smaller than body text when a style makes only the captions larger.
        let captions = try self.look(#""caption_size_px":15"#)
        XCTAssertEqual(captions.textSize(11.5), 12)
        XCTAssertEqual(captions.textSize(12), 12)
    }

    // MARK: Prompt and search boxes

    func testPromptAndSearchBoxesKeepAGrayOutline() throws {
        let styled = try look(#""border_width_px":3,"focus_ring_width_px":4"#)
        for look in CaptureAppearance.presets + [styled] {
            XCTAssertEqual(FieldOutline(kind: .prompt, isFocused: true, theme: look), .init(color: look.textMuted, width: 1))
            XCTAssertEqual(FieldOutline(kind: .prompt, isFocused: false, theme: look).width, 1)
            XCTAssertEqual(FieldOutline(kind: .form, isFocused: true, theme: look), .init(color: look.focusRing, width: look.focusWidth))
        }
    }

    // MARK: Bad files

    func testABadStyleKeepsTheThemeAndSaysWhy() throws {
        let plain = UiThemeStyle(from: try resolve(nil))
        XCTAssertNil(CaptureAppearance.styleNotice(try resolve(nil).style))
        XCTAssertNil(CaptureAppearance.styleNotice(nil))
        XCTAssertNil(CaptureAppearance.styleNotice(try resolve(styleFile(#""border_width_px":2"#)).style))
        let bad: [(Data, String)] = [
            (styleFile(#""border_width_px":2"#, id: "other"), "belongs to another theme"),
            (Data("{".utf8), "has a mistake"),
            (styleFile(#""border_width_px":"wide""#), "has a mistake"),
            (styleFile(##""overlay_bg":"#f8f8f8""##), "cannot be read"),
        ]
        for (file, words) in bad {
            let snapshot = try resolve(file)
            XCTAssertEqual(UiThemeStyle(from: snapshot), plain)
            let notice = try XCTUnwrap(CaptureAppearance.styleNotice(snapshot.style))
            XCTAssertTrue(notice.contains(words), notice)
        }
    }

    func testTheAppFollowsTheStyleFileWhileItRuns() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let themes = home.appending(path: "themes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try theme().write(to: themes.appending(path: "ada.sample.ferro-theme.json"))
        try JSONEncoder().encode(FerroThemePreferences(theme: "ada.sample", mode: .dark))
            .write(to: home.appending(path: "appearance.json"))
        let file = themes.appending(path: "ada.sample.ferro-style.json")
        let appearance = CaptureAppearance(settings: .default, home: home)
        let plain = appearance.style
        XCTAssertEqual(plain.id, "ada.sample")

        func expect(_ what: String, _ done: () -> Bool) async throws {
            for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(done(), what)
        }
        try styleFile(#""border_width_px":2"#).write(to: file, options: .atomic)
        try await expect("added") { appearance.style.borderWidth == 2 }
        XCTAssertNil(appearance.notice)
        try styleFile(#""border_width_px":3"#).write(to: file, options: .atomic)
        try await expect("changed") { appearance.style.borderWidth == 3 }
        try Data("{".utf8).write(to: file, options: .atomic)
        try await expect("broken") { appearance.style == plain && appearance.notice != nil }
        XCTAssertNil(appearance.lastError)
        try FileManager.default.removeItem(at: file)
        try await expect("deleted") { appearance.style == plain && appearance.notice == nil }
    }

    // MARK: Views

    /// Reads the app's source, so a new view that ignores the style fails here.
    func testViewsTakeTheirLookFromTheTheme() throws {
        let rules: [(pattern: String, instead: String)] = [
            (#"\.buttonStyle\(\.plain\)"#, "ferroButton()"),
            (#"strokeBorder\([^\n]*theme\.[^\n]*lineWidth: 1\)"#, "theme.borderWidth"),
            (#"\.font\(\.system\(size:[^\n]*\)\)[^\n]*"#, "theme.iconFont"),
            (#"\.shadow\(color: \.black"#, "ferroShadow"),
            (#"\.font\(theme\.displayFont\("#, "ferroHeading"),
        ]
        let host = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let sources = host.appending(path: "Sources/FerroCapture")
        // DesignSystem.swift defines these. Annotations and captured media keep their own look.
        let allowed = [
            "strokeBorder(Color", ".font(.system(size: 11, weight: .semibold))\n                            .foregroundStyle(.white)",
            "Text(\"FERRO\")", "Text(\"CAPTURE\")", "Text(\"AI\")", "CGFloat(model.studioDropShadow)",
        ]
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" && file.lastPathComponent != "DesignSystem.swift" && file.lastPathComponent != "ThemeStyle.swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for index in lines.indices {
                let around = lines[max(0, index - 1)...min(lines.count - 1, index + 1)].joined(separator: "\n")
                for rule in rules where lines[index].range(of: rule.pattern, options: .regularExpression) != nil
                    && !allowed.contains(where: around.contains) {
                    XCTFail("\(file.lastPathComponent):\(index + 1) has a fixed look. Use \(rule.instead).")
                }
            }
        }
    }
}
