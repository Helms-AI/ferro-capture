import CoreGraphics
import Foundation

/// Action mode for the full-screen Region Capture overlay.
public enum RegionOverlayMode: String, Codable, Sendable, Equatable {
    /// Interactive selection with action bar on release.
    case interactive
    /// Drag-release immediately captures a still image of the selected region.
    case instantImage
    /// Drag-release immediately begins recording the selected region.
    case instantRecord
    /// Hover + click captures a single window directly via ScreenCaptureKit.
    case instantWindow

    public var autoCompletesOnDragEnd: Bool {
        switch self {
        case .interactive: return false
        case .instantImage, .instantRecord, .instantWindow: return true
        }
    }

    public var topHudSubtitle: String {
        switch self {
        case .interactive:
            return "Crosshair Aiming · Click & drag to select region"
        case .instantImage:
            return "Region Image · Drag & release to capture immediately"
        case .instantRecord:
            return "Region Recording · Drag & release to record immediately"
        case .instantWindow:
            return "Smart Window · Hover a window & click to capture"
        }
    }

    public var aimingHintText: String {
        switch self {
        case .interactive:
            return "Drag anywhere to select · Space Window · Esc Cancel"
        case .instantImage:
            return "Drag to capture image · Space Window · Esc Cancel"
        case .instantRecord:
            return "Drag to record region · Space Window · Esc Cancel"
        case .instantWindow:
            return "Click highlighted window to capture · Space Freeform · Esc Cancel"
        }
    }
}

/// Active interaction phase of the full-screen Region Capture overlay.
public enum RegionSelectionPhase: Equatable, Sendable {
    /// Mouse-following crosshair aiming with no selection rectangle yet.
    case aiming
    /// Actively expanding a selection rectangle from the clicked `anchor` pixel.
    case dragging(anchor: CGPoint)
    /// Locked region selection with resize handles and action strip visible.
    case selected
}

/// Resize handles for an active region selection rectangle.
public enum RegionResizeHandle: CaseIterable, Equatable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

/// Pure coordinate, handle, and non-occluding magnifier placement helpers for Region Capture.
public enum RegionSelectionGeometry {
    /// Converts a global AppKit mouse coordinate (bottom-left origin) into overlay-local coordinates (top-left origin).
    public static func cocoaToOverlayPoint(mouseLocation: CGPoint, screenFrame: CGRect) -> CGPoint {
        let rawX = mouseLocation.x - screenFrame.minX
        let rawY = screenFrame.maxY - mouseLocation.y
        let clampedX = min(max(0, rawX), max(0, screenFrame.width))
        let clampedY = min(max(0, rawY), max(0, screenFrame.height))
        return CGPoint(x: clampedX, y: clampedY)
    }

    public static func handlePoint(for handle: RegionResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    /// Computes a stable center point for the 8× magnifier loupe card that:
    /// 1. Stays strictly inside the safe viewport margins.
    /// 2. Never intersects the cursor clearance zone around `cursor`.
    /// 3. Minimizes (and avoids whenever possible) overlap with an active expanding `selection`.
    public static func loupeCenter(
        cursor: CGPoint,
        selection: CGRect?,
        cardSize: CGSize,
        screenSize: CGSize,
        mouseClearance: CGFloat = 34,
        topInset: CGFloat = 42,
        bottomInset: CGFloat = 78,
        edgePadding: CGFloat = 14
    ) -> CGPoint {
        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5

        let minCenterX = edgePadding + halfW
        let maxCenterX = max(minCenterX, screenSize.width - edgePadding - halfW)
        let minCenterY = topInset + halfH
        let maxCenterY = max(minCenterY, screenSize.height - bottomInset - halfH)

        func clampX(_ x: CGFloat) -> CGFloat { min(maxCenterX, max(minCenterX, x)) }
        func clampY(_ y: CGFloat) -> CGFloat { min(maxCenterY, max(minCenterY, y)) }

        func rect(for center: CGPoint) -> CGRect {
            CGRect(x: center.x - halfW, y: center.y - halfH, width: cardSize.width, height: cardSize.height)
        }

        let clearanceBox = CGRect(
            x: cursor.x - mouseClearance,
            y: cursor.y - mouseClearance,
            width: mouseClearance * 2,
            height: mouseClearance * 2
        )

        let offsetX = mouseClearance + halfW + 8
        let offsetY = mouseClearance + halfH + 8

        let rawCandidates: [CGPoint] = [
            // Primary diagonal quadrants (bottom-right, bottom-left, top-right, top-left)
            CGPoint(x: cursor.x + offsetX, y: cursor.y + offsetY),
            CGPoint(x: cursor.x - offsetX, y: cursor.y + offsetY),
            CGPoint(x: cursor.x + offsetX, y: cursor.y - offsetY),
            CGPoint(x: cursor.x - offsetX, y: cursor.y - offsetY),
            // Cardinal side-clamped fallbacks for extreme screen edges/corners
            CGPoint(x: cursor.x + offsetX, y: clampY(cursor.y)),
            CGPoint(x: cursor.x - offsetX, y: clampY(cursor.y)),
            CGPoint(x: clampX(cursor.x), y: cursor.y + offsetY),
            CGPoint(x: clampX(cursor.x), y: cursor.y - offsetY),
        ]

        // Clamped variants also checked as secondary candidates if raw offset slightly exits viewport.
        let clampedCandidates: [CGPoint] = [
            CGPoint(x: clampX(cursor.x + offsetX), y: clampY(cursor.y + offsetY)),
            CGPoint(x: clampX(cursor.x - offsetX), y: clampY(cursor.y + offsetY)),
            CGPoint(x: clampX(cursor.x + offsetX), y: clampY(cursor.y - offsetY)),
            CGPoint(x: clampX(cursor.x - offsetX), y: clampY(cursor.y - offsetY)),
        ]

        let viewportRect = CGRect(
            x: edgePadding - 0.5,
            y: topInset - 0.5,
            width: max(0, screenSize.width - edgePadding * 2 + 1),
            height: max(0, screenSize.height - topInset - bottomInset + 1)
        )

        func isValid(_ center: CGPoint) -> Bool {
            let r = rect(for: center)
            return viewportRect.contains(r) && !r.intersects(clearanceBox)
        }

        let allValid = (rawCandidates + clampedCandidates).filter(isValid)
        if !allValid.isEmpty {
            guard let sel = selection?.standardized, !sel.isEmpty else {
                return allValid[0]
            }
            var best = allValid[0]
            var bestOverlap = intersectionArea(rect(for: best), sel)
            if bestOverlap == 0 {
                return best
            }
            for candidate in allValid.dropFirst() {
                let area = intersectionArea(rect(for: candidate), sel)
                if area < bestOverlap {
                    best = candidate
                    bestOverlap = area
                    if bestOverlap == 0 {
                        return best
                    }
                }
            }
            return best
        }

        // Unconditional fallback: place in the opposite screen quadrant from cursor.
        let fallbackX = cursor.x <= screenSize.width * 0.5 ? maxCenterX : minCenterX
        let fallbackY = cursor.y <= screenSize.height * 0.5 ? maxCenterY : minCenterY
        return CGPoint(x: fallbackX, y: fallbackY)
    }

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let hit = a.intersection(b)
        if hit.isNull || hit.isEmpty { return 0 }
        return hit.width * hit.height
    }
}

/// Pure, testable state machine for crosshair aiming → click-and-drag expansion → locked selection.
public struct RegionSelectionMachine: Equatable, Sendable {
    public let screenSize: CGSize
    public private(set) var phase: RegionSelectionPhase
    public private(set) var selection: CGRect?
    public private(set) var cursorLocation: CGPoint

    /// Magnifier stays continuously visible across aiming, dragging, and selected phases.
    public var isLoupeVisible: Bool { true }

    private enum DragMode: Equatable, Sendable {
        case drawNew(anchor: CGPoint)
        case move(startCursor: CGPoint, startRect: CGRect)
        case resize(handle: RegionResizeHandle, startCursor: CGPoint, startRect: CGRect)
    }

    private var dragMode: DragMode?

    public init(
        screenSize: CGSize,
        initialCursor: CGPoint? = nil,
        initialRect: CGRect? = nil
    ) {
        self.screenSize = screenSize
        let fallbackCursor = CGPoint(x: screenSize.width * 0.5, y: screenSize.height * 0.5)
        let clampedCursor = Self.clampPoint(initialCursor ?? fallbackCursor, in: screenSize)
        self.cursorLocation = clampedCursor

        if let initialRect {
            let std = Self.clampRect(initialRect.standardized, in: screenSize)
            self.selection = std
            self.phase = .selected
        } else {
            self.selection = nil
            self.phase = .aiming
        }
    }

    public mutating func moveCursor(to point: CGPoint) {
        cursorLocation = Self.clampPoint(point, in: screenSize)
    }

    public mutating func dragChanged(start: CGPoint, current: CGPoint) {
        let clampedCurrent = Self.clampPoint(current, in: screenSize)
        cursorLocation = clampedCurrent

        if dragMode == nil {
            let clampedStart = Self.clampPoint(start, in: screenSize)
            if phase == .selected, let existing = selection {
                if let handle = hitHandle(at: clampedStart) {
                    dragMode = .resize(handle: handle, startCursor: clampedStart, startRect: existing)
                } else if existing.contains(clampedStart) {
                    dragMode = .move(startCursor: clampedStart, startRect: existing)
                } else {
                    dragMode = .drawNew(anchor: clampedStart)
                }
            } else {
                dragMode = .drawNew(anchor: clampedStart)
            }
        }

        switch dragMode {
        case .drawNew(let anchor):
            let rect = CGRect(
                x: min(anchor.x, clampedCurrent.x),
                y: min(anchor.y, clampedCurrent.y),
                width: abs(clampedCurrent.x - anchor.x),
                height: abs(clampedCurrent.y - anchor.y)
            )
            selection = rect
            phase = .dragging(anchor: anchor)
        case .move(let startCursor, let startRect):
            let dx = clampedCurrent.x - startCursor.x
            let dy = clampedCurrent.y - startCursor.y
            selection = Self.clampOrigin(startRect.offsetBy(dx: dx, dy: dy), in: screenSize)
            phase = .selected
        case .resize(let handle, let startCursor, let startRect):
            let dx = clampedCurrent.x - startCursor.x
            let dy = clampedCurrent.y - startCursor.y
            selection = Self.resizeRect(startRect, handle: handle, dx: dx, dy: dy, in: screenSize)
            phase = .selected
        case nil:
            break
        }
    }

    public mutating func dragEnded() {
        defer { dragMode = nil }
        guard let sel = selection else {
            phase = .aiming
            return
        }
        if sel.width >= 4 && sel.height >= 4 {
            selection = Self.clampRect(sel, in: screenSize)
            phase = .selected
        } else {
            selection = nil
            phase = .aiming
        }
    }

    public mutating func setSnappedSelection(_ rect: CGRect) {
        selection = Self.clampRect(rect.standardized, in: screenSize)
        phase = .selected
    }

    public mutating func clearSelection() {
        dragMode = nil
        selection = nil
        phase = .aiming
    }

    public func hitHandle(at point: CGPoint, tolerance: CGFloat = 10) -> RegionResizeHandle? {
        guard let sel = selection else { return nil }
        for handle in RegionResizeHandle.allCases {
            let hp = RegionSelectionGeometry.handlePoint(for: handle, in: sel)
            if abs(point.x - hp.x) <= tolerance && abs(point.y - hp.y) <= tolerance {
                return handle
            }
        }
        return nil
    }

    public func activeRect() -> CGRect? {
        guard let sel = selection, sel.width >= 4 && sel.height >= 4 else { return nil }
        return sel.standardized
    }

    private static func resizeRect(
        _ rect: CGRect,
        handle: RegionResizeHandle,
        dx: CGFloat,
        dy: CGFloat,
        in size: CGSize
    ) -> CGRect {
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
        return clampRect(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), in: size)
    }

    private static func clampPoint(_ p: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(0, size.width), max(0, p.x)),
            y: min(max(0, size.height), max(0, p.y))
        )
    }

    private static func clampRect(_ r: CGRect, in size: CGSize) -> CGRect {
        let minX = max(0, min(max(0, size.width - 1), r.minX))
        let minY = max(0, min(max(0, size.height - 1), r.minY))
        let maxX = max(minX + 1, min(size.width, r.maxX))
        let maxY = max(minY + 1, min(size.height, r.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func clampOrigin(_ r: CGRect, in size: CGSize) -> CGRect {
        let x = max(0, min(max(0, size.width - r.width), r.origin.x))
        let y = max(0, min(max(0, size.height - r.height), r.origin.y))
        return CGRect(origin: CGPoint(x: x, y: y), size: r.size)
    }
}
