import AppKit
import Carbon
import FerroCaptureKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Typed Overlay Contracts

/// Typed action emitted by the interactive full-screen Region Capture overlay.
public enum RegionOverlayAction: Sendable, Equatable {
    case capture(rect: CGRect)
    case record(rect: CGRect)
    case gif(rect: CGRect)
    case scrolling(rect: CGRect)
    case ocr(rect: CGRect)
    case pin(rect: CGRect)
    case colorCopied(formatted: String, formats: ColorFormats)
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
        let cx = min(pixelWidth - 1, max(0, Int((normalizedX * CGFloat(pixelWidth)).rounded(.down))))
        let cy = min(pixelHeight - 1, max(0, Int((normalizedY * CGFloat(pixelHeight)).rounded(.down))))
        let originX = min(max(0, cx - cols / 2), max(0, pixelWidth - cols))
        let originY = min(max(0, cy - rows / 2), max(0, pixelHeight - rows))
        let cropRect = CGRect(
            x: originX,
            y: originY,
            width: min(cols, pixelWidth - originX),
            height: min(rows, pixelHeight - originY)
        )
        return cgImage.cropping(to: cropRect)
    }
}

// MARK: - Overlay Window Manager

/// Manages the interactive Region Capture overlay, always-on-top Pin-to-Screen windows,
/// and the live post-capture Quick-Access Floating Shelf.
@MainActor
final class OverlayWindowManager {
    private var pinPanels: [NSPanel] = []
    private var shelfPanel: NSPanel?
    private var regionPanel: NSPanel?
    private var regionKeyMonitor: Any?

    var isRegionOverlayVisible: Bool {
        regionPanel?.isVisible == true
    }

    var activePinCount: Int {
        pinPanels.filter(\.isVisible).count
    }

    // MARK: - Interactive Full-Screen Region Capture Overlay

    func showRegionCaptureOverlay(
        theme: UiThemeStyle,
        initialRect: CGRect? = nil,
        screenSnapshot: CGImage? = nil,
        onAction: @escaping @MainActor (RegionOverlayAction) -> Void
    ) {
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

        let state = RegionOverlayState(
            screenSize: screen.frame.size,
            quartzOrigin: quartzBounds.origin,
            windows: windows,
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
                .environment(\.uiTheme, theme)
        )
        regionPanel = panel

        installRegionKeyMonitor(state: state, onAction: emit)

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
        if let monitor = regionKeyMonitor {
            NSEvent.removeMonitor(monitor)
            regionKeyMonitor = nil
        }
        if let panel = regionPanel {
            panel.orderOut(nil)
            panel.close()
            regionPanel = nil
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
                let rect = state.activeQuartzRect()
                if rect.width >= 4 && rect.height >= 4 {
                    onAction(.capture(rect: rect))
                } else {
                    onAction(.cancel)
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
            ).environment(\.uiTheme, theme)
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
        theme: UiThemeStyle,
        onCopy: (() -> Void)? = nil,
        onPin: @escaping () -> Void,
        onAnnotate: @escaping () -> Void,
        onUpload: ((StorageProviderId) -> Void)? = nil
    ) {
        let resolvedImage = thumbnail ?? fileURL.flatMap { NSImage(contentsOf: $0) }
        let resolvedTag = mediaTag ?? inferMediaTag(from: fileName)
        let resolvedProviders = providers.isEmpty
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

        let screenOrigin = NSScreen.main?.visibleFrame.origin ?? NSPoint(x: 24, y: 48)
        let panelWidth: CGFloat = 336
        let panelHeight: CGFloat = 224
        let panel = shelfPanel ?? {
            let p = NSPanel(
                contentRect: NSRect(
                    x: screenOrigin.x + 24,
                    y: screenOrigin.y + 24,
                    width: panelWidth,
                    height: panelHeight
                ),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            shelfPanel = p
            return p
        }()
        panel.setContentSize(NSSize(width: panelWidth, height: panelHeight))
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
                onPin: onPin,
                onAnnotate: onAnnotate,
                onUpload: onUpload,
                onDismiss: { [weak panel] in panel?.orderOut(nil) }
            ).environment(\.uiTheme, theme)
        )
        panel.orderFront(nil)
    }

    func dismissQuickShelf() {
        shelfPanel?.orderOut(nil)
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

// MARK: - Region Capture Overlay State & View (Matches `02-region-capture.png`)

@Observable
@MainActor
private final class RegionOverlayState {
    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    let screenSize: CGSize
    let quartzOrigin: CGPoint
    let windows: [WindowDescriptor]

    var snapshot: SnapshotPixelBuffer?
    var selection: CGRect
    var cursorLocation: CGPoint
    var windowSnapEnabled: Bool = false
    var hoveredWindowLabel: String?
    var colorFormat: ColorCopyFormat = .hex
    var sampledColors: ColorFormats = ColorSpaceConverter.convert(r: 0.11, g: 0.13, b: 0.18)
    var loupePatch: CGImage?
    var copiedBanner: String?

    private var dragMode: DragMode?
    private var dragStartPoint: CGPoint = .zero
    private var dragStartRect: CGRect = .zero

    private enum DragMode {
        case drawNew
        case move
        case resize(Handle)
    }

    init(
        screenSize: CGSize,
        quartzOrigin: CGPoint,
        windows: [WindowDescriptor],
        initialRect: CGRect?,
        initialSnapshot: SnapshotPixelBuffer?
    ) {
        self.screenSize = screenSize
        self.quartzOrigin = quartzOrigin
        self.windows = windows
        self.snapshot = initialSnapshot

        let resolvedSelection: CGRect
        if let initialRect {
            resolvedSelection = initialRect.standardized
        } else {
            let w = min(920, screenSize.width * 0.64)
            let h = min(540, screenSize.height * 0.62)
            resolvedSelection = CGRect(
                x: ((screenSize.width - w) * 0.5).rounded(),
                y: ((screenSize.height - h) * 0.44).rounded(),
                width: w.rounded(),
                height: h.rounded()
            )
        }
        self.selection = resolvedSelection
        self.cursorLocation = CGPoint(x: resolvedSelection.maxX + 20, y: resolvedSelection.maxY - 20)
        refreshLoupeSample()
    }

    func activeQuartzRect() -> CGRect {
        let std = selection.standardized
        return CGRect(
            x: (quartzOrigin.x + std.origin.x).rounded(),
            y: (quartzOrigin.y + std.origin.y).rounded(),
            width: max(1, std.size.width.rounded()),
            height: max(1, std.size.height.rounded())
        )
    }

    func toggleWindowSnap() {
        windowSnapEnabled.toggle()
        if windowSnapEnabled {
            snapToWindow(at: cursorLocation)
        } else {
            hoveredWindowLabel = nil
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
        cursorLocation = clampToScreen(point)
        refreshLoupeSample()
        if windowSnapEnabled && dragMode == nil {
            snapToWindow(at: cursorLocation)
        }
    }

    func onDragChanged(start: CGPoint, current: CGPoint) {
        let clamped = clampToScreen(current)
        cursorLocation = clamped
        refreshLoupeSample()

        if dragMode == nil {
            dragStartPoint = clampToScreen(start)
            dragStartRect = selection
            if let handle = hitHandle(at: dragStartPoint) {
                dragMode = .resize(handle)
            } else if selection.contains(dragStartPoint) {
                dragMode = .move
            } else {
                dragMode = .drawNew
            }
        }

        let dx = clamped.x - dragStartPoint.x
        let dy = clamped.y - dragStartPoint.y
        switch dragMode {
        case .drawNew:
            let rect = CGRect(
                x: min(dragStartPoint.x, clamped.x),
                y: min(dragStartPoint.y, clamped.y),
                width: abs(dx),
                height: abs(dy)
            )
            selection = clampRect(rect)
            windowSnapEnabled = false
            hoveredWindowLabel = nil
        case .move:
            let moved = dragStartRect.offsetBy(dx: dx, dy: dy)
            selection = clampOrigin(moved)
        case .resize(let handle):
            selection = resizeRect(dragStartRect, handle: handle, dx: dx, dy: dy)
        case nil:
            break
        }
    }

    func onDragEnded() {
        dragMode = nil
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
            hoveredWindowLabel = nil
            return
        }
        let localRect = CGRect(
            x: CGFloat(match.x) - quartzOrigin.x,
            y: CGFloat(match.y) - quartzOrigin.y,
            width: CGFloat(match.width),
            height: CGFloat(match.height)
        )
        selection = clampRect(localRect)
        hoveredWindowLabel = match.title.isEmpty ? match.ownerName : "\(match.ownerName) · \(match.title)"
    }

    private func hitHandle(at point: CGPoint) -> Handle? {
        let tolerance: CGFloat = 10
        for handle in Handle.allCases {
            let hp = handlePoint(for: handle, in: selection)
            if abs(point.x - hp.x) <= tolerance && abs(point.y - hp.y) <= tolerance {
                return handle
            }
        }
        return nil
    }

    func handlePoint(for handle: Handle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: r.minX, y: r.minY)
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .topRight: return CGPoint(x: r.maxX, y: r.minY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .left: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    private func resizeRect(_ rect: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = rect.minX
        var maxX = rect.maxX
        var minY = rect.minY
        var maxY = rect.maxY
        switch handle {
        case .topLeft: minX += dx; minY += dy
        case .top: minY += dy
        case .topRight: maxX += dx; minY += dy
        case .right: maxX += dx
        case .bottomRight: maxX += dx; maxY += dy
        case .bottom: maxY += dy
        case .bottomLeft: minX += dx; maxY += dy
        case .left: minX += dx
        }
        let minSize: CGFloat = 16
        if maxX - minX < minSize {
            if handle == .left || handle == .topLeft || handle == .bottomLeft {
                minX = maxX - minSize
            } else {
                maxX = minX + minSize
            }
        }
        if maxY - minY < minSize {
            if handle == .top || handle == .topLeft || handle == .topRight {
                minY = maxY - minSize
            } else {
                maxY = minY + minSize
            }
        }
        return clampRect(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    private func clampToScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(
            x: min(screenSize.width, max(0, p.x)),
            y: min(screenSize.height, max(0, p.y))
        )
    }

    private func clampRect(_ r: CGRect) -> CGRect {
        let minX = max(0, min(screenSize.width - 1, r.minX))
        let minY = max(0, min(screenSize.height - 1, r.minY))
        let maxX = max(minX + 1, min(screenSize.width, r.maxX))
        let maxY = max(minY + 1, min(screenSize.height, r.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func clampOrigin(_ r: CGRect) -> CGRect {
        let x = max(0, min(screenSize.width - r.width, r.origin.x))
        let y = max(0, min(screenSize.height - r.height, r.origin.y))
        return CGRect(origin: CGPoint(x: x, y: y), size: r.size)
    }
}

private struct RegionCaptureOverlayView: View {
    @Environment(\.uiTheme) private var theme
    let state: RegionOverlayState
    let onAction: @MainActor (RegionOverlayAction) -> Void

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let sel = state.selection
            let qRect = state.activeQuartzRect()

            ZStack(alignment: .topLeading) {
                // Live display backdrop when available so the cutout shows sharp unblurred screen pixels.
                if let snapshot = state.snapshot {
                    Image(decorative: snapshot.cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: size.width, height: size.height)
                }

                // Dim mask outside the active selection rect (even-odd hole cutout).
                Canvas { context, canvasSize in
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

                    // 8 white square resize handles.
                    for handle in RegionOverlayState.Handle.allCases {
                        let hp = state.handlePoint(for: handle, in: sel)
                        let handleRect = CGRect(x: hp.x - 3.5, y: hp.y - 3.5, width: 7, height: 7)
                        context.fill(Path(handleRect), with: .color(theme.textPrimary))
                        context.stroke(Path(handleRect), with: .color(theme.accent), lineWidth: 1)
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
                        }
                )
                .onContinuousHover { phase in
                    if case .active(let pt) = phase {
                        state.onHover(at: pt)
                    }
                }

                // Top HUD Strip matching `02-region-capture.png`.
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Text("FerroCapture")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text(state.windowSnapEnabled ? "Smart Window Snap Active" : "Region Selection Active")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                    Text(
                        state.windowSnapEnabled
                            ? "Space for Freeform · C Copy Color · Esc to Cancel"
                            : "Press Space for Window · Esc to Cancel"
                    )
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 16)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.84))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.borderSubtle.opacity(0.7)).frame(height: 1)
                }

                // Floating live coordinate & dimension badge above selection rect.
                dimensionBadge(qRect: qRect)
                    .position(badgePosition(for: sel, in: size))
                    .allowsHitTesting(false)

                // 8× Pixel Magnifier Loupe following cursor (auto-clamped to viewport).
                magnifierLoupe
                    .position(loupePosition(near: state.cursorLocation, selection: sel, in: size))
                    .allowsHitTesting(false)

                // Bottom floating action bar matching `02-region-capture.png`.
                VStack {
                    Spacer()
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
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface.opacity(0.96)))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                    .padding(.bottom, 22)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea()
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
        let loupeW: CGFloat = 152
        let previewH: CGFloat = 96
        let activeValue = state.colorFormat.format(state.sampledColors)
        let swatchColor = Color(ferroHex: state.sampledColors.hex)

        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if let patch = state.loupePatch {
                    Image(decorative: patch, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: loupeW, height: previewH)
                } else {
                    theme.elevated.frame(width: loupeW, height: previewH)
                }

                // Subtle pixel grid + red center crosshair bands matching mockup.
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
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(swatchColor)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(theme.textPrimary.opacity(0.6), lineWidth: 0.8))
                        .frame(width: 9, height: 9)
                    Text(state.sampledColors.hex)
                        .font(theme.monoFont(10.5))
                        .foregroundStyle(theme.textPrimary)
                    Spacer(minLength: 4)
                    Text("8×")
                        .font(theme.monoFont(10))
                        .foregroundStyle(theme.textMuted)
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
        .frame(width: loupeW + 10)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        .accessibilityLabel("Pixel loupe \(activeValue)")
    }

    private func overlayActionButton(_ title: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? theme.accentFg : theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(isPrimary ? theme.accent : theme.elevated))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusSm)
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

    private func loupePosition(near cursor: CGPoint, selection: CGRect, in size: CGSize) -> CGPoint {
        let cardW: CGFloat = 162
        let cardH: CGFloat = 164
        let pad: CGFloat = 18

        var x = cursor.x + pad + cardW * 0.5
        if x + cardW * 0.5 > size.width - 12 {
            x = cursor.x - pad - cardW * 0.5
        }
        x = min(size.width - cardW * 0.5 - 12, max(cardW * 0.5 + 12, x))

        var y = cursor.y - cardH * 0.5 - 8
        if y - cardH * 0.5 < 42 {
            y = cursor.y + cardH * 0.5 + 16
        }
        y = min(size.height - cardH * 0.5 - 76, max(cardH * 0.5 + 42, y))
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
                    .font(.system(size: 11.5))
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
                .font(.system(size: 11.5))
                .foregroundStyle(ghostMode ? theme.accent : theme.textSecondary)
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
    let onUpload: ((StorageProviderId) -> Void)?
    let onDismiss: () -> Void

    @State private var showUploadMenu: Bool = false
    @State private var copiedFeedback: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Draggable live capture preview card.
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(maxWidth: .infinity, minHeight: 124, maxHeight: 124)
                            .clipped()
                    } else {
                        fallbackThumbnail
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 124, maxHeight: 124)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))

                HStack(spacing: 6) {
                    FerroCategoryTag(label: mediaTag)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated.opacity(0.92)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Quick Shelf")
                }
                .padding(8)
            }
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
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            // Action strip matching `01-hud-and-overlays.png`: Copy / Pin / Annotate / Upload ▾
            HStack(spacing: 6) {
                shelfButton(copiedFeedback ? "Copied" : "Copy") {
                    onCopy()
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1200))
                        copiedFeedback = false
                    }
                }
                shelfButton("Pin", action: onPin)
                shelfButton("Annotate", action: onAnnotate)
                shelfButton("Upload ▾") {
                    showUploadMenu.toggle()
                }
                .popover(isPresented: $showUploadMenu, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(providers) { provider in
                            Button {
                                showUploadMenu = false
                                onUpload?(provider.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(provider.displayName)
                                        .font(.system(size: 12))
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
                    .padding(6)
                    .background(theme.surface)
                }
            }
        }
        .padding(12)
        .frame(width: 336)
        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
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
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text("Drag preview to share or annotate")
                .font(theme.monoFont(10.5))
                .foregroundStyle(theme.textSecondary)
            RoundedRectangle(cornerRadius: 2)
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
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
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
