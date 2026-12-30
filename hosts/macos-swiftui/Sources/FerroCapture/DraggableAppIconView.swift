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
