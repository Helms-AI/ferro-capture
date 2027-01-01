import AppKit
import FerroCaptureKit
import SwiftUI

@MainActor
final class FerroCaptureAppDelegate: NSObject, NSApplicationDelegate {
    private var pendingURLs: [URL] = []
    private var openHandler: ((URL) -> Void)?

    func attachOpenHandler(_ handler: @escaping (URL) -> Void) {
        openHandler = handler
        let queued = pendingURLs
        pendingURLs.removeAll()
        for url in queued {
            handler(url)
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        for url in urls {
            if let openHandler {
                openHandler(url)
            } else {
                pendingURLs.append(url)
            }
        }
    }
}

@main
struct FerroCaptureApp: App {
    @NSApplicationDelegateAdaptor(FerroCaptureAppDelegate.self) private var appDelegate
    @State private var model = FerroCaptureAppModel()
    @State private var trayController: TrayMenuController?

    init() {
        ThemeFonts.registerBundledFonts()
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("FerroCapture") {
            FerroCaptureRootShell(model: model)
                .environment(\.uiTheme, model.theme)
                .preferredColorScheme(model.theme.isDark ? .dark : .light)
                .frame(minWidth: 1080, minHeight: 680)
                .onOpenURL { url in
                    model.handleOpenedFileURL(url)
                }
                .onAppear {
                    appDelegate.attachOpenHandler { [model] url in
                        model.handleOpenedFileURL(url)
                    }
                    if trayController == nil {
                        let tray = TrayMenuController(model: model) { [model] in
                            model.bringMainWindowForward()
                        }
                        trayController = tray
                        model.onTrayStateChanged = { [weak tray] in
                            tray?.rebuildMenu()
                        }
                        model.onRecordingTick = { [weak tray] in
                            tray?.updateStatusButtonForRecordingTick()
                        }
                        model.onPrepareRelaunch = { [weak tray] in
                            tray?.prepareForTermination()
                        }
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    if !model.keepInTray {
                        model.shutdown()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1260, height: 780)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    model.navigate("settings_hotkeys")
                    model.bringMainWindowForward()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Region Capture") {
                    model.triggerCapture(mode: "region")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Annotation") {
                    model.undoAnnotation()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo || model.activeScreen != "studio_image")

                Button("Redo Annotation") {
                    model.redoAnnotation()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!model.canRedo || model.activeScreen != "studio_image")
            }
            CommandGroup(after: .saveItem) {
                Button("Export Active Studio") {
                    if model.activeScreen == "studio_image" {
                        model.exportImageStudio()
                    } else if model.activeScreen == "studio_video" {
                        model.exportVideoStudio()
                    }
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(
                    (model.activeScreen == "studio_image" && model.activeStudioImagePath == nil) ||
                    (model.activeScreen == "studio_video" && model.activeVideoURL == nil) ||
                    (model.activeScreen != "studio_image" && model.activeScreen != "studio_video")
                )
            }
            CommandMenu("Navigate") {
                Button("Capture") {
                    model.navigate("capture_hub")
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Studio") {
                    model.navigate("studio_image")
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Vault") {
                    model.navigate("vault")
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("Pipelines") {
                    model.navigate("pipelines")
                }
                .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button("AI Studio") {
                    model.navigate("ai_studio")
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Privacy & Security") {
                    model.navigate("settings_security")
                }
                .keyboardShortcut(",", modifiers: [.command, .option])
            }
        }
    }
}

struct TitlebarChromeConfigurator: NSViewRepresentable {
    let barHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(barHeight: barHeight)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(to: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.barHeight = barHeight
        DispatchQueue.main.async {
            if let window = nsView.window {
                context.coordinator.attach(to: window)
            }
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detachObservers()
    }

    @MainActor
    final class Coordinator: NSObject {
        var barHeight: CGFloat
        private weak var window: NSWindow?
        private weak var observedTitlebarContainer: NSView?
        private var observers: [NSObjectProtocol] = []
        private var isUpdating = false

        init(barHeight: CGFloat) {
            self.barHeight = barHeight
            super.init()
        }

        func attach(to window: NSWindow) {
            if self.window !== window {
                detachObservers()
                self.window = window
                window.styleMask.insert(.fullSizeContentView)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = false

                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    NSWindow.didResizeNotification,
                    NSWindow.didEndLiveResizeNotification,
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.didResignKeyNotification,
                    NSWindow.didExitFullScreenNotification,
                ]
                for name in names {
                    let obs = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        Task { @MainActor in
                            self?.applyLayout()
                        }
                    }
                    observers.append(obs)
                }
            }

            if let closeButton = window.standardWindowButton(.closeButton),
               let titlebarContainer = closeButton.superview?.superview,
               observedTitlebarContainer !== titlebarContainer {
                observedTitlebarContainer = titlebarContainer
                titlebarContainer.postsFrameChangedNotifications = true
                let obs = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: titlebarContainer,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.applyLayout()
                    }
                }
                observers.append(obs)
            }

            applyLayout()
        }

        func detachObservers() {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
            observedTitlebarContainer = nil
        }

        private func applyLayout() {
            guard !isUpdating, let window else { return }
            guard let closeBtn = window.standardWindowButton(.closeButton),
                  let minBtn = window.standardWindowButton(.miniaturizeButton),
                  let zoomBtn = window.standardWindowButton(.zoomButton),
                  let titlebarView = closeBtn.superview,
                  let titlebarContainer = titlebarView.superview,
                  let parent = titlebarContainer.superview else {
                return
            }

            isUpdating = true
            defer { isUpdating = false }

            let targetY = parent.isFlipped ? 0 : (parent.bounds.height - barHeight)
            let desiredContainerFrame = NSRect(
                x: 0,
                y: targetY,
                width: parent.bounds.width,
                height: barHeight
            )
            if abs(titlebarContainer.frame.origin.y - desiredContainerFrame.origin.y) > 0.5 ||
                abs(titlebarContainer.frame.size.height - desiredContainerFrame.size.height) > 0.5 ||
                abs(titlebarContainer.frame.size.width - desiredContainerFrame.size.width) > 0.5 {
                titlebarContainer.frame = desiredContainerFrame
            }

            let desiredTitlebarBounds = titlebarContainer.bounds
            if abs(titlebarView.frame.size.width - desiredTitlebarBounds.width) > 0.5 ||
                abs(titlebarView.frame.size.height - desiredTitlebarBounds.height) > 0.5 ||
                abs(titlebarView.frame.origin.x) > 0.5 ||
                abs(titlebarView.frame.origin.y) > 0.5 {
                titlebarView.frame = desiredTitlebarBounds
            }

            let buttonPositions: [(NSButton, CGFloat)] = [
                (closeBtn, 14),
                (minBtn, 34),
                (zoomBtn, 54),
            ]
            for (btn, x) in buttonPositions {
                let y = round((titlebarView.bounds.height - btn.frame.height) / 2.0)
                if abs(btn.frame.origin.x - x) > 0.5 || abs(btn.frame.origin.y - y) > 0.5 {
                    btn.setFrameOrigin(NSPoint(x: x, y: y))
                }
            }
        }
    }
}

struct FerroCaptureRootShell: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroCaptureAppModel

    var body: some View {
        let hasPagePrimaryCta =
            model.activeScreen == "studio_image" ||
            model.activeScreen == "studio_video" ||
            model.activeScreen == "ai_studio" ||
            model.activeScreen == "settings_hotkeys" ||
            model.activeScreen == "settings_security" ||
            model.activeScreen == "settings_storage" ||
            model.activeScreen == "settings_mcp"

        VStack(spacing: 0) {
            // Unified Frameless Top Bar (50pt, independently centered pillars, zero shift across tabs)
            ZStack {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        if let img = ferroCaptureIconImage() {
                            Image(nsImage: img)
                                .resizable()
                                .frame(width: 22, height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        (
                            Text("FERRO")
                                .font(theme.displayFont(13.5))
                                .foregroundStyle(theme.textPrimary)
                            + Text("CAPTURE")
                                .font(theme.displayFont(13.5))
                                .foregroundStyle(theme.accent)
                        )
                        .tracking(1.1)
                    }
                    .padding(.leading, 80)

                    Spacer(minLength: 12)

                    // Trailing Utility Cluster: Vault status / Stop Recording + ◆ AI + New Capture (always mounted) + Settings
                    HStack(spacing: 8) {
                        if model.isRecording {
                            Button { model.toggleRecordingState() } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(model.isRecordingPaused ? theme.warning : theme.accent)
                                        .frame(width: 7, height: 7)
                                    Text("Stop · \(RecordingFrameGeometry.formatElapsed(model.recordingElapsedSec))")
                                        .font(theme.monoFont(11.5))
                                        .fontWeight(.semibold)
                                        .foregroundStyle(theme.textPrimary)
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill((model.isRecordingPaused ? theme.warning : theme.accent).opacity(0.16)))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(model.isRecordingPaused ? theme.warning : theme.accent, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .accessibilityLabel("Stop Recording")
                            .accessibilityIdentifier("topbar.stop_recording")
                        } else if model.activeScreen != "vault" {
                            FerroStatusLabel(
                                text: "Local · \(model.vaultEntries.count) items",
                                color: theme.success
                            )
                            .fixedSize()
                        }

                        Button { model.navigate("ai_studio") } label: {
                            HStack(spacing: 5) {
                                Text("◆")
                                    .font(.system(size: 10))
                                    .foregroundStyle(model.activePillar == "ai" ? theme.accentFg : theme.accent)
                                Text("AI")
                                    .font(theme.displayFont(11.5))
                                    .foregroundStyle(model.activePillar == "ai" ? theme.accentFg : theme.textPrimary)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(model.activePillar == "ai" ? theme.accent : theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(model.activePillar == "ai" ? theme.accent : theme.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("AI Studio")
                        .accessibilityIdentifier("topbar.ai")

                        Button { model.triggerCapture(mode: "region") } label: {
                            Text("New Capture")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(hasPagePrimaryCta ? theme.textPrimary : theme.accentFg)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: theme.radiusSm)
                                        .fill(hasPagePrimaryCta ? theme.elevated : theme.accent)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: theme.radiusSm)
                                        .strokeBorder(hasPagePrimaryCta ? theme.borderStrong : theme.accent, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New Capture")
                        .accessibilityIdentifier("topbar.new_capture")

                        Button { model.navigate("settings_hotkeys") } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 13))
                                .foregroundStyle(model.activePillar == "settings" ? theme.textPrimary : theme.textSecondary)
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(model.activePillar == "settings" ? theme.elevated : theme.surface))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(model.activePillar == "settings" ? theme.borderStrong : theme.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("topbar.settings")
                    }
                    .padding(.trailing, 14)
                }

                // 4 Centered Workspace Pillars (Independent of Leading/Trailing Cluster Widths)
                HStack(spacing: 2) {
                    pillarButton("Capture", id: "capture", target: "capture_hub")
                    pillarButton("Studio", id: "studio", target: "studio_image")
                    pillarButton("Vault", id: "vault", target: "vault")
                    pillarButton("Pipelines", id: "pipelines", target: "pipelines")
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
            .frame(height: 50)
            .background(theme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }

            // Active Surface Body
            Group {
                switch model.activeScreen {
                case "capture_hub":
                    CaptureHubScreen(model: model)
                case "studio_image":
                    ImageStudioScreen(model: model)
                case "studio_video":
                    VideoStudioScreen(model: model)
                case "vault":
                    VaultScreen(model: model)
                case "pipelines":
                    PipelinesScreen(model: model)
                case "ai_studio":
                    AiStudioScreen(model: model)
                default:
                    SettingsShellScreen(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.canvas)
        }
        .background(TitlebarChromeConfigurator(barHeight: 50))
        .background(HotkeyCaptureOverlayBridge(isActive: model.isCapturingHotkey).frame(width: 0, height: 0))
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $model.isPermissionsSheetPresented) {
            MacPermissionsSheetView(model: model)
                .environment(\.uiTheme, model.theme)
                .preferredColorScheme(model.theme.isDark ? .dark : .light)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshMacPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if model.recordingHotkeyAction != nil || model.recordingPipelineHotkeyId != nil {
                model.cancelHotkeyCapture()
            }
        }
    }

    private func pillarButton(_ label: String, id: String, target: String) -> some View {
        let active = model.activePillar == id
        let corner = max(2, theme.radiusSm - 1)
        return Button { model.navigate(target) } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                .padding(.horizontal, 14)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: corner).fill(active ? theme.elevated : .clear))
                .overlay(alignment: .bottom) {
                    if active {
                        Rectangle()
                            .fill(theme.accent)
                            .frame(height: 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: corner))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("pillar.\(id)")
    }
}
