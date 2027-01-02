import AppKit
import SwiftUI
import XCTest
import FerroCaptureKit
@testable import FerroCapture

@MainActor
final class VaultRenderTests: XCTestCase {
    func testNativeVaultLayouts() async throws {
        guard let directory = ProcessInfo.processInfo.environment["FERRO_VAULT_RENDER_DIR"] else {
            throw XCTSkip("Set FERRO_VAULT_RENDER_DIR to inspect native layouts on a Mac with a display.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let testFile = URL(fileURLWithPath: #filePath)
        let repo = (0..<5).reduce(testFile) { path, _ in path.deletingLastPathComponent() }
        let assets = repo.appendingPathComponent("mockups/screenshots")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        ThemeFonts.registerBundledFonts()
        let model = FerroCaptureAppModel(isolatedVault: try LocalVaultStore(rootDirectory: root))
        model.activeScreen = "vault"
        guard let store = model.vault else { throw CocoaError(.fileNoSuchFile) }
        model.pipelines = PipelineStore.load(from: root)

        func snapshot(_ name: String, width: CGFloat = 1440, height: CGFloat = 900) async throws {
            let bounds = NSRect(x: 0, y: 0, width: width, height: height)
            let view = FerroCaptureRootShell(model: model)
                .environment(\.uiTheme, model.theme)
                .preferredColorScheme(model.theme.isDark ? .dark : .light)
                .frame(width: width, height: height)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(380))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else { throw CocoaError(.fileWriteUnknown) }
            host.cacheDisplay(in: bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: out.appendingPathComponent(name + ".png"))
            window.close()
        }

        try await snapshot("empty")
        struct Item {
            let name: String
            let kind: MediaType
            let source: String?
            let text: String
        }
        let examples: [Item] = [
            Item(name: "2026-12-31_10-20-05_capture.png", kind: .image, source: "03-capture-hub", text: "Capture Modes"),
            Item(name: "2026-12-31_10-21-02_capture.png", kind: .image, source: "04-image-studio", text: "Image studio"),
            Item(name: "2026-12-31_10-22-18_capture.png", kind: .image, source: "04-image-studio", text: "Image studio"),
            Item(name: "2026-12-31_10-24-02_capture.png", kind: .image, source: "08-hotkeys-settings", text: "Hotkey conflict"),
            Item(name: "2026-12-31_10-26-13_capture.png", kind: .image, source: "09-ai-studio", text: "AI provider unavailable"),
            Item(name: "2026-12-31_10-27-33_capture.png", kind: .ocr, source: "05-video-studio", text: "Video Studio timeline"),
            Item(name: "2026-12-31_10-28-07_recording.mp4", kind: .video, source: nil, text: "Video duration 22s"),
            Item(name: "2026-12-31_10-30-01_capture.png", kind: .image, source: "11-mcp-cli-settings", text: "MCP connection refused"),
            Item(name: "2026-12-31_10-30-13_capture.png", kind: .image, source: "07-storage-settings", text: "Drive upload timed out")
        ]
        for entry in examples {
            let url = root.appendingPathComponent(entry.name)
            if let file = entry.source {
                let original = assets.appendingPathComponent(file + ".png")
                try FileManager.default.copyItem(at: original, to: url)
            }
            let dims = CaptureEngine.imageDimensions(at: url)
            try store.recordEntry(fileName: entry.name, filePath: url.path, mediaType: entry.kind,
                                  width: dims?.width ?? 0, height: dims?.height ?? 0,
                                  byteCount: (try? Data(contentsOf: url).count) ?? 0, appName: "FerroCapture", ocrText: entry.text)
        }

        let issue = try XCTUnwrap(store.allEntries().first { $0.ocrText == "Hotkey conflict" })
        let source = try store.updateDetails(id: issue.id, displayTitle: "Shortcut conflict in Settings",
            notes: "Conflict appears after assigning the same shortcut to two actions.", tags: ["shortcuts"], isKept: true,
            sessionName: "Shortcut review")
        model.refreshLibrary()
        await model.refreshVaultResults()
        XCTAssertEqual(model.workspace.results.count, examples.count)
        model.activeScreen = "capture_hub"
        try await snapshot("capture", width: 1080, height: 680)
        model.activeScreen = "pipelines"
        try await snapshot("pipelines", width: 1080, height: 680)
        model.addAutoPipelineRule(appNameContains: "Safari", windowTitleContains: "Invoice", pipelineId: "share-safe-capture")
        model.togglePipelineEnabled("quick-ocr-clipboard")
        model.addAutoPipelineRule(appNameContains: "Xcode", windowTitleContains: "", pipelineId: "quick-ocr-clipboard")
        model.setWatchFolder(path: root.appendingPathComponent("none").path, on: true)
        model.activeScreen = "vault"
        model.workspace.select(source.id)
        try await snapshot("library")
        try await snapshot("compact", width: 1080, height: 680)
        model.workspace.filter.query = "conflict"
        model.setTheme("ferro-light")
        await model.refreshVaultResults()
        XCTAssertEqual(model.workspace.results.map(\.id), [source.id])
        try await snapshot("search", width: 1080, height: 680)
        model.activeScreen = "capture_hub"
        try await snapshot("capture-light", width: 1080, height: 680)
        for tab in ["hotkeys", "security", "capture", "storage", "appearance", "mcp"] {
            model.activeScreen = "settings_\(tab)"
            try await snapshot("settings-\(tab)", width: 1080, height: 680)
        }
        model.activeScreen = "pipelines"
        try await snapshot("pipelines-light", width: 1440, height: 900)
        model.activeScreen = "vault"
        model.workspace.filter.query = ""
        model.setTheme("ferro")
        await model.refreshVaultResults()
        model.workspace.grid = true
        model.workspace.toggle(try XCTUnwrap(store.allEntries().first { $0.ocrText == "Capture Modes" }).id)
        model.workspace.panel = .brief
        try await snapshot("brief")
        model.workspace.select(source.id)
        model.askVault([source])
        model.runOfflineAiHelper(mode: "bug")
        try await snapshot("ask", width: 1220, height: 780)
        XCTAssertTrue(model.aiDraft.visibleText.contains(source.ocrText))
    }
}
