import AppKit
import SwiftUI
import XCTest
import FerroCaptureKit
@testable import FerroCapture

/// Draws the main screens and the floating panels in every theme, without showing a window or
/// recording the screen. Compare two folders to see what a change does to each theme.
///
/// - `FERRO_THEME_RENDER_DIR`: where the pictures go. Without it, the test is skipped.
/// - `FERRO_THEME_RENDER_HOME`: a folder with `themes/`. Its themes are drawn in dark and light.
///   Without it, the built-in themes are drawn.
@MainActor
final class ThemeRenderTests: XCTestCase {
    private struct FixedMacState: MacStateReading {
        let opensAtLogin = false
        let hidesDesktopIcons = false
    }

    private struct Look {
        let name: String
        let select: @MainActor (FerroCaptureAppModel) throws -> Void
    }

    private static let sizes = [CGSize(width: 1080, height: 680), CGSize(width: 1440, height: 900)]
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUp() async throws {
        setenv("FERRO_THEME_HOME", scratch.appendingPathComponent("theme").path, 1)
    }

    override func tearDown() async throws {
        unsetenv("FERRO_THEME_HOME")
        try? FileManager.default.removeItem(at: scratch)
    }

    func testEveryThemeOnTheMainScreens() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["FERRO_THEME_RENDER_DIR"] else {
            throw XCTSkip("Set FERRO_THEME_RENDER_DIR to draw every theme on a Mac with a display.")
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        ThemeFonts.registerBundledFonts()
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        let model = try makeModel()
        let store = try XCTUnwrap(model.vault)
        for look in try looks(home: environment["FERRO_THEME_RENDER_HOME"]) {
            try look.select(model)
            let folder = out.appendingPathComponent(look.name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await drawScreens(model, in: folder)
            try await drawPanels(model, entries: store.allEntries(), in: folder)
        }
    }

    // MARK: Themes

    private func looks(home: String?) throws -> [Look] {
        guard let home else {
            return CaptureAppearance.presets.map { preset in Look(name: preset.id) { $0.setTheme(preset.id) } }
        }
        let themes = scratch.appendingPathComponent("theme/themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themes.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: home).appendingPathComponent("themes"), to: themes)
        let suffix = ".ferro-theme.json"
        let ids = try FileManager.default.contentsOfDirectory(atPath: themes.path)
            .filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }.sorted()
        XCTAssertFalse(ids.isEmpty)
        let preferences = themes.deletingLastPathComponent().appendingPathComponent("appearance.json")
        return ids.flatMap { id in
            ["dark", "light"].map { mode in
                Look(name: "\(id)-\(mode)") { model in
                    let json = #"{"schema_version":1,"revision":1,"theme":"\#(id)","mode":"\#(mode)","density":"comfortable","motion":"full"}"#
                    try Data(json.utf8).write(to: preferences, options: .atomic)
                    model.setTheme(nil)
                    model.appearance.refresh()
                    XCTAssertEqual(model.theme.id, id)
                    XCTAssertEqual(model.theme.isDark, mode == "dark")
                }
            }
        }
    }

    // MARK: Example captures

    private var pictures: URL {
        (0..<5).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
            .appendingPathComponent("mockups/screenshots")
    }

    private func makeModel() throws -> FerroCaptureAppModel {
        let root = scratch.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = FerroCaptureAppModel(isolatedVault: try LocalVaultStore(rootDirectory: root), macState: FixedMacState())
        model.pipelines = PipelineStore.load(from: root)
        let store = try XCTUnwrap(model.vault)
        let examples: [(file: String, source: String, kind: MediaType, text: String)] = [
            ("capture-1.png", "03-capture-hub", .image, "Capture Modes\nPictures\nVideo"),
            ("capture-2.png", "04-image-studio", .image, "Capture Modes\nImage studio\nExport"),
            ("capture-3.png", "08-hotkeys-settings", .image, "Hotkey conflict"),
            ("capture-4.png", "09-ai-studio", .ocr, "AI provider unavailable"),
        ]
        for example in examples {
            let url = root.appendingPathComponent(example.file)
            try FileManager.default.copyItem(at: pictures.appendingPathComponent(example.source + ".png"), to: url)
            try store.recordEntry(fileName: example.file, filePath: url.path, mediaType: example.kind, width: 1440, height: 900,
                                  byteCount: 1024, appName: "FerroCapture", ocrText: example.text)
        }
        model.addAutoPipelineRule(appNameContains: "Safari", windowTitleContains: "Invoice", pipelineId: "share-safe-capture")
        model.refreshLibrary()
        return model
    }

    // MARK: Drawing

    private func drawScreens(_ model: FerroCaptureAppModel, in folder: URL) async throws {
        await model.refreshVaultResults()
        let entries = try XCTUnwrap(model.vault).allEntries().sorted { $0.fileName < $1.fileName }
        for size in Self.sizes {
            func screen(_ name: String, _ route: String) async throws {
                model.activeScreen = route
                try await draw(FerroCaptureRootShell(model: model).captureTheme(model.theme), size: size, theme: model.theme,
                               to: folder.appendingPathComponent("\(name)-\(Int(size.width)).png"))
            }
            model.workspace.selected = []
            try await screen("capture", "capture_hub")
            try await screen("studio-empty", "studio_image")
            model.activeStudioImagePath = entries[0].filePath
            model.activeStudioTool = .rect
            try await screen("studio", "studio_image")
            model.activeStudioImagePath = nil
            try await screen("video", "studio_video")
            try await screen("vault", "vault")
            model.workspace.select(entries[0].id)
            model.workspace.panel = .inspect
            try await screen("vault-one", "vault")
            model.workspace.panel = .brief
            try await screen("vault-brief", "vault")
            model.workspace.panel = .inspect
            model.workspace.grid = true
            model.workspace.toggle(entries[1].id)
            try await screen("vault-two", "vault")
            model.workspace.grid = false
            model.workspace.selected = []
            try await screen("pipelines", "pipelines")
            try await screen("ai", "ai_studio")
            for tab in ["hotkeys", "security", "capture", "storage", "appearance", "mcp"] {
                try await screen("settings-\(tab)", "settings_\(tab)")
            }
        }
    }

    private func drawPanels(_ model: FerroCaptureAppModel, entries: [VaultEntry], in folder: URL) async throws {
        let theme = model.theme
        let picture = entries.first?.filePath.flatMap(NSImage.init(contentsOfFile:))
        let region = RegionOverlayState(
            screenSize: CGSize(width: 1000, height: 620), quartzOrigin: .zero, windows: [],
            initialCursor: CGPoint(x: 760, y: 400), initialRect: CGRect(x: 160, y: 120, width: 420, height: 260), initialSnapshot: nil
        )
        try await draw(RegionCaptureOverlayView(state: region) { _ in }.captureTheme(theme.onPanel).background(Color.gray),
                       size: CGSize(width: 1000, height: 620), theme: theme, to: folder.appendingPathComponent("panel-region.png"))
        let gallery = VStack(spacing: 24) {
            HStack(alignment: .top, spacing: 24) {
                QuickShelfView(
                    fileURL: nil, thumbnail: picture, fileName: "2026-12-31_10-20-05_capture.png", mediaTag: "PNG", subtitle: "1440 × 900",
                    providers: [], onCopy: {}, onPin: {}, onAnnotate: {}, onOpenVault: {}, onAsk: {}, onOrganize: {}, onUpload: nil,
                    onHoverChanged: { _ in }, onPopoverChanged: { _ in }, onDismiss: {}
                )
                PinOverlayContentView(title: "Pin", ocrText: "Recognized text", pinnedImage: picture, onClose: {}, onOpacity: { _ in }, onGhost: { _ in })
                    .frame(width: 320, height: 320)
                CountdownOverlayView(state: CountdownOverlayState(initial: CountdownState(seconds: 3))) {}
            }
            ScrollingCaptureHudView(state: ScrollingHudState(
                regionLabel: "Area", frameCount: 4, statusText: "Scroll to add the next part", isAutoScrolling: true, isBusy: false
            )) { _ in }.frame(width: 620)
            RecordingControlBarView(state: RecordingHudState(dimensionLabel: "1920 × 1080"), onTogglePause: {}, onStop: {})
            KeystrokeHudView(keys: "⌘ ⇧ 4")
            PresenterOverlayView(state: PresenterOverlayState()) {}.frame(height: 80)
            PixelRulerOverlayView(state: PixelRulerState(screenSize: CGSize(width: 900, height: 80)), onCopyColor: { _ in }, onDismiss: {})
                .frame(height: 80)
        }
        .padding(24)
        try await draw(gallery.captureTheme(theme.onPanel).background(Color.gray), size: CGSize(width: 1000, height: 860), theme: theme,
                       to: folder.appendingPathComponent("panels.png"))
        try await draw(MacPermissionsSheetView(model: model).captureTheme(theme), size: CGSize(width: 680, height: 620), theme: theme,
                       to: folder.appendingPathComponent("sheet-permissions.png"))
        try await draw(VaultMetadataSheet(model: model, entries: Array(entries.prefix(1))).captureTheme(theme),
                       size: CGSize(width: 440, height: 420), theme: theme, to: folder.appendingPathComponent("sheet-organize.png"))
    }

    private func draw(_ view: some View, size: CGSize, theme: UiThemeStyle, to file: URL) async throws {
        let bounds = NSRect(origin: .zero, size: size)
        let host = NSHostingView(rootView: view.preferredColorScheme(theme.isDark ? .dark : .light).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = bounds
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
        host.cacheDisplay(in: bounds, to: picture)
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: file)
        window.close()
    }
}
