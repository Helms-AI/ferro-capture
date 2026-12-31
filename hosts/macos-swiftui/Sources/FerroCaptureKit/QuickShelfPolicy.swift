import CoreGraphics
import Foundation

/// Pure layout and auto-dismiss policy for the post-capture Quick-Access Floating Shelf.
public enum QuickShelfPolicy {
    public static let defaultAutoDismissSeconds: Int = 6
    public static let autoDismissSeconds: TimeInterval = TimeInterval(defaultAutoDismissSeconds)
    public static let durationOptions: [Int] = [3, 5, 6, 10, 15, 30, 0]
    public static let panelSize = CGSize(width: 336, height: 224)
    public static let previewSize = CGSize(width: 312, height: 124)

    public static func normalizedAutoDismissSeconds(_ seconds: Int) -> Int {
        if seconds <= 0 { return 0 }
        return min(300, seconds)
    }

    public static func durationLabel(for seconds: Int) -> String {
        seconds <= 0 ? "Never" : "\(seconds) s"
    }

    public static func shouldAutoDismiss(
        isHovered: Bool,
        isPopoverOpen: Bool,
        autoDismissSeconds: Int = defaultAutoDismissSeconds
    ) -> Bool {
        autoDismissSeconds > 0 && !isHovered && !isPopoverOpen
    }

    public static func shelfFrame(in visibleFrame: CGRect, inset: CGFloat = 24) -> CGRect {
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - panelSize.width - inset)
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - panelSize.height - inset)
        let x = min(max(visibleFrame.minX, visibleFrame.minX + inset), maxX)
        let y = min(max(visibleFrame.minY, visibleFrame.minY + inset), maxY)
        return CGRect(origin: CGPoint(x: x, y: y), size: panelSize)
    }
}
