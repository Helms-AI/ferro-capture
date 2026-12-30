import AppKit
import Darwin
import FerroCaptureKit
import os
import SwiftUI

private final class NotificationObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: (any NSObjectProtocol)?

    func replace(with newToken: (any NSObjectProtocol)?) {
        lock.lock()
        let old = token
        token = newToken
        lock.unlock()
        if let old {
            NotificationCenter.default.removeObserver(old)
        }
    }

    func remove() {
        replace(with: nil)
    }
}

/// Lightweight `DispatchSourceFileSystemObject` watcher monitoring `<stateDir>/audit.jsonl`
/// for newly appended `"harness":"MCP"` entries without polling or rereading the whole file.
private final class AuditLogFileWatcher: @unchecked Sendable {
    private struct AuditHarnessProbe: Decodable {
        let harness: String
    }

    private struct State {
        var isStopped: Bool = true
        var fileSource: (any DispatchSourceFileSystemObject)?
        var directorySource: (any DispatchSourceFileSystemObject)?
        var lastOffset: UInt64 = 0
        var onMcpActivity: (@Sendable () -> Void)?
    }

    private static let maxTailReadBytes: UInt64 = 256 * 1024

    private let stateDirectory: URL
    private let auditURL: URL
    private let queue = DispatchQueue(label: "ai.ferrocapture.audit-watcher", qos: .utility)
    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())

    init(stateDirectory: URL) {
        self.stateDirectory = stateDirectory
        self.auditURL = stateDirectory.appendingPathComponent("audit.jsonl")
    }

    func setActivityHandler(_ handler: (@Sendable () -> Void)?) {
        stateLock.withLock { state in
            state.onMcpActivity = handler
        }
    }

    func start() {
        let shouldStart = stateLock.withLock { state -> Bool in
            guard state.isStopped else { return false }
            state.isStopped = false
            return true
        }
        guard shouldStart else { return }
        queue.async { [weak self] in
            self?.attachBestSource(startAtEndIfFileExists: true)
        }
    }

    func stop() {
        let (fileSrc, dirSrc) = stateLock.withLock { state -> ((any DispatchSourceFileSystemObject)?, (any DispatchSourceFileSystemObject)?) in
            state.isStopped = true
            state.onMcpActivity = nil
            let fs = state.fileSource
            let ds = state.directorySource
            state.fileSource = nil
            state.directorySource = nil
            return (fs, ds)
        }
        fileSrc?.cancel()
        dirSrc?.cancel()
    }

    private func isStopped() -> Bool {
        stateLock.withLock { $0.isStopped }
    }

    private func attachBestSource(startAtEndIfFileExists: Bool) {
        guard !isStopped() else { return }
        if FileManager.default.fileExists(atPath: auditURL.path) {
            attachFileSource(startAtEnd: startAtEndIfFileExists)
        } else {
            attachDirectorySource()
        }
    }

    private func attachFileSource(startAtEnd: Bool) {
        guard !isStopped() else { return }
        cancelExistingSources()

        let fd = open(auditURL.path, O_EVTONLY)
        guard fd >= 0 else {
            attachDirectorySource()
            return
        }

        let initialOffset: UInt64 = startAtEnd ? (currentFileSize() ?? 0) : 0
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            guard !self.isStopped() else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.attachBestSource(startAtEndIfFileExists: false)
                return
            }
            self.processAppendedEntries()
        }
        source.setCancelHandler {
            close(fd)
        }

        let installed = stateLock.withLock { state -> Bool in
            guard !state.isStopped else { return false }
            state.lastOffset = initialOffset
            state.fileSource = source
            return true
        }
        if installed {
            source.resume()
            if !startAtEnd {
                processAppendedEntries()
            }
        } else {
            source.cancel()
        }
    }

    private func attachDirectorySource() {
        guard !isStopped() else { return }
        cancelExistingSources()

        let fd = open(stateDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self, !self.isStopped() else { return }
            if FileManager.default.fileExists(atPath: self.auditURL.path) {
                self.attachFileSource(startAtEnd: false)
            }
        }
        source.setCancelHandler {
            close(fd)
        }

        let installed = stateLock.withLock { state -> Bool in
            guard !state.isStopped else { return false }
            state.directorySource = source
            return true
        }
        if installed {
            source.resume()
            if FileManager.default.fileExists(atPath: auditURL.path) {
                attachFileSource(startAtEnd: false)
            }
        } else {
            source.cancel()
        }
    }

    private func cancelExistingSources() {
        let (fileSrc, dirSrc) = stateLock.withLock { state -> ((any DispatchSourceFileSystemObject)?, (any DispatchSourceFileSystemObject)?) in
            let fs = state.fileSource
            let ds = state.directorySource
            state.fileSource = nil
            state.directorySource = nil
            return (fs, ds)
        }
        fileSrc?.cancel()
        dirSrc?.cancel()
    }

    private func currentFileSize() -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: auditURL.path),
              let size = attrs[.size] as? NSNumber else {
            return nil
        }
        return size.uint64Value
    }

    private func processAppendedEntries() {
        guard let fileSize = currentFileSize() else { return }

        let previousOffset = stateLock.withLock { state -> UInt64 in
            if fileSize < state.lastOffset {
                state.lastOffset = 0
            }
            return state.lastOffset
        }
        guard fileSize > previousOffset else { return }

        let readStart: UInt64
        if fileSize - previousOffset > Self.maxTailReadBytes {
            readStart = fileSize - Self.maxTailReadBytes
        } else {
            readStart = previousOffset
        }

        guard let handle = try? FileHandle(forReadingFrom: auditURL) else { return }
        defer { try? handle.close() }

        var appendedData = Data()
        do {
            try handle.seek(toOffset: readStart)
            appendedData = try handle.readToEnd() ?? Data()
        } catch {
            return
        }

        stateLock.withLock { state in
            state.lastOffset = fileSize
        }

        guard !appendedData.isEmpty else { return }
        let decoder = JSONDecoder()
        var sawMcpEntry = false
        for rawLine in appendedData.split(separator: 0x0A) {
            let trimmed = rawLine.trimmingPrefix { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }
            guard !trimmed.isEmpty else { continue }
            if let probe = try? decoder.decode(AuditHarnessProbe.self, from: Data(trimmed)),
               probe.harness.caseInsensitiveCompare("MCP") == .orderedSame {
                sawMcpEntry = true
                break
            }
        }
        if sawMcpEntry {
            let handler = stateLock.withLock { $0.onMcpActivity }
            handler?()
        }
    }
}

/// Persistent macOS `NSStatusItem` displaying the FerroCapture viewfinder glyph,
/// categorized menu (`Open FerroCapture` + every capture/video/tool/pipeline action),
/// and ownership of `GlobalHotkeyManager` registering all 23 global Carbon shortcuts.
@MainActor
final class TrayMenuController: NSObject {
    static let didEnterTrayIdleNotification = Notification.Name("ai.ferrocapture.didEnterTrayIdle")

    private let statusItem: NSStatusItem
    private weak var model: FerroCaptureAppModel?
    private var openMainWindow: () -> Void
    private var lastRegionRect: CGRect?
    private let auditWatcher: AuditLogFileWatcher
    private let windowObserverBox = NotificationObserverBox()
    private var pulseResetWorkItem: DispatchWorkItem?
    private var pulseGeneration: UInt64 = 0
    private var isPulsing = false

    /// Global Carbon hotkey manager registering all 23 `HotkeyAction` bindings.
    let hotkeyManager: GlobalHotkeyManager

    init(model: FerroCaptureAppModel, openMainWindow: @escaping () -> Void) {
        self.model = model
        self.openMainWindow = openMainWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.hotkeyManager = GlobalHotkeyManager.shared
        let stateDir = model.vault?.rootDirectory ?? StorageProviderCatalog.defaultStateDirectory()
        self.auditWatcher = AuditLogFileWatcher(stateDirectory: stateDir)
        super.init()
        auditWatcher.setActivityHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleMcpAuditActivity()
            }
        }
        configureStatusButton()
        hotkeyManager.onAction = { [weak self] action in
            self?.handleHotkeyAction(action)
        }
        hotkeyManager.register(registry: model.hotkeys)
        rebuildMenu()
        startAuditWatcher()
        startWindowLifecycleObserver()
    }

    nonisolated deinit {
        auditWatcher.stop()
        windowObserverBox.remove()
    }

    func startAuditWatcher() {
        auditWatcher.start()
    }

    func stopAuditWatcher() {
        auditWatcher.stop()
        pulseResetWorkItem?.cancel()
        pulseResetWorkItem = nil
        pulseGeneration &+= 1
        isPulsing = false
        if let button = statusItem.button {
            button.alphaValue = 1.0
            button.contentTintColor = nil
        }
        configureStatusButton()
    }

    func stopWindowLifecycleObserver() {
        windowObserverBox.remove()
    }

    /// Releases cached Vault thumbnails and posts `didEnterTrayIdleNotification`
    /// when the app transitions to tray-only idle mode (`keepInTray == true`).
    func releaseIdleCachesForTrayMode() {
        guard let model else { return }
        for entry in model.vaultEntries {
            if let path = entry.filePath {
                VaultThumbnailCache.shared.remove(forPath: path)
            }
        }
        NotificationCenter.default.post(name: Self.didEnterTrayIdleNotification, object: self)
    }

    func handleMcpAuditActivity() {
        guard let model, model.mcpPolicy.pulseTrayOnActivity else { return }
        pulseStatusIconForMcpActivity()
    }

    func pulseStatusIconForMcpActivity() {
        guard let button = statusItem.button else { return }
        pulseResetWorkItem?.cancel()
        pulseGeneration &+= 1
        let generation = pulseGeneration
        isPulsing = true

        let accentTint = model.map { NSColor($0.theme.accent) } ?? .controlAccentColor
        button.image?.isTemplate = false
        button.contentTintColor = accentTint
        button.alphaValue = 0.42

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.36
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            button.animator().alphaValue = 1.0
        }

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.pulseGeneration == generation else { return }
                self.isPulsing = false
                self.pulseResetWorkItem = nil
                if let btn = self.statusItem.button {
                    btn.alphaValue = 1.0
                    btn.contentTintColor = nil
                }
                self.configureStatusButton()
            }
        }
        pulseResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func startWindowLifecycleObserver() {
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let closingWindow = notification.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                self?.handleWindowWillClose(closingWindow)
            }
        }
        windowObserverBox.replace(with: token)
    }

    private func handleWindowWillClose(_ closingWindow: NSWindow) {
        guard let model, model.keepInTray else { return }
        guard !(closingWindow is NSPanel),
              closingWindow.styleMask.contains(.closable),
              closingWindow.level == .normal else {
            return
        }
        let hasOtherVisibleMainWindow = NSApp.windows.contains { window in
            window !== closingWindow &&
                window.isVisible &&
                !(window is NSPanel) &&
                window.styleMask.contains(.closable) &&
                window.level == .normal
        }
        guard !hasOtherVisibleMainWindow else { return }
        releaseIdleCachesForTrayMode()
    }

    func rebuildMenu() {
        guard let model else { return }
        hotkeyManager.register(registry: model.hotkeys)

        let menu = NSMenu()
        let providerName = model.providers.first { $0.id == model.defaultProvider }?.displayName ?? "OneDrive"
        let sections = model.hotkeys.buildTrayMenu(
            defaultProviderName: providerName,
            replaySeconds: model.replaySeconds,
            isRecording: model.isRecording,
            hideDesktopIcons: model.hideDesktopIcons,
            recentCount: model.vaultEntries.count
        )

        for (sIdx, section) in sections.enumerated() {
            if sIdx > 0 {
                menu.addItem(.separator())
                let header = NSMenuItem(title: section.heading.uppercased(), action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
            }
            for item in section.items {
                let title = item.statusSuffix.map { "\(item.title)  ·  \($0)" } ?? item.title
                let mi = NSMenuItem(title: title, action: #selector(handleMenuItem(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = item.id
                if let sc = item.shortcut, model.showTrayShortcuts {
                    if #available(macOS 14.4, *) {
                        mi.subtitle = sc
                    } else {
                        mi.title = "\(title)  (\(sc))"
                    }
                }
                menu.addItem(mi)
            }
        }
        statusItem.menu = menu
        configureStatusButton()
    }

    /// Triggers the interactive full-screen Region Capture overlay and routes its action cleanly.
    func presentRegionCaptureOverlay() {
        guard let model else { return }
        model.overlays.showRegionCaptureOverlay(
            theme: model.theme,
            initialRect: lastRegionRect
        ) { [weak self] action in
            self?.handleRegionOverlayAction(action)
        }
    }

    /// Routes any of the 23 global `HotkeyAction` triggers through the same canonical dispatcher as tray menu items.
    func handleHotkeyAction(_ action: HotkeyAction) {
        dispatchAction(id: action.rawValue, label: action.title)
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        let symbol = (model?.isRecording == true) ? "record.circle.fill" : "viewfinder"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "FerroCapture")
        if !isPulsing {
            button.image?.isTemplate = (model?.isRecording != true)
            button.contentTintColor = nil
            button.alphaValue = 1.0
        }
        button.toolTip = "FerroCapture — Open or quick capture"
    }

    @objc private func handleMenuItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        dispatchAction(id: id, label: sender.title)
    }

    private func dispatchAction(id: String, label: String) {
        guard let model else { return }
        switch id {
        case "open_main_app":
            openMainWindow()
        case "capture_region":
            presentRegionCaptureOverlay()
        case "capture_window":
            model.triggerCapture(mode: "window")
        case "capture_display":
            model.triggerCapture(mode: "display")
        case "capture_scroll":
            model.triggerScrollStitch()
        case "repeat_last_region":
            if let rect = lastRegionRect {
                performRegionCapture(rect: rect, pinAfter: false, ocrOnly: false)
            } else {
                presentRegionCaptureOverlay()
            }
        case "self_timer_capture":
            let delay = max(1, model.countdownSeconds)
            model.runWithCountdown(seconds: delay, label: "Display capture") { [weak model] in
                model?.triggerCapture(mode: "display", skipCountdown: true)
            }
        case "record_video":
            model.toggleRecordingState()
        case "pause_resume_record":
            if model.isRecording {
                let paused = model.recorder.togglePause()
                model.statusNotice = paused ? "Recording paused" : "Recording resumed"
                rebuildMenu()
            } else {
                model.statusNotice = "No active recording to pause"
            }
        case "record_gif":
            model.captureRegionGifOrExport()
        case "save_replay":
            model.saveRollingReplay()
        case "presenter_draw":
            model.openPresenterOverlay()
        case "toggle_mic":
            model.micOn.toggle()
            model.statusNotice = model.micOn ? "Microphone unmuted" : "Microphone muted"
            rebuildMenu()
        case "ask_ai_region":
            model.navigate("ai_studio")
            openMainWindow()
        case "grab_text_ocr":
            presentRegionCaptureOverlay()
        case "decode_qr":
            decodeLatestQrOrNotice()
        case "pin_clipboard":
            pinClipboardContent()
        case "ruler_color_picker":
            model.openPixelRulerOverlay()
        case "hide_desktop_icons":
            let hidden = CaptureEngine.toggleDesktopIcons()
            if model.hideDesktopIcons != hidden {
                model.toggleHideDesktopIcons()
            } else {
                model.statusNotice = hidden ? "Desktop icons hidden" : "Desktop icons visible"
                rebuildMenu()
            }
        case "open_vault", "recent_captures":
            model.navigate("vault")
            openMainWindow()
        case "quick_upload_last":
            if let latest = model.vaultEntries.first {
                model.uploadVaultEntry(latest, to: model.defaultProvider)
            } else {
                model.statusNotice = "Vault is empty — capture something first"
            }
        case "run_pipeline", "run_pipeline_safe_share":
            model.navigate("pipelines")
            openMainWindow()
        case "save_target":
            model.navigate("settings_storage")
            openMainWindow()
        case "open_settings":
            model.navigate("settings_hotkeys")
            openMainWindow()
        case "quit":
            stopAuditWatcher()
            stopWindowLifecycleObserver()
            hotkeyManager.unregisterAll()
            model.shutdown()
            NSApp.terminate(nil)
        default:
            model.statusNotice = "Triggered: \(label)"
            openMainWindow()
        }
    }

    private func handleRegionOverlayAction(_ action: RegionOverlayAction) {
        guard let model else { return }
        switch action {
        case .capture(let rect):
            lastRegionRect = rect
            performRegionCapture(rect: rect, pinAfter: false, ocrOnly: false)
        case .record(let rect):
            lastRegionRect = rect
            model.toggleRecordingState()
            model.statusNotice = "Recording region \(Int(rect.width))×\(Int(rect.height))"
        case .gif(let rect):
            lastRegionRect = rect
            model.captureRegionGif(rect: rect)
        case .scrolling(let rect):
            lastRegionRect = rect
            model.triggerScrollStitch()
        case .ocr(let rect):
            lastRegionRect = rect
            performRegionCapture(rect: rect, pinAfter: false, ocrOnly: true)
        case .pin(let rect):
            lastRegionRect = rect
            performRegionCapture(rect: rect, pinAfter: true, ocrOnly: false)
        case .colorCopied(let formatted, let formats):
            model.sampledColorSummary = "\(formats.hex) · \(formats.oklch)"
            model.statusNotice = "Copied \(formatted)"
        case .cancel:
            model.statusNotice = "Region capture cancelled"
        }
    }

    private func performRegionCapture(rect: CGRect, pinAfter: Bool, ocrOnly: Bool) {
        guard let model, let vault = model.vault else { return }
        let ext = model.defaultImageFormat.lowercased()
        let fileName = LocalVaultStore.formatFilename(
            template: model.filenameTemplate,
            app: ocrOnly ? "ocr-region" : "region",
            ext: ext
        )
        let outURL = vault.rootDirectory.appendingPathComponent(fileName)
        let theme = model.theme
        let providers = model.providers
        let defaultProvider = model.defaultProvider

        Task { @MainActor [weak self] in
            struct TrayCaptureOutput: Sendable {
                let entry: VaultEntry
                let refreshed: [VaultEntry]
                let bytes: Int
                let ocrClean: String
            }
            do {
                let output = try await Task.detached(priority: .userInitiated) { () throws -> TrayCaptureOutput in
                    try CaptureEngine.captureRegionToFile(rect: rect, outputURL: outURL)
                    let attrs = (try? FileManager.default.attributesOfItem(atPath: outURL.path)) ?? [:]
                    let bytes = (attrs[.size] as? Int) ?? 0
                    let ocrRaw = (try? CaptureEngine.extractText(fromImageURL: outURL)) ?? ""
                    let ocrClean = PiiScanner.scan(text: ocrRaw).redactedText
                    let entry = try vault.recordEntry(
                        fileName: fileName,
                        filePath: outURL.path,
                        mediaType: ocrOnly ? .ocr : .image,
                        width: Int(rect.width.rounded()),
                        height: Int(rect.height.rounded()),
                        byteCount: bytes,
                        appName: "FerroCapture",
                        ocrText: ocrClean,
                        providerId: .local
                    )
                    let refreshed = vault.allEntries()
                    return TrayCaptureOutput(entry: entry, refreshed: refreshed, bytes: bytes, ocrClean: ocrClean)
                }.value
                guard let self, let model = self.model else { return }
                let entry = output.entry
                let ocrClean = output.ocrClean
                let bytes = output.bytes
                model.vaultEntries = output.refreshed
                if ocrOnly {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(ocrClean, forType: .string)
                    model.statusNotice = ocrClean.isEmpty
                        ? "OCR found no text in region"
                        : "Copied OCR text (\(ocrClean.count) chars)"
                } else if pinAfter {
                    let img = NSImage(contentsOf: outURL)
                    model.overlays.showPinWindow(
                        title: fileName,
                        ocrText: ocrClean,
                        theme: theme,
                        image: img
                    )
                    model.statusNotice = "Pinned \(fileName)"
                } else {
                    model.statusNotice = "Saved \(fileName)"
                    model.overlays.showQuickShelf(
                        fileURL: outURL,
                        fileName: fileName,
                        mediaTag: ext.uppercased(),
                        byteCount: bytes,
                        providers: providers,
                        theme: theme,
                        onPin: { [weak model] in
                            guard let model else { return }
                            model.overlays.showPinWindow(
                                title: fileName,
                                ocrText: ocrClean,
                                theme: model.theme,
                                image: NSImage(contentsOf: outURL)
                            )
                        },
                        onAnnotate: { [weak model, weak self] in
                            model?.navigate("studio_image")
                            self?.openMainWindow()
                        },
                        onUpload: { [weak model] providerId in
                            model?.uploadVaultEntry(entry, to: providerId == .local ? defaultProvider : providerId)
                        }
                    )
                }
                self.rebuildMenu()
            } catch {
                self?.model?.statusNotice = error.localizedDescription
            }
        }
    }

    private func decodeLatestQrOrNotice() {
        guard let model else { return }
        guard let path = model.vaultEntries.first(where: { $0.mediaType == .image && $0.filePath != nil })?.filePath else {
            model.statusNotice = "No image in Vault to decode QR/barcode"
            return
        }
        let url = URL(fileURLWithPath: path)
        do {
            let payloads = try CaptureEngine.decodeQrCodes(fromImageURL: url)
            if let first = payloads.first {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(first, forType: .string)
                model.statusNotice = "Decoded \(payloads.count) code(s): \(first)"
            } else {
                model.statusNotice = "No QR or barcode found in \((path as NSString).lastPathComponent)"
            }
        } catch {
            model.statusNotice = "QR decode error: \(error.localizedDescription)"
        }
    }

    private func pinClipboardContent() {
        guard let model else { return }
        let pb = NSPasteboard.general
        let img = NSImage(pasteboard: pb)
        let text = pb.string(forType: .string) ?? ""
        if img == nil && text.isEmpty {
            model.showPinPreview()
            return
        }
        model.overlays.showPinWindow(
            title: "Clipboard",
            ocrText: text,
            theme: model.theme,
            image: img
        )
        model.statusNotice = "Pinned clipboard item"
    }
}
