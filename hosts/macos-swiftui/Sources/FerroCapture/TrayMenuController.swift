import AppKit
import FerroCaptureKit
import SwiftUI

/// Persistent macOS `NSStatusItem` displaying the FerroCapture viewfinder glyph,
/// categorized menu (`Open FerroCapture` + every capture/video/tool/pipeline action),
/// and ownership of `GlobalHotkeyManager` registering all 23 global Carbon shortcuts.
@MainActor
final class TrayMenuController: NSObject {
    private let statusItem: NSStatusItem
    private weak var model: FerroCaptureAppModel?
    private var openMainWindow: () -> Void
    private var lastRegionRect: CGRect?

    /// Global Carbon hotkey manager registering all 23 `HotkeyAction` bindings.
    let hotkeyManager: GlobalHotkeyManager

    init(model: FerroCaptureAppModel, openMainWindow: @escaping () -> Void) {
        self.model = model
        self.openMainWindow = openMainWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.hotkeyManager = GlobalHotkeyManager.shared
        super.init()
        configureStatusButton()
        hotkeyManager.onAction = { [weak self] action in
            self?.handleHotkeyAction(action)
        }
        hotkeyManager.register(registry: model.hotkeys)
        rebuildMenu()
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
        button.image?.isTemplate = (model?.isRecording != true)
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
            model.statusNotice = "Self-timer capture in \(delay)s…"
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                self?.model?.triggerCapture(mode: "display")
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
