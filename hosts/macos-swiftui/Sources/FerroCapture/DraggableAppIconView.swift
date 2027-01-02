import AppKit
import SwiftUI

/// Native AppKit drag source exposing a synchronous `NSURL` file-URL pasteboard writer so
/// users can drag `FerroCapture.app` straight into macOS System Settings → Privacy & Security.
struct DraggableAppIconView: NSViewRepresentable {
    let appURL: URL?

    func makeNSView(context: Context) -> DraggableAppIconNSView {
        let view = DraggableAppIconNSView(frame: NSRect(x: 0, y: 0, width: 42, height: 42))
        view.appURL = appURL
        return view
    }

    func updateNSView(_ nsView: DraggableAppIconNSView, context: Context) {
        nsView.appURL = appURL
    }
}

final class DraggableAppIconNSView: NSView, NSDraggingSource {
    var appURL: URL? {
        didSet {
            if let url = appURL {
                appIcon = NSWorkspace.shared.icon(forFile: url.path)
                appIcon?.size = NSSize(width: 36, height: 36)
                toolTip = "Drag \(url.lastPathComponent) into System Settings → Privacy & Security"
            } else {
                appIcon = nil
                toolTip = "Run the bundled FerroCapture.app to enable drag-and-drop"
            }
            needsDisplay = true
        }
    }

    private var appIcon: NSImage?
    private var mouseDownEvent: NSEvent?
    private var isDraggingActive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Drag FerroCapture.app into System Settings")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 42, height: 42)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if appURL != nil {
            addCursorRect(bounds, cursor: isDraggingActive ? .closedHand : .openHand)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let targetRect = NSRect(
            x: (bounds.width - 36) * 0.5,
            y: (bounds.height - 36) * 0.5,
            width: 36,
            height: 36
        )
        if let icon = appIcon {
            icon.draw(in: targetRect)
        } else {
            let symbol = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "FerroCapture bundle")
            symbol?.draw(in: targetRect.insetBy(dx: 5, dy: 5))
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = appURL, let downEvent = mouseDownEvent, !isDraggingActive else {
            super.mouseDragged(with: event)
            return
        }
        let p0 = downEvent.locationInWindow
        let p1 = event.locationInWindow
        guard hypot(p1.x - p0.x, p1.y - p0.y) >= 3.0 else {
            return
        }

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = appIcon ?? NSWorkspace.shared.icon(forFile: url.path)
        let iconFrame = NSRect(
            x: (bounds.width - 36) * 0.5,
            y: (bounds.height - 36) * 0.5,
            width: 36,
            height: 36
        )
        item.setDraggingFrame(iconFrame, contents: icon)

        isDraggingActive = true
        window?.invalidateCursorRects(for: self)
        beginDraggingSession(with: [item], event: downEvent, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        super.mouseUp(with: event)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        isDraggingActive = false
        mouseDownEvent = nil
        window?.invalidateCursorRects(for: self)
    }
}

/// Full-width native AppKit drag card exposing `NSURL` across the entire chip bounds
/// (grip handle + app icon + title + subtitle + drag cue) for effortless drag-and-drop
/// directly into macOS System Settings → Privacy & Security.
struct DraggableAppBundleChip: NSViewRepresentable {
    let appURL: URL?
    let theme: UiThemeStyle
    var onDragStarted: (() -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil

    func makeNSView(context: Context) -> DraggableAppBundleChipNSView {
        let view = DraggableAppBundleChipNSView(frame: NSRect(x: 0, y: 0, width: 520, height: 64))
        view.appURL = appURL
        view.applyTheme(theme)
        view.onDragStarted = onDragStarted
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: DraggableAppBundleChipNSView, context: Context) {
        nsView.appURL = appURL
        nsView.applyTheme(theme)
        nsView.onDragStarted = onDragStarted
        nsView.onDragEnded = onDragEnded
    }
}

final class DraggableAppBundleChipNSView: NSView, NSDraggingSource {
    var appURL: URL? {
        didSet {
            guard appURL != oldValue else { return }
            if let url = appURL {
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 48, height: 48)
                appIcon = icon
                titleText = url.lastPathComponent
                subtitleText = "Drag anywhere on this card into System Settings → Privacy & Security"
                toolTip = "Drag \(url.lastPathComponent) into System Settings → Privacy & Security"
                setAccessibilityLabel("Drag \(url.lastPathComponent) into System Settings Privacy and Security")
            } else {
                appIcon = nil
                titleText = "FerroCapture.app"
                subtitleText = "Launch the bundled FerroCapture.app to drag into Privacy & Security."
                toolTip = "Run the bundled FerroCapture.app to enable drag-and-drop"
                setAccessibilityLabel("FerroCapture.app drag handle unavailable in unbundled build")
            }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    var onDragStarted: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private var appIcon: NSImage?
    private var titleText: String = "FerroCapture.app"
    private var subtitleText: String = "Drag anywhere on this card into System Settings → Privacy & Security"
    private var mouseDownEvent: NSEvent?
    private var isDraggingActive = false

    private var bgColor: NSColor = NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
    private var borderColor: NSColor = NSColor(white: 0.25, alpha: 1.0)
    private var titleColor: NSColor = .labelColor
    private var mutedColor: NSColor = .secondaryLabelColor
    private var accentColor: NSColor = .systemRed
    private var cornerRadius: CGFloat = 6
    private var titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private var subtitleFont = NSFont.systemFont(ofSize: 11)
    private var cueFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Drag FerroCapture.app into System Settings Privacy and Security")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 64)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func applyTheme(_ theme: UiThemeStyle) {
        bgColor = NSColor(theme.canvas)
        borderColor = NSColor(theme.borderStrong)
        titleColor = NSColor(theme.textPrimary)
        mutedColor = NSColor(theme.textMuted)
        accentColor = NSColor(theme.accent)
        cornerRadius = theme.radiusSm
        titleFont = theme.appKitSansFont(12.5, weight: .semibold)
        subtitleFont = theme.appKitSansFont(11)
        cueFont = theme.appKitMonoFont(10.5, weight: .medium)
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if appURL != nil {
            addCursorRect(bounds, cursor: isDraggingActive ? .closedHand : .openHand)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let insetRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let bgPath = NSBezierPath(roundedRect: insetRect, xRadius: cornerRadius, yRadius: cornerRadius)
        bgColor.setFill()
        bgPath.fill()

        (isDraggingActive ? accentColor : borderColor).setStroke()
        bgPath.lineWidth = isDraggingActive ? 1.5 : 1.0
        if appURL != nil && !isDraggingActive {
            let pattern: [CGFloat] = [4, 3]
            bgPath.setLineDash(pattern, count: pattern.count, phase: 0)
        }
        bgPath.stroke()

        // Grip handle dots (2 × 3 grid)
        let gripX: CGFloat = 14
        let gripCenterY = bounds.midY
        mutedColor.withAlphaComponent(appURL != nil ? 0.72 : 0.35).setFill()
        for col in 0..<2 {
            for row in -1...1 {
                let dotRect = NSRect(
                    x: gripX + CGFloat(col) * 5,
                    y: gripCenterY + CGFloat(row) * 5 - 1.5,
                    width: 2.5,
                    height: 2.5
                )
                NSBezierPath(ovalIn: dotRect).fill()
            }
        }

        // App icon (36×36)
        let iconRect = NSRect(x: 32, y: (bounds.height - 36) * 0.5, width: 36, height: 36)
        if let icon = appIcon {
            icon.draw(in: iconRect)
        } else if let symbol = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "FerroCapture") {
            let tinted = symbol.withSymbolConfiguration(.init(pointSize: 22, weight: .regular)) ?? symbol
            tinted.draw(in: iconRect.insetBy(dx: 4, dy: 4))
        }

        // Trailing passive drag cue (not a button)
        let rightCueX = bounds.width - 54
        if appURL != nil {
            let cueAttrs: [NSAttributedString.Key: Any] = [
                .font: cueFont,
                .foregroundColor: mutedColor,
            ]
            let cue = NSAttributedString(string: "Drag", attributes: cueAttrs)
            let cueSize = cue.size()
            cue.draw(at: NSPoint(x: bounds.width - cueSize.width - 14, y: (bounds.height - cueSize.height) * 0.5))
        }

        // Title + Subtitle
        let textX: CGFloat = 80
        let textMaxW = max(80, (appURL != nil ? rightCueX : bounds.width - 14) - textX)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: titleColor,
            .paragraphStyle: paragraph,
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: subtitleFont,
            .foregroundColor: mutedColor,
            .paragraphStyle: paragraph,
        ]

        let titleStr = NSAttributedString(string: titleText, attributes: titleAttrs)
        let subStr = NSAttributedString(string: subtitleText, attributes: subAttrs)
        let titleH = titleStr.size().height
        let subH = subStr.size().height
        let totalH = titleH + 2 + subH
        let baseY = (bounds.height - totalH) * 0.5

        subStr.draw(in: NSRect(x: textX, y: baseY, width: textMaxW, height: subH))
        titleStr.draw(in: NSRect(x: textX, y: baseY + subH + 2, width: textMaxW, height: titleH))
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = appURL, let downEvent = mouseDownEvent, !isDraggingActive else {
            super.mouseDragged(with: event)
            return
        }
        let p0 = downEvent.locationInWindow
        let p1 = event.locationInWindow
        guard hypot(p1.x - p0.x, p1.y - p0.y) >= 3.0 else {
            return
        }

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let dragIcon = (appIcon?.copy() as? NSImage) ?? NSWorkspace.shared.icon(forFile: url.path)
        dragIcon.size = NSSize(width: 48, height: 48)
        let localPt = convert(p0, from: nil)
        let iconFrame = NSRect(x: localPt.x - 24, y: localPt.y - 24, width: 48, height: 48)
        item.setDraggingFrame(iconFrame, contents: dragIcon)

        isDraggingActive = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        onDragStarted?()

        let session = beginDraggingSession(with: [item], event: downEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
        super.mouseUp(with: event)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .link]
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        isDraggingActive = false
        mouseDownEvent = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        onDragEnded?()
    }
}
