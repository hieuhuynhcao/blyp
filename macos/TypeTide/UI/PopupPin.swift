import AppKit

/// A screen as the popup needs it, in Cocoa coordinates.
struct PopupDisplay: Equatable {
    /// Stays the same when the screen is unplugged and plugged in again.
    let id: String
    let frame: NSRect
    /// Without the menu bar and the Dock.
    let visible: NSRect

    static var current: [PopupDisplay] {
#if DEBUG
        if let override { return override }
#endif
        return NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue()
            return PopupDisplay(id: uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "\(number)",
                                frame: screen.frame, visible: screen.visibleFrame)
        }
    }
#if DEBUG
    static var override: [PopupDisplay]?
#endif
}

/// Where the user pinned the popup: a distance from the top left corner of one screen.
/// Only the user changes it. A popup that had to move because the screen is gone or smaller goes back later.
struct PopupPin: Codable, Equatable {
    let display: String
    private let left: CGFloat
    private let top: CGFloat
    private let size: NSSize

    init?(frame: NSRect, in displays: [PopupDisplay]) {
        let visible = PopupLayout.visibleFrame(for: frame, in: displays.map(\.visible))
        guard let display = displays.first(where: { $0.visible == visible }) else { return nil }
        self.display = display.id
        left = frame.minX - display.frame.minX
        top = display.frame.maxY - frame.maxY
        size = frame.size
    }

    /// The pinned frame, or the closest visible one. Without its screen it goes to the main one, which comes first.
    func frame(in displays: [PopupDisplay]) -> NSRect {
        guard let display = displays.first(where: { $0.id == self.display }) ?? displays.first else {
            return NSRect(origin: .zero, size: size)
        }
        let frame = NSRect(x: display.frame.minX + left, y: display.frame.maxY - top - size.height, width: size.width, height: size.height)
        return PopupLayout.clamped(frame, in: display.visible)
    }

    // MARK: Storage

    init?(stored: String) {
        guard let pin = try? JSONDecoder().decode(Self.self, from: Data(stored.utf8)) else { return nil }
        self = pin
    }

    var stored: String? { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } }
}
