import CoreGraphics
import Foundation

/// Pure coordinate and formatting helpers for the live recording frame border and floating control bar.
public enum RecordingFrameGeometry {

    /// Formats elapsed recording seconds as `MM:SS` (or `H:MM:SS` at >= 1 hour) using pure integer math.
    public static func formatElapsed(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    /// Converts a top-left Quartz rectangle on `displayBounds` to bottom-left AppKit coordinates within `screenFrame`.
    public static func quartzToCocoa(
        rect: CGRect,
        displayBounds: CGRect,
        screenFrame: CGRect
    ) -> CGRect {
        let relX = rect.origin.x - displayBounds.origin.x
        let relY = rect.origin.y - displayBounds.origin.y
        let cocoaX = screenFrame.origin.x + relX
        let cocoaY = screenFrame.origin.y + (displayBounds.height - relY - rect.height)
        return CGRect(x: cocoaX, y: cocoaY, width: rect.width, height: rect.height)
    }

    /// Computes the AppKit overlay panel rect for a recording frame border.
    /// Regions expand outward by `borderWidth` so the border never covers interior captured pixels.
    public static func frameOverlayRect(
        for target: CaptureTarget,
        screenFrame: CGRect,
        displayBounds: CGRect,
        borderWidth: CGFloat = 3
    ) -> CGRect {
        switch target {
        case .region(let quartzRect, _):
            guard quartzRect.width >= 2, quartzRect.height >= 2 else {
                return screenFrame
            }
            let cocoa = quartzToCocoa(rect: quartzRect, displayBounds: displayBounds, screenFrame: screenFrame)
            return cocoa.insetBy(dx: -borderWidth, dy: -borderWidth)
        case .display, .window:
            return screenFrame
        }
    }

    /// Places the floating recording control bar centered below the recorded frame when room exists,
    /// above when near the bottom edge, or bottom-center for fullscreen recordings — clamped to `visibleFrame`.
    public static func controlBarOrigin(
        forFrame frameRect: CGRect,
        barSize: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - barSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - barSize.height - margin)

        let rawX = frameRect.midX - barSize.width / 2.0
        let x = min(maxX, max(minX, rawX))

        let isFullscreen = frameRect.width >= visibleFrame.width * 0.92 &&
            frameRect.height >= visibleFrame.height * 0.92
        let rawY: CGFloat
        if isFullscreen {
            rawY = visibleFrame.minY + margin
        } else {
            let belowY = frameRect.minY - barSize.height - margin
            let aboveY = frameRect.maxY + margin
            if belowY >= minY {
                rawY = belowY
            } else if aboveY <= maxY {
                rawY = aboveY
            } else {
                rawY = minY
            }
        }
        let y = min(maxY, max(minY, rawY))
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// Concise human-readable target dimension label for the floating recording control bar.
    public static func targetDimensionLabel(for target: CaptureTarget) -> String {
        switch target {
        case .region(let rect, _):
            let w = max(1, Int(rect.width.rounded()))
            let h = max(1, Int(rect.height.rounded()))
            return "\(w) × \(h)"
        case .window:
            return "Window"
        case .display:
            return "Display"
        }
    }
}
