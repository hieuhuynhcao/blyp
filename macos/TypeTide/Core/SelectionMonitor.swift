//
//  SelectionMonitor.swift
//  TypeTide
//
//  全局监听鼠标抬起，检测其他 app 里的文字选区（仅 AX，不动剪贴板）。
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Decides whether a mouse-up deserves the icon. Pure, so every case can be tested.
struct SelectionSignal {
    enum Outcome: Equatable {
        case none
        case text(String)
        /// It looked like selecting, but the app doesn't say what was selected.
        case unreported
    }

    static let minimumDrag: CGFloat = 10

    var selectedText: String?
    var role: String?
    /// Accessibility is sure that nothing is selected.
    var isSelectionEmpty = false
    /// A password field, or macOS is protecting keyboard input.
    var isProtected = false
    var isSkippedApp = false
    var dragDistance: CGFloat = 0
    var clickCount = 1
    /// The drag moved a window instead of selecting.
    var movedWindow = false
    /// The user's setting.
    var allowsUnreported = false

    /// Elements where a drag or double-click never selects text.
    private static let roles: Set<String> = [
        kAXOutlineRole, kAXTableRole, kAXListRole, kAXBrowserRole, kAXButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
        kAXCheckBoxRole, kAXRadioButtonRole, kAXSliderRole, kAXScrollBarRole, kAXMenuRole, kAXMenuItemRole, kAXMenuBarRole, kAXTabGroupRole
    ]

    var outcome: Outcome {
        guard !isSkippedApp, !isProtected else { return .none }
        if let selectedText, !selectedText.allSatisfy(\.isWhitespace) { return .text(selectedText) }
        guard allowsUnreported, !isSelectionEmpty, !movedWindow,
              dragDistance >= Self.minimumDrag || clickCount >= 2,
              role.map({ !Self.roles.contains($0) }) ?? true else { return .none }
        return .unreported
    }
}

@MainActor
final class SelectionMonitor {
    static let shared = SelectionMonitor()
    private init() {}

    private var mouseMonitor: Any?
    private var lastText: String = ""
    private var mouseDown: (location: NSPoint, window: (pid: pid_t, origin: CGPoint)?)?

    /// Whether to report gestures in apps that don't expose their selection.
    var allowsUnreported: () -> Bool = { false }

    /// 选区回调：选中文字、鼠标位置(Cocoa)、AX 元素、选区 range。`text` is nil when the app doesn't report it.
    var onSelection: ((_ text: String?, _ mouseLocation: NSPoint, _ element: AXUIElement?, _ range: CFRange?) -> Void)?

    func start() {
        stop()
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            let isDown = event.type == .leftMouseDown, clicks = event.clickCount
            Task { @MainActor in
                if isDown { self?.handleMouseDown() } else { self?.handleMouseUp(clickCount: clicks) }
            }
        }
    }

    func stop() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        mouseDown = nil
        lastText = ""
    }

    private func handleMouseDown() {
        mouseDown = nil
        if allowsUnreported() { mouseDown = (location: NSEvent.mouseLocation, window: Self.frontWindow()) }
    }

    private func handleMouseUp(clickCount: Int) {
        let location = NSEvent.mouseLocation
        let down = mouseDown
        mouseDown = nil
        Task { @MainActor in
            // 等选区稳定
            try? await Task.sleep(nanoseconds: 150_000_000)
            let element = SelectionCapture.focusedElement()
            let range = element.flatMap { SelectionCapture.axSelectedRange($0) }

            var signal = SelectionSignal()
            signal.isSkippedApp = AppSettings.shouldSkipFrontmostApplication()
            signal.selectedText = element.flatMap { SelectionCapture.axSelectedText($0) }
            signal.isProtected = element.flatMap { SelectionCapture.axString($0, kAXSubroleAttribute) } == kAXSecureTextFieldSubrole
            if let down {
                signal.allowsUnreported = allowsUnreported()
                signal.role = element.flatMap { SelectionCapture.axString($0, kAXRoleAttribute) }
                signal.isSelectionEmpty = SelectionCapture.isSelectionEmpty(
                    role: signal.role, range: range, selectedText: signal.selectedText,
                    value: element.flatMap { SelectionCapture.axValue($0) })
                signal.isProtected = signal.isProtected || (signal.selectedText ?? "").isEmpty && IsSecureEventInputEnabled()
                signal.dragDistance = hypot(location.x - down.location.x, location.y - down.location.y)
                signal.clickCount = clickCount
                if let before = down.window, let after = Self.frontWindow(), before.pid == after.pid {
                    signal.movedWindow = before.origin != after.origin
                }
            }

            switch signal.outcome {
            case .none:
                lastText = ""
            case .text(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                // 同一选区不重复触发
                guard trimmed != lastText else { return }
                lastText = trimmed
                onSelection?(text, location, element, range)
            case .unreported:
                lastText = ""
                onSelection?(nil, location, element, range)
            }
        }
    }

    private static func frontWindow() -> (pid: pid_t, origin: CGPoint)? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var window: AnyObject?, position: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window,
              AXUIElementCopyAttributeValue(window as! AXUIElement, kAXPositionAttribute as CFString, &position) == .success,
              let position else { return nil }
        var origin = CGPoint.zero
        return AXValueGetValue(position as! AXValue, .cgPoint, &origin) ? (pid, origin) : nil
    }
}
