import AppKit
import AVFoundation
import Carbon
import FerroCaptureKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Typed Overlay Contracts

/// Typed action emitted by the interactive full-screen Region Capture overlay.
public enum RegionOverlayAction: Sendable, Equatable {
    case capture(rect: CGRect)
    case window(windowID: Int, rect: CGRect)
    case record(rect: CGRect)
    case gif(rect: CGRect)
    case scrolling(rect: CGRect)
    case ocr(rect: CGRect)
    case pin(rect: CGRect)
    case colorCopied(formatted: String, formats: ColorFormats)
    case cancel
}

/// Typed action emitted by the floating interactive Scrolling 2D Capture HUD.
public enum ScrollingHudAction: Sendable, Equatable {
    case captureFrame
    case toggleAutoScroll(enabled: Bool)
    case finishAndStitch
    case cancel
}

/// Active color format copied when pressing `C` inside the 8× pixel magnifier loupe.
public enum ColorCopyFormat: String, CaseIterable, Sendable {
    case hex = "HEX"
    case rgb = "RGB"
    case oklch = "OKLCH"

    public func format(_ colors: ColorFormats) -> String {
        switch self {
        case .hex: return colors.hex
        case .rgb: return colors.rgb
        case .oklch: return colors.oklch
        }
    }

    public func next() -> ColorCopyFormat {
        switch self {
        case .hex: return .rgb
        case .rgb: return .oklch
        case .oklch: return .hex
        }
    }
}

/// Keyable borderless `NSPanel` so keyboard shortcuts (`Esc`, `Space`, `C`, `Tab`, `Return`) fire immediately.
private final class KeyableOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Pre-rendered RGBA pixel buffer for O(1) color sampling and 8× magnifier loupe cropping.
final class SnapshotPixelBuffer: @unchecked Sendable {
    let cgImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
    let bytesPerRow: Int
    private let rgbaBytes: [UInt8]

    init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let bpr = w * 4
        var buffer = [UInt8](repeating: 0, count: h * bpr)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bpr,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        self.cgImage = cgImage
        self.pixelWidth = w
        self.pixelHeight = h
        self.bytesPerRow = bpr
        self.rgbaBytes = buffer
    }

    func sampleColor(normalizedX: CGFloat, normalizedY: CGFloat) -> ColorFormats {
        let px = min(pixelWidth - 1, max(0, Int((normalizedX * CGFloat(pixelWidth)).rounded(.down))))
        let py = min(pixelHeight - 1, max(0, Int((normalizedY * CGFloat(pixelHeight)).rounded(.down))))
        let offset = py * bytesPerRow + px * 4
        let r = Double(rgbaBytes[offset]) / 255.0
        let g = Double(rgbaBytes[offset + 1]) / 255.0
        let b = Double(rgbaBytes[offset + 2]) / 255.0
        return ColorSpaceConverter.convert(r: r, g: g, b: b)
    }

    func cropPatch(normalizedX: CGFloat, normalizedY: CGFloat, cols: Int = 19, rows: Int = 13) -> CGImage? {
        guard cols > 0, rows > 0 else { return nil }
        let cx = min(pixelWidth - 1, max(0, Int((normalizedX * CGFloat(pixelWidth)).rounded(.down))))
        let cy = min(pixelHeight - 1, max(0, Int((normalizedY * CGFloat(pixelHeight)).rounded(.down))))
        let wantedX = cx - cols / 2
        let wantedY = cy - rows / 2

        // Fast path when fully inside image bounds.
        if wantedX >= 0 && wantedY >= 0 && wantedX + cols <= pixelWidth && wantedY + rows <= pixelHeight {
            return cgImage.cropping(to: CGRect(x: wantedX, y: wantedY, width: cols, height: rows))
        }

        // Edge-exact path: pad out-of-bounds pixels with dark canvas so the target pixel stays centered.
        let srcMinX = max(0, wantedX)
        let srcMinY = max(0, wantedY)
        let srcMaxX = min(pixelWidth, wantedX + cols)
        let srcMaxY = min(pixelHeight, wantedY + rows)
        let srcW = srcMaxX - srcMinX
        let srcH = srcMaxY - srcMinY
        guard srcW > 0, srcH > 0,
              let cropped = cgImage.cropping(to: CGRect(x: srcMinX, y: srcMinY, width: srcW, height: srcH)) else {
            return nil
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: cols,
            height: rows,
            bitsPerComponent: 8,
            bytesPerRow: cols * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return cropped
        }
        ctx.setFillColor(red: 0.043, green: 0.055, blue: 0.078, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: cols, height: rows))
        // CGContext uses bottom-left origin; flip destination Y relative to top-left patch coordinates.
        let dstX = srcMinX - wantedX
        let dstTopY = srcMinY - wantedY
        let dstBottomY = rows - dstTopY - srcH
        ctx.draw(cropped, in: CGRect(x: dstX, y: dstBottomY, width: srcW, height: srcH))
        return ctx.makeImage() ?? cropped
    }
}

// MARK: - Overlay Window Manager

/// Manages the interactive Region Capture overlay, always-on-top Pin-to-Screen windows,
/// and the live post-capture Quick-Access Floating Shelf.
@MainActor
final class OverlayWindowManager {
    private var pinPanels: [NSPanel] = []
    private var shelfPanel: NSPanel?
    private var shelfAutoDismissTask: Task<Void, Never>?
    private var shelfAutoDismissSeconds: Int = QuickShelfPolicy.defaultAutoDismissSeconds
    private var shelfIsHovered = false
    private var shelfPopoverOpen = false
    private var regionPanel: NSPanel?
    private var regionKeyMonitor: Any?
    private var regionMouseMonitor: Any?
    private var isCrosshairCursorPushed = false
    private var scrollingPanel: NSPanel?
    private var scrollingState: ScrollingHudState?
    private var webcamPanel: NSPanel?
    private var webcamSessionBox: CaptureSessionBox?
    private let webcamQueue = DispatchQueue(label: "ai.ferrocapture.webcam", qos: .userInitiated)
    private var presenterPanel: NSPanel?
    private var presenterKeyMonitor: Any?
    private var presenterTimer: Timer?
    private var rulerPanel: NSPanel?
    private var rulerKeyMonitor: Any?
    private var ripplePanel: NSPanel?
    private var rippleDismissTask: Task<Void, Never>?
    private var keystrokePanel: NSPanel?
    private var keystrokeDismissTask: Task<Void, Never>?
    private var recordingFramePanel: NSPanel?
    private var recordingControlPanel: NSPanel?
    private var recordingHudState: RecordingHudState?
    private var countdownPanel: NSPanel?
    private var countdownKeyMonitor: Any?
    private var countdownTask: Task<Void, Never>?

    private final class CaptureSessionBox: @unchecked Sendable {
        let session: AVCaptureSession
        init(_ session: AVCaptureSession) { self.session = session }
    }

    var isRegionOverlayVisible: Bool {
        regionPanel?.isVisible == true
    }

    var isScrollingHudVisible: Bool {
        scrollingPanel?.isVisible == true
    }

    var activePinCount: Int {
        pinPanels.filter(\.isVisible).count
    }

    func activeOverlayWindowNumbers() -> [CGWindowID] {
        let candidates: [NSPanel?] = [
            regionPanel,
            scrollingPanel,
            webcamPanel,
            presenterPanel,
            rulerPanel,
            ripplePanel,
            keystrokePanel,
            recordingFramePanel,
            recordingControlPanel,
            countdownPanel,
            shelfPanel,
        ]
        return candidates.compactMap { panel in
            guard let panel, panel.isVisible, panel.windowNumber > 0 else { return nil }
            return CGWindowID(panel.windowNumber)
        }
    }

    // MARK: - Interactive Full-Screen Region Capture Overlay

    func showRegionCaptureOverlay(
        theme: UiThemeStyle,
        mode: RegionOverlayMode = .interactive,
        initialRect: CGRect? = nil,
        screenSnapshot: CGImage? = nil,
        onAction: @escaping @MainActor (RegionOverlayAction) -> Void
    ) {
        dismissQuickShelf()
        dismissRegionCaptureOverlay()

        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else {
            onAction(.cancel)
            return
        }

        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()
        let quartzBounds = CGDisplayBounds(displayID)
        let windows = CaptureEngine.discoverWindows(limit: 40)
        let initialCursor = RegionSelectionGeometry.cocoaToOverlayPoint(
            mouseLocation: NSEvent.mouseLocation,
            screenFrame: screen.frame
        )

        let state = RegionOverlayState(
            screenSize: screen.frame.size,
            quartzOrigin: quartzBounds.origin,
            windows: windows,
            mode: mode,
            initialCursor: initialCursor,
            initialRect: initialRect,
            initialSnapshot: screenSnapshot.flatMap { SnapshotPixelBuffer(cgImage: $0) }
        )

        let panel = KeyableOverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(screen.frame, display: true)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false

        let emit: @MainActor (RegionOverlayAction) -> Void = { [weak self] action in
            switch action {
            case .colorCopied:
                onAction(action)
            default:
                self?.dismissRegionCaptureOverlay()
                onAction(action)
            }
        }

        panel.contentView = NSHostingView(
            rootView: RegionCaptureOverlayView(state: state, onAction: emit)
                .captureTheme(theme)
        )
        regionPanel = panel

        installRegionKeyMonitor(state: state, onAction: emit)
        installRegionMouseMonitor(state: state, screenFrame: screen.frame)

        if !isCrosshairCursorPushed {
            NSCursor.crosshair.push()
            isCrosshairCursorPushed = true
        }

        if state.snapshot == nil {
            Task { @MainActor [weak self, weak state] in
                let captured = try? await CaptureEngine.captureDisplaySnapshot(displayID: displayID)
                if let captured, let buffer = SnapshotPixelBuffer(cgImage: captured) {
                    state?.snapshot = buffer
                    state?.refreshLoupeSample()
                }
                guard let self, let panel = self.regionPanel else { return }
                panel.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func dismissRegionCaptureOverlay() {
        if let monitor = regionMouseMonitor {
            NSEvent.removeMonitor(monitor)
            regionMouseMonitor = nil
        }
        if let monitor = regionKeyMonitor {
            NSEvent.removeMonitor(monitor)
            regionKeyMonitor = nil
        }
        if isCrosshairCursorPushed {
            NSCursor.pop()
            isCrosshairCursorPushed = false
        }
        if let panel = regionPanel {
            panel.orderOut(nil)
            panel.close()
            regionPanel = nil
        }
    }

    private func installRegionMouseMonitor(state: RegionOverlayState, screenFrame: CGRect) {
        regionMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak state] event in
            guard let state else { return event }
            let local = RegionSelectionGeometry.cocoaToOverlayPoint(
                mouseLocation: NSEvent.mouseLocation,
                screenFrame: screenFrame
            )
            state.onHover(at: local)
            return event
        }
    }

    private func installRegionKeyMonitor(
        state: RegionOverlayState,
        onAction: @escaping @MainActor (RegionOverlayAction) -> Void
    ) {
        regionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak state] event in
            guard let state else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape:
                onAction(.cancel)
                return nil
            case kVK_Space:
                state.toggleWindowSnap()
                return nil
            case kVK_Tab:
                state.cycleColorFormat()
                return nil
            case kVK_ANSI_C:
                let copied = state.copyCurrentColorToPasteboard()
                onAction(.colorCopied(formatted: copied.formatted, formats: copied.formats))
                return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if let action = state.confirmAction() {
                    onAction(action)
                }
                return nil
            default:
                return event
            }
        }
    }

    // MARK: - Always-on-Top Pin-to-Screen Overlay

    func showPinWindow(title: String, ocrText: String, theme: UiThemeStyle, image: NSImage? = nil) {
        let initialHeight: CGFloat = image != nil ? 320 : 210
        let originX = CGFloat(120 + pinPanels.count * 26)
        let originY = CGFloat(420 - pinPanels.count * 26)
        let contentRect = NSRect(x: originX, y: originY, width: 420, height: initialHeight)
        let panel = NSPanel(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Pinned · \(title)"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(
            rootView: PinOverlayContentView(
                title: title,
                ocrText: ocrText,
                pinnedImage: image,
                onClose: { [weak panel] in panel?.close() },
                onOpacity: { [weak panel] alpha in panel?.alphaValue = alpha },
                onGhost: { [weak panel] ghost in panel?.ignoresMouseEvents = ghost }
            ).captureTheme(theme)
        )
        panel.makeKeyAndOrderFront(nil)
        pinPanels.append(panel)
    }

    // MARK: - Post-Capture Quick-Access Floating Shelf

    /// Backwards-compatible minimal overload.
    func showQuickShelf(
        fileName: String,
        summary: String,
        theme: UiThemeStyle,
        onOpenStudio: @escaping () -> Void,
        onPin: @escaping () -> Void
    ) {
        showQuickShelf(
            fileURL: nil,
            thumbnail: nil,
            fileName: fileName,
            mediaTag: inferMediaTag(from: fileName),
            byteCount: 0,
            summary: summary,
            providers: StorageProviderCatalog.defaultProviders(isAppleOS: true),
            theme: theme,
            onCopy: nil,
            onPin: onPin,
            onAnnotate: onOpenStudio,
            onUpload: nil
        )
    }

    /// Live floating shelf matching `01-hud-and-overlays.png`: real thumbnail, drag-out, Copy, Pin, Annotate, Upload.
    func showQuickShelf(
        fileURL: URL?,
        thumbnail: NSImage? = nil,
        fileName: String,
        mediaTag: String? = nil,
        byteCount: Int = 0,
        summary: String? = nil,
        providers: [StorageProviderDescriptor] = [],
        autoDismissSeconds: Int = QuickShelfPolicy.defaultAutoDismissSeconds,
        theme: UiThemeStyle,
        onCopy: (() -> Void)? = nil,
        onPin: @escaping () -> Void,
        onAnnotate: @escaping () -> Void,
        onOpenVault: (() -> Void)? = nil,
        onAsk: (() -> Void)? = nil,
        onOrganize: (() -> Void)? = nil,
        onUpload: ((StorageProviderId) -> Void)? = nil
    ) {
        let resolvedImage = thumbnail ?? fileURL.flatMap { NSImage(contentsOf: $0) }
        let resolvedTag = mediaTag ?? inferMediaTag(from: fileName)
        let resolvedProviders = providers.isEmpty && onOpenVault == nil
            ? StorageProviderCatalog.defaultProviders(isAppleOS: true)
            : providers
        let resolvedSubtitle: String = {
            if byteCount > 0 {
                return "Drag to share · \(CaptureEngine.formatByteCount(byteCount))"
            }
            if let summary, !summary.isEmpty {
                return summary
            }
            return "Drag to share"
        }()

        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let targetFrame = QuickShelfPolicy.shelfFrame(in: visibleFrame)

        shelfAutoDismissTask?.cancel()
        shelfAutoDismissTask = nil
        shelfAutoDismissSeconds = QuickShelfPolicy.normalizedAutoDismissSeconds(autoDismissSeconds)
        shelfIsHovered = false
        shelfPopoverOpen = false

        let panel = shelfPanel ?? {
            let p = NSPanel(
                contentRect: targetFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            shelfPanel = p
            return p
        }()
        panel.setFrame(targetFrame, display: true)
        panel.contentView = NSHostingView(
            rootView: QuickShelfView(
                fileURL: fileURL,
                thumbnail: resolvedImage,
                fileName: fileName,
                mediaTag: resolvedTag,
                subtitle: resolvedSubtitle,
                providers: resolvedProviders,
                onCopy: {
                    if let onCopy {
                        onCopy()
                    } else {
                        Self.defaultCopyToPasteboard(fileURL: fileURL, image: resolvedImage, fallbackText: fileName)
                    }
                },
                onPin: { [weak self] in
                    self?.dismissQuickShelf()
                    onPin()
                },
                onAnnotate: { [weak self] in
                    self?.dismissQuickShelf()
                    onAnnotate()
                },
                onOpenVault: onOpenVault, onAsk: onAsk, onOrganize: onOrganize,
                onUpload: { [weak self] providerId in
                    self?.dismissQuickShelf()
                    onUpload?(providerId)
                },
                onHoverChanged: { [weak self] hovering in
                    self?.updateQuickShelfHover(hovering)
                },
                onPopoverChanged: { [weak self] open in
                    self?.updateQuickShelfPopover(open)
                },
                onDismiss: { [weak self] in
                    self?.dismissQuickShelf()
                }
            ).captureTheme(theme)
        )
        panel.orderFront(nil)
        scheduleQuickShelfAutoDismiss()
    }

    func dismissQuickShelf() {
        shelfAutoDismissTask?.cancel()
        shelfAutoDismissTask = nil
        shelfIsHovered = false
        shelfPopoverOpen = false
        shelfPanel?.orderOut(nil)
    }

    private func updateQuickShelfHover(_ hovering: Bool) {
        shelfIsHovered = hovering
        if QuickShelfPolicy.shouldAutoDismiss(
            isHovered: shelfIsHovered,
            isPopoverOpen: shelfPopoverOpen,
            autoDismissSeconds: shelfAutoDismissSeconds
        ) {
            scheduleQuickShelfAutoDismiss()
        } else {
            shelfAutoDismissTask?.cancel()
            shelfAutoDismissTask = nil
        }
    }

    private func updateQuickShelfPopover(_ open: Bool) {
        shelfPopoverOpen = open
        if QuickShelfPolicy.shouldAutoDismiss(
            isHovered: shelfIsHovered,
            isPopoverOpen: shelfPopoverOpen,
            autoDismissSeconds: shelfAutoDismissSeconds
        ) {
            scheduleQuickShelfAutoDismiss()
        } else {
            shelfAutoDismissTask?.cancel()
            shelfAutoDismissTask = nil
        }
    }

    private func scheduleQuickShelfAutoDismiss() {
        shelfAutoDismissTask?.cancel()
        guard QuickShelfPolicy.shouldAutoDismiss(
            isHovered: shelfIsHovered,
            isPopoverOpen: shelfPopoverOpen,
            autoDismissSeconds: shelfAutoDismissSeconds
        ) else {
            shelfAutoDismissTask = nil
            return
        }
        let delaySeconds = shelfAutoDismissSeconds
        shelfAutoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, let self else { return }
            if QuickShelfPolicy.shouldAutoDismiss(
                isHovered: self.shelfIsHovered,
                isPopoverOpen: self.shelfPopoverOpen,
                autoDismissSeconds: self.shelfAutoDismissSeconds
            ) {
                self.dismissQuickShelf()
            }
        }
    }

    // MARK: - Floating Interactive Scrolling Capture HUD

    func showScrollingCaptureHud(
        rect: CGRect,
        theme: UiThemeStyle,
        onAction: @escaping @MainActor (ScrollingHudAction) -> Void
    ) {
        dismissScrollingCaptureHud()
        let hudState = ScrollingHudState(
            regionLabel: "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))",
            frameCount: 0,
            statusText: "Scroll content, then capture frames",
            isAutoScrolling: false,
            isBusy: false
        )
        scrollingState = hudState

        let hudW: CGFloat = 590
        let hudH: CGFloat = 56
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = min(visible.maxX - hudW - 16, max(visible.minX + 16, visible.midX - hudW * 0.5))
        let originY = visible.minY + 28

        let panel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: hudW, height: hudH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(
            rootView: ScrollingCaptureHudView(state: hudState, onAction: onAction)
                .captureTheme(theme)
        )
        scrollingPanel = panel
        panel.orderFront(nil)
    }

    func updateScrollingCaptureHud(
        frameCount: Int,
        statusText: String,
        isAutoScrolling: Bool,
        isBusy: Bool = false
    ) {
        scrollingState?.frameCount = frameCount
        scrollingState?.statusText = statusText
        scrollingState?.isAutoScrolling = isAutoScrolling
        scrollingState?.isBusy = isBusy
    }

    func dismissScrollingCaptureHud() {
        if let panel = scrollingPanel {
            panel.orderOut(nil)
            panel.close()
            scrollingPanel = nil
        }
        scrollingState = nil
    }

    // MARK: - Real Webcam PiP Bubble (`AVCaptureSession` + Corner Snap)

    /// Opens a floating non-activating webcam preview bubble (`"Circle"` or `"Rounded"`).
    /// Passing `"Off"` or lacking camera permission cleanly dismisses without prompting repeatedly.
    func showWebcamBubble(shape: String, corner: WebcamCorner = .bottomRight, theme: UiThemeStyle) {
        let normalized = shape.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized == "circle" || normalized == "rounded" else {
            dismissWebcamBubble()
            return
        }
        let isCircle = (normalized == "circle")
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            presentWebcamPanel(isCircle: isCircle, corner: corner, theme: theme)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.presentWebcamPanel(isCircle: isCircle, corner: corner, theme: theme)
                    } else {
                        self.dismissWebcamBubble()
                    }
                }
            }
        case .denied, .restricted:
            dismissWebcamBubble()
        @unknown default:
            dismissWebcamBubble()
        }
    }

    func repositionWebcamBubble(corner: WebcamCorner) {
        guard let panel = webcamPanel else { return }
        let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrameOrigin(Self.webcamOrigin(for: panel.frame.size, in: visible, corner: corner))
    }

    private static func webcamOrigin(for size: NSSize, in visible: NSRect, corner: WebcamCorner) -> NSPoint {
        let inset: CGFloat = 24
        switch corner {
        case .bottomRight:
            return NSPoint(x: visible.maxX - size.width - inset, y: visible.minY + inset)
        case .bottomLeft:
            return NSPoint(x: visible.minX + inset, y: visible.minY + inset)
        case .topRight:
            return NSPoint(x: visible.maxX - size.width - inset, y: visible.maxY - size.height - inset)
        case .topLeft:
            return NSPoint(x: visible.minX + inset, y: visible.maxY - size.height - inset)
        }
    }

    private func presentWebcamPanel(isCircle: Bool, corner: WebcamCorner, theme: UiThemeStyle) {
        dismissWebcamBubble()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            return
        }
        let session = AVCaptureSession()
        session.beginConfiguration()
        if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }
        if session.canAddInput(input) {
            session.addInput(input)
        } else {
            session.commitConfiguration()
            return
        }
        session.commitConfiguration()

        let box = CaptureSessionBox(session)
        webcamSessionBox = box

        let w: CGFloat = isCircle ? 148 : 176
        let h: CGFloat = isCircle ? 148 : 124
        let size = NSSize(width: w, height: h)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = NSRect(origin: Self.webcamOrigin(for: size, in: visible, corner: corner), size: size)

        let panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        let previewView = WebcamBubbleHostView(frame: NSRect(origin: .zero, size: rect.size), isCircle: isCircle, session: session, theme: theme)
        panel.contentView = previewView
        webcamPanel = panel
        panel.orderFront(nil)

        webcamQueue.async {
            box.session.startRunning()
        }
    }

    func dismissWebcamBubble() {
        if let box = webcamSessionBox {
            webcamSessionBox = nil
            webcamQueue.async {
                if box.session.isRunning {
                    box.session.stopRunning()
                }
            }
        }
        if let panel = webcamPanel {
            panel.orderOut(nil)
            panel.close()
            webcamPanel = nil
        }
    }

    // MARK: - Presenter Draw & Laser Pointer Overlay

    func showPresenterOverlay(theme: UiThemeStyle, onDismiss: @escaping @MainActor () -> Void = {}) {
        dismissPresenterOverlay()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            onDismiss()
            return
        }

        let state = PresenterOverlayState()
        let panel = KeyableOverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(screen.frame, display: true)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false

        let closeAction: @MainActor () -> Void = { [weak self] in
            self?.dismissPresenterOverlay()
            onDismiss()
        }

        panel.contentView = NSHostingView(
            rootView: PresenterOverlayView(state: state, onDismiss: closeAction)
                .captureTheme(theme)
        )
        presenterPanel = panel

        presenterKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak state] event in
            switch Int(event.keyCode) {
            case kVK_Escape:
                closeAction()
                return nil
            case kVK_ANSI_C:
                state?.clearAll()
                return nil
            case kVK_ANSI_L:
                state?.isLaserMode = true
                return nil
            case kVK_ANSI_D:
                state?.isLaserMode = false
                return nil
            default:
                return event
            }
        }

        presenterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak state] _ in
            Task { @MainActor in
                state?.pruneExpiredLaserPoints()
            }
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismissPresenterOverlay() {
        presenterTimer?.invalidate()
        presenterTimer = nil
        if let monitor = presenterKeyMonitor {
            NSEvent.removeMonitor(monitor)
            presenterKeyMonitor = nil
        }
        if let panel = presenterPanel {
            panel.orderOut(nil)
            panel.close()
            presenterPanel = nil
        }
    }

    // MARK: - Recording Click Ripple & Keystroke HUD (Click-Through)

    func showClickRipple(at screenPoint: CGPoint, theme: UiThemeStyle) {
        rippleDismissTask?.cancel()
        let size: CGFloat = 84
        let rect = NSRect(x: screenPoint.x - size * 0.5, y: screenPoint.y - size * 0.5, width: size, height: size)
        let panel = ripplePanel ?? {
            let p = NSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .screenSaver
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.isReleasedWhenClosed = false
            ripplePanel = p
            return p
        }()
        panel.setFrame(rect, display: true)
        panel.contentView = NSHostingView(
            rootView: ClickRippleView(id: UUID())
                .captureTheme(theme)
        )
        panel.orderFront(nil)
        rippleDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.48, theme.slowSeconds + 0.08)))
            guard !Task.isCancelled else { return }
            self?.ripplePanel?.orderOut(nil)
        }
    }

    func showKeystrokeHud(keys: String, theme: UiThemeStyle) {
        let trimmed = keys.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        keystrokeDismissTask?.cancel()

        let hudW: CGFloat = max(140, min(460, CGFloat(trimmed.count) * 14 + 68))
        let hudH: CGFloat = 46
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = NSRect(x: visible.midX - hudW * 0.5, y: visible.minY + 42, width: hudW, height: hudH)

        let panel = keystrokePanel ?? {
            let p = NSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.isReleasedWhenClosed = false
            keystrokePanel = p
            return p
        }()
        panel.setFrame(rect, display: true)
        panel.contentView = NSHostingView(
            rootView: KeystrokeHudView(keys: trimmed)
                .captureTheme(theme)
        )
        panel.orderFront(nil)
        keystrokeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.keystrokePanel?.orderOut(nil)
        }
    }

    /// Shows a click-through crimson recording frame border and a floating, draggable
    /// Recording Control Bar (`timer · dimensions · Pause/Resume · Stop`).
    /// Both windows use `sharingType = .none` and return their `CGWindowID`s so
    /// `ScreenCaptureKit` excludes them from the recorded video stream.
    func showRecordingOverlays(
        target: CaptureTarget,
        theme: UiThemeStyle,
        onTogglePause: @escaping @MainActor () -> Void,
        onStop: @escaping @MainActor () -> Void
    ) -> [CGWindowID] {
        dismissRecordingFrameOverlays()

        let targetScreen: NSScreen? = {
            switch target {
            case .display(let id), .region(_, let id):
                if let id, let match = NSScreen.screens.first(where: {
                    let num = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                    return num == id
                }) {
                    return match
                }
            case .window:
                break
            }
            return NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main
                ?? NSScreen.screens.first
        }()
        guard let screen = targetScreen else { return [] }

        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()
        let displayBounds = CGDisplayBounds(displayID)
        let borderWidth: CGFloat = 3
        let frameRect = RecordingFrameGeometry.frameOverlayRect(
            for: target,
            screenFrame: screen.frame,
            displayBounds: displayBounds,
            borderWidth: borderWidth
        )

        let hudState = RecordingHudState(
            dimensionLabel: RecordingFrameGeometry.targetDimensionLabel(for: target)
        )
        recordingHudState = hudState

        let framePanel = NSPanel(
            contentRect: frameRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        framePanel.setFrame(frameRect, display: true)
        framePanel.level = .statusBar
        framePanel.isOpaque = false
        framePanel.backgroundColor = .clear
        framePanel.hasShadow = false
        framePanel.ignoresMouseEvents = true
        framePanel.sharingType = .none
        framePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        framePanel.isReleasedWhenClosed = false
        framePanel.contentView = NSHostingView(
            rootView: RecordingFrameOverlayView(state: hudState)
                .captureTheme(theme)
        )
        recordingFramePanel = framePanel
        framePanel.orderFront(nil)

        let barSize = CGSize(width: 316, height: 40)
        let barOrigin = RecordingFrameGeometry.controlBarOrigin(
            forFrame: frameRect,
            barSize: barSize,
            visibleFrame: screen.visibleFrame,
            margin: 12
        )
        let barRect = CGRect(origin: barOrigin, size: barSize)
        let controlPanel = NSPanel(
            contentRect: barRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        controlPanel.setFrame(barRect, display: true)
        controlPanel.level = .floating
        controlPanel.isOpaque = false
        controlPanel.backgroundColor = .clear
        controlPanel.hasShadow = true
        controlPanel.isMovableByWindowBackground = true
        controlPanel.ignoresMouseEvents = false
        controlPanel.sharingType = .none
        controlPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        controlPanel.isReleasedWhenClosed = false
        controlPanel.contentView = NSHostingView(
            rootView: RecordingControlBarView(
                state: hudState,
                onTogglePause: onTogglePause,
                onStop: onStop
            )
            .captureTheme(theme)
        )
        recordingControlPanel = controlPanel
        controlPanel.orderFront(nil)

        var excluded: [CGWindowID] = []
        if framePanel.windowNumber > 0 {
            excluded.append(CGWindowID(framePanel.windowNumber))
        }
        if controlPanel.windowNumber > 0 {
            excluded.append(CGWindowID(controlPanel.windowNumber))
        }
        return excluded
    }

    func updateRecordingOverlay(elapsedSec: Double, isPaused: Bool) {
        recordingHudState?.elapsedSec = elapsedSec
        recordingHudState?.isPaused = isPaused
    }

    private func dismissRecordingFrameOverlays() {
        if let panel = recordingFramePanel {
            panel.orderOut(nil)
            panel.close()
            recordingFramePanel = nil
        }
        if let panel = recordingControlPanel {
            panel.orderOut(nil)
            panel.close()
            recordingControlPanel = nil
        }
        recordingHudState = nil
    }

    func dismissRecordingHuds() {
        rippleDismissTask?.cancel()
        rippleDismissTask = nil
        ripplePanel?.orderOut(nil)
        keystrokeDismissTask?.cancel()
        keystrokeDismissTask = nil
        keystrokePanel?.orderOut(nil)
        dismissRecordingFrameOverlays()
    }

    // MARK: - Floating Countdown HUD (3 → 2 → 1 with Esc Cancel)

    func showCountdownOverlay(
        seconds: Int,
        theme: UiThemeStyle,
        onComplete: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void = {}
    ) {
        dismissCountdownOverlay()
        let initial = CountdownState(seconds: seconds)
        guard initial.shouldShowOverlay else {
            onComplete()
            return
        }

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size: CGFloat = 176
        let rect = NSRect(
            x: visible.midX - size * 0.5,
            y: visible.midY - size * 0.5,
            width: size,
            height: size
        )

        let state = CountdownOverlayState(initial: initial)
        let panel = KeyableOverlayPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false

        let cancelAction: @MainActor () -> Void = { [weak self] in
            self?.dismissCountdownOverlay()
            onCancel()
        }

        panel.contentView = NSHostingView(
            rootView: CountdownOverlayView(state: state, onCancel: cancelAction)
                .captureTheme(theme)
        )
        countdownPanel = panel

        countdownKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if Int(event.keyCode) == kVK_Escape {
                cancelAction()
                return nil
            }
            return event
        }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        countdownTask = Task { @MainActor [weak self, weak state] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let state else { return }
                switch state.tick() {
                case .remaining:
                    continue
                case .complete:
                    self.dismissCountdownOverlay()
                    onComplete()
                    return
                case .cancelled:
                    self.dismissCountdownOverlay()
                    onCancel()
                    return
                }
            }
        }
    }

    func dismissCountdownOverlay() {
        countdownTask?.cancel()
        countdownTask = nil
        if let monitor = countdownKeyMonitor {
            NSEvent.removeMonitor(monitor)
            countdownKeyMonitor = nil
        }
        if let panel = countdownPanel {
            panel.orderOut(nil)
            panel.close()
            countdownPanel = nil
        }
    }

    // MARK: - Interactive Pixel Distance Ruler Overlay

    func showPixelRulerOverlay(
        theme: UiThemeStyle,
        onCopyColor: @escaping @MainActor (ColorFormats) -> Void,
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        dismissPixelRulerOverlay()
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            onDismiss()
            return
        }
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()

        let state = PixelRulerState(screenSize: screen.frame.size)
        let panel = KeyableOverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(screen.frame, display: true)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false

        let closeAction: @MainActor () -> Void = { [weak self] in
            self?.dismissPixelRulerOverlay()
            onDismiss()
        }

        panel.contentView = NSHostingView(
            rootView: PixelRulerOverlayView(state: state, onCopyColor: onCopyColor, onDismiss: closeAction)
                .captureTheme(theme)
        )
        rulerPanel = panel

        rulerKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak state] event in
            guard let state else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape:
                closeAction()
                return nil
            case kVK_Tab:
                state.colorFormat = state.colorFormat.next()
                return nil
            case kVK_ANSI_C:
                let colors = state.copyCurrentColor()
                onCopyColor(colors)
                return nil
            default:
                return event
            }
        }

        Task { @MainActor [weak self, weak state] in
            let snap = try? await CaptureEngine.captureDisplaySnapshot(displayID: displayID)
            if let snap, let buf = SnapshotPixelBuffer(cgImage: snap) {
                state?.snapshot = buf
                state?.refreshSample()
            }
            guard let panel = self?.rulerPanel else { return }
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func dismissPixelRulerOverlay() {
        if let monitor = rulerKeyMonitor {
            NSEvent.removeMonitor(monitor)
            rulerKeyMonitor = nil
        }
        if let panel = rulerPanel {
            panel.orderOut(nil)
            panel.close()
            rulerPanel = nil
        }
    }

    func sampleScreenColor(completion: @escaping @MainActor (ColorFormats?) -> Void) {
        let sampler = NSColorSampler()
        sampler.show { selected in
            guard let color = selected?.usingColorSpace(.sRGB) else {
                Task { @MainActor in completion(nil) }
                return
            }
            let formats = ColorSpaceConverter.convert(
                r: Double(color.redComponent),
                g: Double(color.greenComponent),
                b: Double(color.blueComponent)
            )
            Task { @MainActor in completion(formats) }
        }
    }

    private func inferMediaTag(from fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "PNG" : ext
    }

    private static func defaultCopyToPasteboard(fileURL: URL?, image: NSImage?, fallbackText: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let image {
            pb.writeObjects([image])
        } else if let fileURL {
            pb.writeObjects([fileURL as NSURL])
        } else {
            pb.setString(fallbackText, forType: .string)
        }
    }
}

// MARK: - Region Capture Overlay State & View (Crosshair Aim → Expand → Persistent Offset Loupe)

@Observable
@MainActor
private final class RegionOverlayState {
    let screenSize: CGSize
    let quartzOrigin: CGPoint
    let windows: [WindowDescriptor]
    let mode: RegionOverlayMode

    var machine: RegionSelectionMachine
    var snapshot: SnapshotPixelBuffer?
    var windowSnapEnabled: Bool = false
    var hoveredWindowID: Int?
    var hoveredWindowLabel: String?
    var colorFormat: ColorCopyFormat = .hex
    var sampledColors: ColorFormats = ColorSpaceConverter.convert(r: 0.11, g: 0.13, b: 0.18)
    var loupePatch: CGImage?
    var copiedBanner: String?

    var selection: CGRect? { machine.selection }
    var phase: RegionSelectionPhase { machine.phase }
    var cursorLocation: CGPoint { machine.cursorLocation }

    init(
        screenSize: CGSize,
        quartzOrigin: CGPoint,
        windows: [WindowDescriptor],
        mode: RegionOverlayMode = .interactive,
        initialCursor: CGPoint,
        initialRect: CGRect?,
        initialSnapshot: SnapshotPixelBuffer?
    ) {
        self.screenSize = screenSize
        self.quartzOrigin = quartzOrigin
        self.windows = windows
        self.mode = mode
        self.snapshot = initialSnapshot
        self.machine = RegionSelectionMachine(
            screenSize: screenSize,
            initialCursor: initialCursor,
            initialRect: initialRect
        )
        if mode == .instantWindow {
            self.windowSnapEnabled = true
            self.snapToWindow(at: initialCursor)
        }
        refreshLoupeSample()
    }

    func activeQuartzRect() -> CGRect? {
        guard let sel = machine.activeRect() else { return nil }
        return CGRect(
            x: (quartzOrigin.x + sel.origin.x).rounded(),
            y: (quartzOrigin.y + sel.origin.y).rounded(),
            width: max(1, sel.size.width.rounded()),
            height: max(1, sel.size.height.rounded())
        )
    }

    func immediateCompletionAction() -> RegionOverlayAction? {
        guard mode.autoCompletesOnDragEnd, let rect = activeQuartzRect() else { return nil }
        switch mode {
        case .instantRecord:
            return .record(rect: rect)
        case .instantWindow:
            if let wid = hoveredWindowID {
                return .window(windowID: wid, rect: rect)
            }
            return .capture(rect: rect)
        case .instantImage, .interactive:
            return .capture(rect: rect)
        }
    }

    func confirmAction() -> RegionOverlayAction? {
        guard let rect = activeQuartzRect() else { return nil }
        switch mode {
        case .instantRecord:
            return .record(rect: rect)
        case .instantWindow:
            if let wid = hoveredWindowID {
                return .window(windowID: wid, rect: rect)
            }
            return .capture(rect: rect)
        case .instantImage, .interactive:
            return .capture(rect: rect)
        }
    }

    func cursorQuartzPoint() -> CGPoint {
        CGPoint(
            x: (quartzOrigin.x + cursorLocation.x).rounded(),
            y: (quartzOrigin.y + cursorLocation.y).rounded()
        )
    }

    func toggleWindowSnap() {
        windowSnapEnabled.toggle()
        if windowSnapEnabled {
            snapToWindow(at: cursorLocation)
        } else {
            hoveredWindowID = nil
            hoveredWindowLabel = nil
            machine.clearSelection()
        }
    }

    func cycleColorFormat() {
        colorFormat = colorFormat.next()
    }

    func copyCurrentColorToPasteboard() -> (formatted: String, formats: ColorFormats) {
        let text = colorFormat.format(sampledColors)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedBanner = "Copied \(text)"
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            if self?.copiedBanner == "Copied \(text)" {
                self?.copiedBanner = nil
            }
        }
        return (text, sampledColors)
    }

    func onHover(at point: CGPoint) {
        machine.moveCursor(to: point)
        refreshLoupeSample()
        if windowSnapEnabled, case .dragging = machine.phase {
            return
        }
        if windowSnapEnabled {
            snapToWindow(at: machine.cursorLocation)
        }
    }

    func onDragChanged(start: CGPoint, current: CGPoint) {
        let wasSelected = machine.phase == .selected
        machine.dragChanged(start: start, current: current)
        refreshLoupeSample()
        if case .dragging = machine.phase, wasSelected || windowSnapEnabled {
            windowSnapEnabled = false
            hoveredWindowID = nil
            hoveredWindowLabel = nil
        }
    }

    func onDragEnded() {
        machine.dragEnded()
        refreshLoupeSample()
    }

    func refreshLoupeSample() {
        guard let snapshot, screenSize.width > 0, screenSize.height > 0 else { return }
        let nx = min(1, max(0, cursorLocation.x / screenSize.width))
        let ny = min(1, max(0, cursorLocation.y / screenSize.height))
        sampledColors = snapshot.sampleColor(normalizedX: nx, normalizedY: ny)
        loupePatch = snapshot.cropPatch(normalizedX: nx, normalizedY: ny)
    }

    private func snapToWindow(at localPoint: CGPoint) {
        let qx = quartzOrigin.x + localPoint.x
        let qy = quartzOrigin.y + localPoint.y
        let match = windows.first { win in
            let frame = CGRect(x: win.x, y: win.y, width: win.width, height: win.height)
            return frame.contains(CGPoint(x: qx, y: qy))
        }
        guard let match else {
            hoveredWindowID = nil
            hoveredWindowLabel = nil
            return
        }
        let localRect = CGRect(
            x: CGFloat(match.x) - quartzOrigin.x,
            y: CGFloat(match.y) - quartzOrigin.y,
            width: CGFloat(match.width),
            height: CGFloat(match.height)
        )
        machine.setSnappedSelection(localRect)
        hoveredWindowID = match.id
        hoveredWindowLabel = match.title.isEmpty ? match.ownerName : "\(match.ownerName) · \(match.title)"
    }
}

private struct RegionCaptureOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: RegionOverlayState
    let onAction: @MainActor (RegionOverlayAction) -> Void

    private static let loupeCardSize = CGSize(width: 166, height: 178)

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let sel = state.selection
            let qRect = state.activeQuartzRect()
            let isAiming = state.phase == .aiming
            let isDragging: Bool = {
                if case .dragging = state.phase { return true }
                return false
            }()

            ZStack(alignment: .topLeading) {
                // Live display backdrop when available so pixels inside the cutout & loupe stay sharp.
                if let snapshot = state.snapshot {
                    Image(decorative: snapshot.cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: size.width, height: size.height)
                }

                // Interactive crosshair / expanding region layer.
                Canvas { context, canvasSize in
                    if let sel {
                        // Dim outside the active selection rect (even-odd hole cutout).
                        var mask = Path()
                        mask.addRect(CGRect(origin: .zero, size: canvasSize))
                        mask.addRect(sel)
                        context.fill(mask, with: .color(Color.black.opacity(0.46)), style: FillStyle(eoFill: true))

                        // Full-span crosshair guidelines aligned to selection edges.
                        var guides = Path()
                        guides.move(to: CGPoint(x: sel.minX, y: 0))
                        guides.addLine(to: CGPoint(x: sel.minX, y: canvasSize.height))
                        guides.move(to: CGPoint(x: sel.maxX, y: 0))
                        guides.addLine(to: CGPoint(x: sel.maxX, y: canvasSize.height))
                        guides.move(to: CGPoint(x: 0, y: sel.minY))
                        guides.addLine(to: CGPoint(x: canvasSize.width, y: sel.minY))
                        guides.move(to: CGPoint(x: 0, y: sel.maxY))
                        guides.addLine(to: CGPoint(x: canvasSize.width, y: sel.maxY))
                        context.stroke(guides, with: .color(theme.accent.opacity(0.55)), lineWidth: 1)

                        // Crisp selection border.
                        context.stroke(Path(sel), with: .color(theme.accent), lineWidth: 1.5)

                        if isDragging {
                            // Crisp live crosshair accent at the expanding cursor corner.
                            drawTargetReticle(at: state.cursorLocation, in: &context, canvasSize: canvasSize, fullSpan: false)
                        } else {
                            // 8 white square resize handles when locked in .selected.
                            for handle in RegionResizeHandle.allCases {
                                let hp = RegionSelectionGeometry.handlePoint(for: handle, in: sel)
                                let handleRect = CGRect(x: hp.x - 3.5, y: hp.y - 3.5, width: 7, height: 7)
                                context.fill(Path(handleRect), with: .color(theme.textPrimary))
                                context.stroke(Path(handleRect), with: .color(theme.accent), lineWidth: 1)
                            }
                        }
                    } else {
                        // Aiming phase: light scrim + full-screen mouse-following crosshair with open center gap.
                        context.fill(Path(CGRect(origin: .zero, size: canvasSize)), with: .color(Color.black.opacity(0.24)))
                        drawTargetReticle(at: state.cursorLocation, in: &context, canvasSize: canvasSize, fullSpan: true)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            state.onDragChanged(start: value.startLocation, current: value.location)
                        }
                        .onEnded { _ in
                            state.onDragEnded()
                            if let immediate = state.immediateCompletionAction() {
                                onAction(immediate)
                            }
                        }
                )
                .onContinuousHover { phase in
                    if case .active(let pt) = phase {
                        state.onHover(at: pt)
                    }
                }

                // Top HUD Strip.
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Text("FerroCapture")
                            .font(theme.sansFont(12, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(
                            state.windowSnapEnabled
                                ? "Smart Window Snap Active"
                                : (isAiming ? state.mode.topHudSubtitle : "Region Selection Active")
                        )
                            .font(theme.sansFont(12))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Text(
                        state.windowSnapEnabled
                            ? "Space for Freeform · C Copy Color · Esc to Cancel"
                            : "Space Window · C Copy Color · Esc Cancel"
                    )
                    .font(theme.monoFont(11))
                    .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 16)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.84))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.borderSubtle.opacity(0.7)).frame(height: 1)
                }

                // Floating live coordinate & dimension badge above/below active selection rect.
                if let sel, let qRect {
                    dimensionBadge(qRect: qRect)
                        .position(badgePosition(for: sel, in: size))
                        .animation(nil, value: sel)
                        .allowsHitTesting(false)
                }

                // Persistent 8× Pixel Magnifier Loupe positioned strictly outside mouse clearance & selection.
                magnifierLoupe
                    .position(
                        RegionSelectionGeometry.loupeCenter(
                            cursor: state.cursorLocation,
                            selection: sel,
                            cardSize: Self.loupeCardSize,
                            screenSize: size,
                            mouseClearance: 34
                        )
                    )
                    .animation(nil, value: state.cursorLocation)
                    .allowsHitTesting(false)

                // Bottom floating strip: minimal aiming hint or full action bar once selected.
                VStack {
                    Spacer()
                    if state.phase == .selected, let qRect {
                        HStack(spacing: 6) {
                            overlayActionButton("Capture", isPrimary: true) {
                                onAction(.capture(rect: qRect))
                            }
                            overlayActionButton("Record") {
                                onAction(.record(rect: qRect))
                            }
                            overlayActionButton("GIF") {
                                onAction(.gif(rect: qRect))
                            }
                            overlayActionButton("Scrolling") {
                                onAction(.scrolling(rect: qRect))
                            }
                            overlayActionButton("OCR") {
                                onAction(.ocr(rect: qRect))
                            }
                            overlayActionButton("Pin") {
                                onAction(.pin(rect: qRect))
                            }
                            Rectangle()
                                .fill(theme.borderSubtle)
                                .frame(width: 1, height: 18)
                                .padding(.horizontal, 2)
                            overlayActionButton("Cancel") {
                                onAction(.cancel)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.96)))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                        .padding(.bottom, 22)
                        .onHover { hovering in
                            if hovering {
                                NSCursor.arrow.set()
                            } else {
                                NSCursor.crosshair.set()
                            }
                        }
                    } else if isAiming {
                        HStack(spacing: 10) {
                            Text(state.mode.aimingHintText)
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textSecondary)
                            overlayActionButton("Cancel") {
                                onAction(.cancel)
                            }
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.94)))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
                        .padding(.bottom, 22)
                        .onHover { hovering in
                            if hovering {
                                NSCursor.arrow.set()
                            } else {
                                NSCursor.crosshair.set()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea()
    }

    private func drawTargetReticle(
        at point: CGPoint,
        in context: inout GraphicsContext,
        canvasSize: CGSize,
        fullSpan: Bool
    ) {
        let gap: CGFloat = 6
        let arm: CGFloat = 18

        var contrastPath = Path()
        var accentPath = Path()

        let minX = fullSpan ? 0 : max(0, point.x - arm)
        let maxX = fullSpan ? canvasSize.width : min(canvasSize.width, point.x + arm)
        let minY = fullSpan ? 0 : max(0, point.y - arm)
        let maxY = fullSpan ? canvasSize.height : min(canvasSize.height, point.y + arm)

        // Horizontal arms leaving open gap around target pixel.
        if point.x - gap > minX {
            contrastPath.move(to: CGPoint(x: minX, y: point.y))
            contrastPath.addLine(to: CGPoint(x: point.x - gap, y: point.y))
            accentPath.move(to: CGPoint(x: minX, y: point.y))
            accentPath.addLine(to: CGPoint(x: point.x - gap, y: point.y))
        }
        if point.x + gap < maxX {
            contrastPath.move(to: CGPoint(x: point.x + gap, y: point.y))
            contrastPath.addLine(to: CGPoint(x: maxX, y: point.y))
            accentPath.move(to: CGPoint(x: point.x + gap, y: point.y))
            accentPath.addLine(to: CGPoint(x: maxX, y: point.y))
        }
        // Vertical arms leaving open gap around target pixel.
        if point.y - gap > minY {
            contrastPath.move(to: CGPoint(x: point.x, y: minY))
            contrastPath.addLine(to: CGPoint(x: point.x, y: point.y - gap))
            accentPath.move(to: CGPoint(x: point.x, y: minY))
            accentPath.addLine(to: CGPoint(x: point.x, y: point.y - gap))
        }
        if point.y + gap < maxY {
            contrastPath.move(to: CGPoint(x: point.x, y: point.y + gap))
            contrastPath.addLine(to: CGPoint(x: point.x, y: maxY))
            accentPath.move(to: CGPoint(x: point.x, y: point.y + gap))
            accentPath.addLine(to: CGPoint(x: point.x, y: maxY))
        }

        // Dark/white outer contrast backing so crosshair stays crisp over any background.
        context.stroke(contrastPath, with: .color(Color.black.opacity(0.65)), lineWidth: 2.5)
        context.stroke(accentPath, with: .color(theme.accent.opacity(0.95)), lineWidth: 1.0)

        // Small open target corner ticks framing the exact start pixel.
        let r: CGFloat = gap + 4
        let t: CGFloat = 4
        var ticks = Path()
        ticks.move(to: CGPoint(x: point.x - r, y: point.y - r + t))
        ticks.addLine(to: CGPoint(x: point.x - r, y: point.y - r))
        ticks.addLine(to: CGPoint(x: point.x - r + t, y: point.y - r))

        ticks.move(to: CGPoint(x: point.x + r - t, y: point.y - r))
        ticks.addLine(to: CGPoint(x: point.x + r, y: point.y - r))
        ticks.addLine(to: CGPoint(x: point.x + r, y: point.y - r + t))

        ticks.move(to: CGPoint(x: point.x + r, y: point.y + r - t))
        ticks.addLine(to: CGPoint(x: point.x + r, y: point.y + r))
        ticks.addLine(to: CGPoint(x: point.x + r - t, y: point.y + r))

        ticks.move(to: CGPoint(x: point.x - r + t, y: point.y + r))
        ticks.addLine(to: CGPoint(x: point.x - r, y: point.y + r))
        ticks.addLine(to: CGPoint(x: point.x - r, y: point.y + r - t))

        context.stroke(ticks, with: .color(Color.white.opacity(0.9)), lineWidth: 1)
    }

    private func dimensionBadge(qRect: CGRect) -> some View {
        let ratio = qRect.height > 0 ? String(format: "%.1f:1", qRect.width / qRect.height) : "1.0:1"
        let modeTag = state.windowSnapEnabled ? (state.hoveredWindowLabel ?? "Window Snap") : "Smart Snap"
        return Text("x: \(Int(qRect.origin.x)), y: \(Int(qRect.origin.y))  ·  \(Int(qRect.width)) × \(Int(qRect.height))  ·  \(ratio)  ·  \(modeTag)")
            .font(theme.monoFont(11))
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
    }

    private var magnifierLoupe: some View {
        let loupeW: CGFloat = 156
        let previewH: CGFloat = 96
        let activeValue = state.colorFormat.format(state.sampledColors)
        let swatchColor = Color(ferroHex: state.sampledColors.hex)
        let qPt = state.cursorQuartzPoint()

        return VStack(alignment: .leading, spacing: 5) {
            ZStack {
                if let patch = state.loupePatch {
                    Image(decorative: patch, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: loupeW, height: previewH)
                } else {
                    theme.elevated.frame(width: loupeW, height: previewH)
                }

                // Subtle pixel grid + red center crosshair bands.
                Canvas { context, sz in
                    let cols = 19
                    let rows = 13
                    let cellW = sz.width / CGFloat(cols)
                    let cellH = sz.height / CGFloat(rows)
                    var grid = Path()
                    for c in 1..<cols {
                        let x = CGFloat(c) * cellW
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: sz.height))
                    }
                    for r in 1..<rows {
                        let y = CGFloat(r) * cellH
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: sz.width, y: y))
                    }
                    context.stroke(grid, with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)

                    let midCol = cols / 2
                    let midRow = rows / 2
                    let hBand = CGRect(x: 0, y: CGFloat(midRow) * cellH, width: sz.width, height: cellH)
                    let vBand = CGRect(x: CGFloat(midCol) * cellW, y: 0, width: cellW, height: sz.height)
                    context.fill(Path(hBand), with: .color(theme.accent.opacity(0.32)))
                    context.fill(Path(vBand), with: .color(theme.accent.opacity(0.32)))

                    let centerPixel = CGRect(
                        x: CGFloat(midCol) * cellW,
                        y: CGFloat(midRow) * cellH,
                        width: cellW,
                        height: cellH
                    )
                    context.stroke(Path(centerPixel), with: .color(theme.textPrimary), lineWidth: 1.5)
                }
                .frame(width: loupeW, height: previewH)
            }
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("x:\(Int(qPt.x)) y:\(Int(qPt.y))")
                        .font(theme.monoFont(10))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("8×")
                        .font(theme.monoFont(10))
                        .foregroundStyle(theme.textMuted)
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: theme.radiusXs)
                        .fill(swatchColor)
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusXs).strokeBorder(theme.textPrimary.opacity(0.6), lineWidth: 0.8))
                        .frame(width: 9, height: 9)
                    Text(state.sampledColors.hex)
                        .font(theme.monoFont(10.5))
                        .foregroundStyle(theme.textPrimary)
                }
                Text(state.colorFormat == .oklch ? state.sampledColors.oklch : state.sampledColors.rgb)
                    .font(theme.monoFont(10))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                Text(state.copiedBanner ?? "C copy \(state.colorFormat.rawValue) · Tab cycle")
                    .font(theme.monoFont(9.5))
                    .foregroundStyle(state.copiedBanner != nil ? theme.success : theme.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
        .padding(5)
        .frame(width: Self.loupeCardSize.width, height: Self.loupeCardSize.height)
        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        .accessibilityLabel("Pixel loupe \(activeValue) at \(Int(qPt.x)), \(Int(qPt.y))")
    }

    private func overlayActionButton(_ title: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.sansFont(12, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? theme.accentFg : theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(isPrimary ? theme.accent : theme.elevated))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.buttonRadius)
                        .strokeBorder(isPrimary ? theme.accent : theme.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func badgePosition(for sel: CGRect, in size: CGSize) -> CGPoint {
        let halfW: CGFloat = 155
        let x = min(size.width - halfW - 12, max(halfW + 12, sel.minX + halfW))
        let y: CGFloat = sel.minY > 64 ? sel.minY - 18 : min(size.height - 84, sel.maxY + 18)
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Pin-to-Screen Overlay Content

private struct PinOverlayContentView: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    let ocrText: String
    let pinnedImage: NSImage?
    let onClose: () -> Void
    let onOpacity: (CGFloat) -> Void
    let onGhost: (Bool) -> Void

    @State private var opacity: Double = 0.96
    @State private var ghostMode: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FerroStatusLabel(text: "Pinned · OCR Active", color: theme.accent)
                Spacer()
                Text("\(Int(opacity * 100))%").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                Button("Close", action: onClose)
                    .buttonStyle(.plain)
                    .font(theme.sansFont(11.5))
                    .foregroundStyle(theme.textSecondary)
            }
            if let pinnedImage {
                Image(nsImage: pinnedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
            }
            ScrollView {
                Text(ocrText.isEmpty ? "No OCR text detected on this pin." : ocrText)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
            HStack(spacing: 12) {
                FerroSlider(value: $opacity, in: 0.35...1.0)
                    .onChange(of: opacity) { _, newVal in onOpacity(CGFloat(newVal)) }
                Button(ghostMode ? "Ghost On" : "Ghost") {
                    ghostMode.toggle()
                    onGhost(ghostMode)
                }
                .buttonStyle(.plain)
                .font(theme.sansFont(11.5))
                .foregroundStyle(ghostMode ? theme.accentText : theme.textSecondary)
            }
        }
        .padding(12)
        .background(theme.surface)
    }
}

// MARK: - Quick-Access Floating Shelf (Matches `01-hud-and-overlays.png`)

private struct QuickShelfView: View {
    @Environment(\.uiTheme) private var theme
    let fileURL: URL?
    let thumbnail: NSImage?
    let fileName: String
    let mediaTag: String
    let subtitle: String
    let providers: [StorageProviderDescriptor]
    let onCopy: () -> Void
    let onPin: () -> Void
    let onAnnotate: () -> Void
    let onOpenVault: (() -> Void)?
    let onAsk: (() -> Void)?
    let onOrganize: (() -> Void)?
    let onUpload: ((StorageProviderId) -> Void)?
    let onHoverChanged: (Bool) -> Void
    let onPopoverChanged: (Bool) -> Void
    let onDismiss: () -> Void

    @State private var showUploadMenu: Bool = false
    @State private var copiedFeedback: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Strictly bounded preview card so huge/wide images can never push controls off-panel.
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: QuickShelfPolicy.previewSize.width, height: QuickShelfPolicy.previewSize.height)
                    .background(theme.canvas)
                    .overlay {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .scaledToFit()
                                .frame(
                                    maxWidth: QuickShelfPolicy.previewSize.width,
                                    maxHeight: QuickShelfPolicy.previewSize.height
                                )
                        } else {
                            fallbackThumbnail
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                HStack(spacing: 6) {
                    FerroCategoryTag(label: mediaTag)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.elevated.opacity(0.92)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Quick Shelf")
                }
                .padding(8)
            }
            .frame(width: QuickShelfPolicy.previewSize.width, height: QuickShelfPolicy.previewSize.height)
            .clipped()
            .onDrag { makeDragProvider() }

            // Metadata row: filename + drag/size hint.
            HStack(spacing: 8) {
                Text(fileName)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text(subtitle)
                    .font(theme.sansFont(11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            HStack(spacing: 6) {
                shelfButton(copiedFeedback ? "Copied" : "Copy") {
                    onCopy()
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1200))
                        copiedFeedback = false
                    }
                }
                shelfButton("Edit", action: onAnnotate)
                if let onAsk { shelfButton("Ask AI") { onDismiss(); onAsk() } }
                shelfButton("More ▾") {
                    showUploadMenu.toggle()
                }
                .popover(isPresented: $showUploadMenu, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let onOpenVault {
                            Button("Open in Vault") { onDismiss(); onOpenVault() }
                        }
                        if let onOrganize {
                            Button("Add to session…") { onDismiss(); onOrganize() }
                        }
                        if thumbnail != nil { Button("Float on screen", action: onPin) }
                        if !providers.isEmpty {
                            FerroDivider()
                            Text("Upload original").font(theme.sansFont(10)).foregroundStyle(theme.textMuted)
                        }
                        ForEach(providers) { provider in
                            Button {
                                showUploadMenu = false
                                onUpload?(provider.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(provider.displayName)
                                        .font(theme.sansFont(12))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer(minLength: 10)
                                    Text(provider.code)
                                        .font(theme.monoFont(10))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .frame(minWidth: 180, minHeight: 26, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .background(theme.surface)
                }
            }
        }
        .padding(12)
        .frame(
            width: QuickShelfPolicy.panelSize.width,
            height: QuickShelfPolicy.panelSize.height,
            alignment: .topLeading
        )
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
        .onChange(of: showUploadMenu) { _, open in
            onPopoverChanged(open)
        }
    }

    private var fallbackThumbnail: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                Text("FerroCapture")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
            }
            Spacer(minLength: 4)
            Text("Capture ready in Local Vault")
                .font(theme.sansFont(12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text("Drag preview to share or annotate")
                .font(theme.monoFont(10.5))
                .foregroundStyle(theme.textSecondary)
            RoundedRectangle(cornerRadius: theme.radiusXs)
                .fill(theme.accent)
                .frame(width: 118, height: 3.5)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func shelfButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.sansFont(12, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.elevated))
                .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius).strokeBorder(theme.borderSubtle, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func makeDragProvider() -> NSItemProvider {
        if let fileURL {
            if let provider = NSItemProvider(contentsOf: fileURL) {
                return provider
            }
            let fallback = NSItemProvider()
            fallback.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
                completion(fileURL, true, nil)
                return nil
            }
            return fallback
        }
        if let thumbnail {
            return NSItemProvider(object: thumbnail)
        }
        return NSItemProvider(object: fileName as NSString)
    }
}

// MARK: - Scrolling Capture Floating HUD

@Observable
@MainActor
private final class ScrollingHudState {
    var regionLabel: String
    var frameCount: Int
    var statusText: String
    var isAutoScrolling: Bool
    var isBusy: Bool

    init(regionLabel: String, frameCount: Int, statusText: String, isAutoScrolling: Bool, isBusy: Bool) {
        self.regionLabel = regionLabel
        self.frameCount = frameCount
        self.statusText = statusText
        self.isAutoScrolling = isAutoScrolling
        self.isBusy = isBusy
    }
}

private struct ScrollingCaptureHudView: View {
    @Environment(\.uiTheme) private var theme
    let state: ScrollingHudState
    let onAction: @MainActor (ScrollingHudAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(state.isAutoScrolling ? theme.accent : theme.success)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text("Scrolling · \(state.frameCount) \(state.frameCount == 1 ? "frame" : "frames")")
                    .font(theme.sansFont(12, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Text(state.statusText)
                    .font(theme.monoFont(10))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            .frame(minWidth: 128, alignment: .leading)

            Spacer(minLength: 4)

            hudButton("Capture Frame", isPrimary: false, isActive: false) {
                onAction(.captureFrame)
            }
            .disabled(state.isBusy)

            hudButton(state.isAutoScrolling ? "Stop Auto" : "Auto-Scroll", isPrimary: false, isActive: state.isAutoScrolling) {
                onAction(.toggleAutoScroll(enabled: !state.isAutoScrolling))
            }

            hudButton("Finish & Stitch", isPrimary: true, isActive: false) {
                onAction(.finishAndStitch)
            }
            .disabled(state.isBusy || state.frameCount == 0)
            .opacity(state.frameCount == 0 ? 0.55 : 1.0)

            hudButton("Cancel", isPrimary: false, isActive: false) {
                onAction(.cancel)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }

    private func hudButton(_ title: String, isPrimary: Bool, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.sansFont(11.5, weight: isPrimary || isActive ? .semibold : .medium))
                .foregroundStyle(isPrimary ? theme.accentFg : theme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: theme.buttonRadius)
                        .fill(isPrimary ? theme.accent : (isActive ? theme.accentSoft : theme.elevated))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.buttonRadius)
                        .strokeBorder(isPrimary || isActive ? theme.accent : theme.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Webcam Bubble Preview Host View (Corner Snap on Drag End)

private final class WebcamBubbleHostView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let isCircle: Bool
    private let snapSeconds: Double

    init(frame frameRect: NSRect, isCircle: Bool, session: AVCaptureSession, theme: UiThemeStyle) {
        self.isCircle = isCircle
        snapSeconds = theme.mediumSeconds
        self.previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.borderWidth = 2
        layer?.borderColor = NSColor(theme.borderStrong).cgColor
        layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.1, blue: 0.14, alpha: 1).cgColor
        previewLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(previewLayer)
        updateCornerMask()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
        updateCornerMask()
    }

    private func updateCornerMask() {
        layer?.cornerRadius = isCircle ? min(bounds.width, bounds.height) * 0.5 : 14
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let frame = window.frame
        let pad: CGFloat = 24
        let targetX: CGFloat = frame.midX < visible.midX ? (visible.minX + pad) : (visible.maxX - frame.width - pad)
        let targetY: CGFloat = frame.midY < visible.midY ? (visible.minY + pad) : (visible.maxY - frame.height - pad)
        let snapped = NSRect(origin: NSPoint(x: targetX, y: targetY), size: frame.size)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = snapSeconds
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(snapped, display: true)
        }
    }
}

// MARK: - Presenter Draw & Laser Pointer Overlay

@Observable
@MainActor
private final class PresenterOverlayState {
    struct LaserPoint {
        let point: CGPoint
        let timestamp: Date
    }

    var isLaserMode: Bool = true
    var laserPoints: [LaserPoint] = []
    var inkStrokes: [[CGPoint]] = []
    var currentStroke: [CGPoint] = []

    func addLaserPoint(_ point: CGPoint) {
        laserPoints.append(LaserPoint(point: point, timestamp: Date()))
        if laserPoints.count > 120 {
            laserPoints.removeFirst(laserPoints.count - 120)
        }
    }

    func pruneExpiredLaserPoints() {
        guard !laserPoints.isEmpty else { return }
        let cutoff = Date().addingTimeInterval(-0.65)
        laserPoints.removeAll { $0.timestamp < cutoff }
    }

    func clearAll() {
        laserPoints.removeAll()
        inkStrokes.removeAll()
        currentStroke.removeAll()
    }
}

private struct PresenterOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: PresenterOverlayState
    let onDismiss: @MainActor () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { context, _ in
                // Persistent freehand ink strokes
                for stroke in state.inkStrokes where stroke.count > 1 {
                    var path = Path()
                    path.move(to: stroke[0])
                    for pt in stroke.dropFirst() { path.addLine(to: pt) }
                    context.stroke(path, with: .color(theme.accent), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }
                if state.currentStroke.count > 1 {
                    var path = Path()
                    path.move(to: state.currentStroke[0])
                    for pt in state.currentStroke.dropFirst() { path.addLine(to: pt) }
                    context.stroke(path, with: .color(theme.accent), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }

                // Fading crimson laser trail
                let now = Date()
                if state.laserPoints.count > 1 {
                    for i in 1..<state.laserPoints.count {
                        let p0 = state.laserPoints[i - 1]
                        let p1 = state.laserPoints[i]
                        let age = now.timeIntervalSince(p1.timestamp)
                        let alpha = max(0, min(1, 1.0 - age / 0.65))
                        guard alpha > 0.02 else { continue }
                        var seg = Path()
                        seg.move(to: p0.point)
                        seg.addLine(to: p1.point)
                        context.stroke(seg, with: .color(theme.accent.opacity(alpha)), style: StrokeStyle(lineWidth: 2.0 + 4.5 * alpha, lineCap: .round))
                    }
                }
                if let head = state.laserPoints.last {
                    let dotRect = CGRect(x: head.point.x - 6, y: head.point.y - 6, width: 12, height: 12)
                    context.fill(Path(ellipseIn: dotRect), with: .color(theme.accent))
                    context.stroke(Path(ellipseIn: dotRect), with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if state.isLaserMode, case .active(let pt) = phase {
                    state.addLaserPoint(pt)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if state.isLaserMode {
                            state.addLaserPoint(value.location)
                        } else {
                            state.currentStroke.append(value.location)
                        }
                    }
                    .onEnded { _ in
                        if !state.isLaserMode && state.currentStroke.count > 1 {
                            state.inkStrokes.append(state.currentStroke)
                        }
                        state.currentStroke.removeAll()
                    }
            )

            // Minimal floating pill toolbar
            HStack(spacing: 6) {
                presenterBtn("Laser (L)", active: state.isLaserMode) { state.isLaserMode = true }
                presenterBtn("Draw (D)", active: !state.isLaserMode) { state.isLaserMode = false }
                presenterBtn("Clear (C)", active: false) { state.clearAll() }
                Rectangle().fill(theme.borderSubtle).frame(width: 1, height: 18)
                presenterBtn("Done (Esc)", active: false, action: onDismiss)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            .padding(.top, 20)
        }
        .ignoresSafeArea()
    }

    private func presenterBtn(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.sansFont(11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(active ? theme.accentSoft : theme.elevated))
                .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius).strokeBorder(active ? theme.accent : theme.borderSubtle, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Click Ripple & Keystroke HUD Views

private struct ClickRippleView: View {
    @Environment(\.uiTheme) private var theme
    let id: UUID
    @State private var expanded: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(theme.accent.opacity(expanded ? 0.0 : 0.92), lineWidth: expanded ? 1.5 : 3.5)
                .frame(width: expanded ? 72 : 16, height: expanded ? 72 : 16)
            Circle()
                .fill(theme.accent.opacity(expanded ? 0.0 : 0.25))
                .frame(width: expanded ? 56 : 12, height: expanded ? 56 : 12)
        }
        .frame(width: 84, height: 84)
        .onAppear {
            // Without motion, the ring stays still until its panel closes.
            guard let animation = theme.slowAnimation else { return }
            withAnimation(animation) {
                expanded = true
            }
        }
    }
}

private struct KeystrokeHudView: View {
    @Environment(\.uiTheme) private var theme
    let keys: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.split(separator: " ").enumerated()), id: \.offset) { _, token in
                Text(String(token))
                    .font(theme.monoFont(14))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.42), radius: 12, y: 4)
    }
}

// MARK: - Floating Countdown HUD State & View

@Observable
@MainActor
private final class CountdownOverlayState {
    var model: CountdownState

    init(initial: CountdownState) {
        self.model = initial
    }

    func tick() -> CountdownTickOutcome {
        model.tick()
    }
}

private struct CountdownOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: CountdownOverlayState
    let onCancel: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(theme.borderSubtle, lineWidth: 3.5)
                    .frame(width: 104, height: 104)

                Circle()
                    .trim(from: 0, to: state.model.progress)
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 104, height: 104)
                    .animation(theme.mediumAnimation, value: state.model.remainingSeconds)

                Text(state.model.displayLabel)
                    .font(theme.sansFont(56, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.textPrimary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(theme.fastAnimation, value: state.model.remainingSeconds)
            }

            Button(action: onCancel) {
                Text("Esc to cancel")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel countdown")
        }
        .frame(width: 176, height: 176)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
    }
}

// MARK: - Interactive Pixel Distance Ruler

@Observable
@MainActor
private final class PixelRulerState {
    let screenSize: CGSize
    var snapshot: SnapshotPixelBuffer?
    var cursorLocation: CGPoint
    var startPoint: CGPoint?
    var endPoint: CGPoint?
    var colorFormat: ColorCopyFormat = .hex
    var sampledColors: ColorFormats = ColorSpaceConverter.convert(r: 0.11, g: 0.13, b: 0.18)
    var copiedNotice: String?

    init(screenSize: CGSize) {
        self.screenSize = screenSize
        self.cursorLocation = CGPoint(x: screenSize.width * 0.5, y: screenSize.height * 0.5)
    }

    func refreshSample() {
        guard let snapshot, screenSize.width > 0, screenSize.height > 0 else { return }
        let nx = min(1, max(0, cursorLocation.x / screenSize.width))
        let ny = min(1, max(0, cursorLocation.y / screenSize.height))
        sampledColors = snapshot.sampleColor(normalizedX: nx, normalizedY: ny)
    }

    func copyCurrentColor() -> ColorFormats {
        let formatted = colorFormat.format(sampledColors)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(formatted, forType: .string)
        copiedNotice = "Copied \(formatted)"
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            if self?.copiedNotice == "Copied \(formatted)" {
                self?.copiedNotice = nil
            }
        }
        return sampledColors
    }
}

private struct PixelRulerOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: PixelRulerState
    let onCopyColor: @MainActor (ColorFormats) -> Void
    let onDismiss: @MainActor () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.08)

            Canvas { context, size in
                // Crosshair at cursor
                let c = state.cursorLocation
                var cross = Path()
                cross.move(to: CGPoint(x: c.x, y: 0))
                cross.addLine(to: CGPoint(x: c.x, y: size.height))
                cross.move(to: CGPoint(x: 0, y: c.y))
                cross.addLine(to: CGPoint(x: size.width, y: c.y))
                context.stroke(cross, with: .color(theme.accent.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                if let p0 = state.startPoint, let p1 = state.endPoint {
                    // Right-angle legs (Δx / Δy)
                    let corner = CGPoint(x: p1.x, y: p0.y)
                    var legs = Path()
                    legs.move(to: p0)
                    legs.addLine(to: corner)
                    legs.addLine(to: p1)
                    context.stroke(legs, with: .color(theme.textSecondary.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                    // Direct Euclidean vector line
                    var line = Path()
                    line.move(to: p0)
                    line.addLine(to: p1)
                    context.stroke(line, with: .color(theme.accent), lineWidth: 2.0)

                    for pt in [p0, p1] {
                        let dot = CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: dot), with: .color(theme.textPrimary))
                        context.stroke(Path(ellipseIn: dot), with: .color(theme.accent), lineWidth: 1.5)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let pt) = phase {
                    state.cursorLocation = pt
                    state.refreshSample()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        state.startPoint = value.startLocation
                        state.endPoint = value.location
                        state.cursorLocation = value.location
                        state.refreshSample()
                    }
            )

            // Top readout pill
            HStack(spacing: 12) {
                if let p0 = state.startPoint, let p1 = state.endPoint {
                    let dx = abs(p1.x - p0.x)
                    let dy = abs(p1.y - p0.y)
                    let dist = hypot(dx, dy)
                    Text(String(format: "Δx: %.0f px  ·  Δy: %.0f px  ·  dist: %.1f px", dx, dy, dist))
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textPrimary)
                } else {
                    Text("Drag between two points to measure pixels")
                        .font(theme.sansFont(12, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                }

                Rectangle().fill(theme.borderSubtle).frame(width: 1, height: 16)

                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: theme.radiusXs)
                        .fill(Color(ferroHex: state.sampledColors.hex))
                        .frame(width: 10, height: 10)
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusXs).strokeBorder(theme.textPrimary.opacity(0.6), lineWidth: 0.8))
                    Text(state.copiedNotice ?? "\(state.colorFormat.format(state.sampledColors))  ·  C copy  ·  Tab cycle")
                        .font(theme.monoFont(11))
                        .foregroundStyle(state.copiedNotice != nil ? theme.success : theme.textSecondary)
                }

                Button("Copy") {
                    onCopyColor(state.copyCurrentColor())
                }
                .buttonStyle(.plain)
                .font(theme.sansFont(11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.elevated))

                Button("Done (Esc)", action: onDismiss)
                    .buttonStyle(.plain)
                    .font(theme.sansFont(11.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            .padding(.top, 20)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Live Recording Frame Border & Floating Control Bar

@Observable
@MainActor
private final class RecordingHudState {
    var elapsedSec: Double = 0
    var isPaused: Bool = false
    var dimensionLabel: String

    init(dimensionLabel: String) {
        self.dimensionLabel = dimensionLabel
    }
}

private struct RecordingFrameOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: RecordingHudState

    var body: some View {
        let strokeColor = state.isPaused ? theme.warning : theme.accent
        let cornerLen: CGFloat = 18
        let lineWidth: CGFloat = 2.5

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Rectangle()
                    .strokeBorder(
                        strokeColor.opacity(state.isPaused ? 0.85 : 0.92),
                        style: StrokeStyle(
                            lineWidth: lineWidth,
                            dash: state.isPaused ? [8, 6] : []
                        )
                    )

                // Viewfinder corner brackets reinforcing the exact capture frame
                Path { p in
                    let inset = lineWidth / 2
                    // Top-left
                    p.move(to: CGPoint(x: inset, y: inset + cornerLen))
                    p.addLine(to: CGPoint(x: inset, y: inset))
                    p.addLine(to: CGPoint(x: inset + cornerLen, y: inset))
                    // Top-right
                    p.move(to: CGPoint(x: w - inset - cornerLen, y: inset))
                    p.addLine(to: CGPoint(x: w - inset, y: inset))
                    p.addLine(to: CGPoint(x: w - inset, y: inset + cornerLen))
                    // Bottom-left
                    p.move(to: CGPoint(x: inset, y: h - inset - cornerLen))
                    p.addLine(to: CGPoint(x: inset, y: h - inset))
                    p.addLine(to: CGPoint(x: inset + cornerLen, y: h - inset))
                    // Bottom-right
                    p.move(to: CGPoint(x: w - inset - cornerLen, y: h - inset))
                    p.addLine(to: CGPoint(x: w - inset, y: h - inset))
                    p.addLine(to: CGPoint(x: w - inset, y: h - inset - cornerLen))
                }
                .stroke(strokeColor, style: StrokeStyle(lineWidth: 4, lineCap: .square))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

private struct RecordingControlBarView: View {
    @Environment(\.uiTheme) private var theme
    let state: RecordingHudState
    let onTogglePause: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted)
                .help("Drag to reposition")

            Circle()
                .fill(state.isPaused ? theme.warning : theme.accent)
                .frame(width: 8, height: 8)

            Text(RecordingFrameGeometry.formatElapsed(state.elapsedSec))
                .font(theme.monoFont(12))
                .fontWeight(.semibold)
                .foregroundStyle(theme.textPrimary)
                .monospacedDigit()
                .fixedSize()

            Text(state.isPaused ? "Paused" : state.dimensionLabel)
                .font(theme.sansFont(11))
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Button(action: onTogglePause) {
                Text(state.isPaused ? "Resume" : "Pause")
                    .font(theme.sansFont(11.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.elevated))
                    .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius).strokeBorder(theme.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("recording_hud.pause")

            Button(action: onStop) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: min(1.5, theme.radiusSm))
                        .fill(theme.accentFg)
                        .frame(width: 7, height: 7)
                    Text("Stop")
                        .font(theme.sansFont(11.5, weight: .semibold))
                        .foregroundStyle(theme.accentFg)
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.accent))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("recording_hud.stop")
        }
        .padding(.horizontal, 12)
        .frame(width: 316, height: 40)
        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderStrong, lineWidth: 1))
    }
}
