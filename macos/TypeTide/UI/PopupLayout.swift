import AppKit

/// Pure popup geometry in Cocoa screen coordinates (origin bottom-left).
enum PopupLayout {
    static let minSize = NSSize(width: 320, height: 180)
    static let defaultWidth: CGFloat = 420
    static let maxAutomaticHeight: CGFloat = 460
    static let margin: CGFloat = 8

    /// Which edge stays put while the height changes.
    enum FixedEdge { case top, bottom }

    /// The screen area holding the anchor, or the nearest one if it is on none
    /// (a gap between displays, or a display that was unplugged).
    static func visibleFrame(for anchor: NSRect, in screens: [NSRect]) -> NSRect {
        func distance(_ screen: NSRect) -> CGFloat {
            let dx = max(screen.minX - anchor.midX, 0, anchor.midX - screen.maxX)
            let dy = max(screen.minY - anchor.midY, 0, anchor.midY - screen.maxY)
            return dx * dx + dy * dy
        }
        return screens.min { distance($0) < distance($1) } ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    static func clamped(_ size: NSSize, in visible: NSRect) -> NSSize {
        let room = visible.insetBy(dx: margin, dy: margin).size
        return NSSize(width: min(max(size.width, minSize.width), room.width),
                      height: min(max(size.height, minSize.height), room.height))
    }

    /// Resize if needed, then move the least distance that keeps the frame fully on screen.
    static func clamped(_ frame: NSRect, in visible: NSRect) -> NSRect {
        let size = clamped(frame.size, in: visible)
        let area = visible.insetBy(dx: margin, dy: margin)
        return NSRect(x: min(max(frame.minX, area.minX), area.maxX - size.width),
                      y: min(max(frame.minY, area.minY), area.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// Below the anchor, else above it, else on the roomier side.
    /// `reserving` is the height the popup may grow to, so it doesn't cover the selection later.
    static func placement(size: NSSize, reserving: CGFloat, anchor: NSRect,
                          visible: NSRect) -> (frame: NSRect, fixedEdge: FixedEdge) {
        let size = clamped(size, in: visible)
        let needed = max(size.height, reserving) + margin
        let below = anchor.minY - margin - visible.minY
        let above = visible.maxY - margin - anchor.maxY
        let edge: FixedEdge = below >= needed || (above < needed && below >= above) ? .top : .bottom
        let y = edge == .top ? anchor.minY - margin - size.height : anchor.maxY + margin
        return (clamped(NSRect(x: anchor.minX, y: y, width: size.width, height: size.height), in: visible), edge)
    }

    static func resized(_ frame: NSRect, toHeight height: CGFloat, fixedEdge: FixedEdge,
                        visible: NSRect) -> NSRect {
        let height = clamped(NSSize(width: frame.width, height: height), in: visible).height
        let y = fixedEdge == .top ? frame.maxY - height : frame.minY
        return clamped(NSRect(x: frame.minX, y: y, width: frame.width, height: height), in: visible)
    }

    /// The automatic size for a pinned popup: its top left corner stays, so there may be less room.
    static func fitted(_ frame: NSRect, toHeight height: CGFloat, visible: NSRect) -> NSRect {
        let width = min(defaultWidth, visible.maxX - margin - frame.minX)
        let height = min(height, frame.maxY - margin - visible.minY)
        let size = NSSize(width: max(width, minSize.width), height: max(height, minSize.height))
        return clamped(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), in: visible)
    }
}
