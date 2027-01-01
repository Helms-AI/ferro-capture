import FerroCaptureKit
import SwiftUI
import XCTest
@testable import FerroCapture

final class CaptureAppearanceTests: XCTestCase {
    func testSnapshotUsesResolvedMetricsEvenForUnrecognizedIDs() throws {
        let fixture = #"""
        {
          "id":"ada.midnight","name":"Midnight","is_dark":true,
          "bg_canvas":"#010203","bg_surface":"#101112","bg_elevated":"#202122",
          "border_subtle":"#313233","border_strong":"#414243",
          "text_primary":"#f1f2f3","text_secondary":"#d1d2d3","text_muted":"#a1a2a3",
          "accent":"#1d4ed8","accent_fg":"#ffffff",
          "success":"#71ce80","danger":"#ee5555","warning":"#e5a652",
          "radius_sm":6,"font_display":"Georgia","font_mono":"Menlo","dur_fast_ms":0
        }
        """#
        let snapshot = try JSONDecoder().decode(FerroThemeTokensDTO.self, from: Data(fixture.utf8))
        let style = UiThemeStyle(from: snapshot)
        XCTAssertEqual(style.id, "ada.midnight")
        XCTAssertEqual(style.name, "Midnight")
        XCTAssertTrue(style.isDark)
        XCTAssertEqual(style.canvas, Color(ferroHex: "#010203"))
        XCTAssertEqual(style.accent, Color(ferroHex: "#1d4ed8"))
        XCTAssertEqual(style.radiusSm, 6)
        XCTAssertNil(style.fastAnimation)
        XCTAssertEqual(style.displayFont(16), .custom("Georgia", size: 16))
        XCTAssertEqual(style.monoFont(13), .custom("Menlo", size: 13))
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

    func testIncompleteSnapshotCannotPaintPartialPalette() {
        let data = Data(##"{"id":"ada.midnight","accent":"#1d4ed8"}"##.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(FerroThemeTokensDTO.self, from: data))
    }
}
