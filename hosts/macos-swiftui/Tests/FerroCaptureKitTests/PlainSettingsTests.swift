import AppKit
import XCTest
@testable import FerroCaptureKit

final class PlainSettingsTests: XCTestCase {
    private let blocks = [
        OcrTextBlock(text: "Name", x: 0.1, y: 0.1, width: 0.2, height: 0.05),
        OcrTextBlock(text: "Price", x: 0.6, y: 0.1, width: 0.2, height: 0.05),
        OcrTextBlock(text: "Steel", x: 0.1, y: 0.3, width: 0.2, height: 0.05),
        OcrTextBlock(text: "12", x: 0.6, y: 0.3, width: 0.1, height: 0.05),
    ]

    func testShortcutsUseTheNamesOfTheCaptureScreen() {
        for mode in CaptureMode.allCases where mode != .replaySave {
            XCTAssertEqual(mode.hotkeyAction.title, mode.title)
        }
        XCTAssertEqual(HotkeyAction.saveReplay.title, "Save replay")
    }

    func testTheMenuBarUsesTheSameNamesAsTheShortcuts() {
        let items = HotkeyRegistry().buildTrayMenu(defaultProviderName: "Local Folder", replaySeconds: 0, isRecording: false, hideDesktopIcons: false, recentCount: 0).flatMap(\.items)
        for action in HotkeyAction.allCases {
            guard action != .openVault, action != .openSettings, let item = items.first(where: { $0.id == action.rawValue }) else { continue }
            XCTAssertEqual(item.title, action.title, action.rawValue)
        }
    }

    func testTheClipboardGetsATableWhenThePictureShowsOne() {
        let url = URL(fileURLWithPath: "/tmp/a.png")
        let table = CaptureClipboard.payload(for: .markdownTable, imageURL: url, blocks: blocks)
        XCTAssertEqual(table?.text?.contains("| Name | Price |"), true)
        let csv = CaptureClipboard.payload(for: .csvTable, imageURL: url, blocks: blocks)
        XCTAssertEqual(csv?.text?.hasPrefix("Name,Price"), true)
    }

    func testAPictureWithoutTextStaysAPicture() {
        let url = URL(fileURLWithPath: "/tmp/a.png")
        for preset in [ClipboardFormatPreset.markdownTable, .csvTable, .plainOcr, .rawImage] {
            XCTAssertNil(CaptureClipboard.payload(for: preset, imageURL: url, blocks: []))
        }
    }

    func testSecretsLeaveTheTextBeforeItReachesTheClipboard() {
        let secret = "ada@example.com"
        let found = [OcrTextBlock(text: "Write to \(secret)", x: 0, y: 0, width: 1, height: 0.1)]
        let payload = CaptureClipboard.payload(for: .plainOcr, imageURL: URL(fileURLWithPath: "/tmp/a.png"), blocks: found)
        XCTAssertEqual(payload?.text?.contains("Write to"), true)
        XCTAssertEqual(payload?.text?.contains(secret), false)
    }

    func testAMarkdownLinkWorksForAFolderWithSpaces() {
        let payload = CaptureClipboard.payload(for: .markdownImage, imageURL: URL(fileURLWithPath: "/tmp/my files/a.png"), blocks: [])
        XCTAssertEqual(payload?.text, "![Capture](</tmp/my files/a.png>)")
    }

    func testStorageDescriptionsAreShortEnoughToReadInFull() {
        for provider in StorageProviderCatalog.defaultProviders() {
            XCTAssertLessThanOrEqual(provider.note.count, 70, provider.displayName)
            XCTAssertFalse(provider.note.localizedCaseInsensitiveContains("scope"), provider.note)
        }
    }

    func testTheInstallCommandsMatchTheDocumentation() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let docs = try String(contentsOf: root.appendingPathComponent("site/content/docs/agents.md"), encoding: .utf8)
        for command in AgentConnection.allCases.compactMap(\.installCommand) {
            XCTAssertTrue(docs.contains(command), command)
        }
    }
}
