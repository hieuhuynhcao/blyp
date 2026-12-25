import AppKit
import ApplicationServices

/// The app and text field that had the focus when the user asked for a rewrite.
@MainActor
struct RewriteTarget {
    let processID: pid_t?
    /// Nil when the app doesn't report its focused field to Accessibility.
    let field: AXUIElement?

#if DEBUG
    /// Tests stand in for the real focus, which needs an Accessibility grant.
    static var currentOverride: (() -> RewriteTarget)?
#endif

    static func current() -> RewriteTarget {
#if DEBUG
        if let currentOverride { return currentOverride() }
#endif
        // System-wide, so a panel such as Spotlight counts as a change even though the app behind stays frontmost.
        let field = SelectionCapture.focusedElement()
        return RewriteTarget(processID: NSWorkspace.shared.frontmostApplication?.processIdentifier, field: field)
    }

    var app: NSRunningApplication? { processID.flatMap { NSRunningApplication(processIdentifier: $0) } }

    /// Both the app and the field are known and still have the focus. An unknown field never counts:
    /// pasting without asking needs certainty.
    var isFocused: Bool {
        guard let field, let now = Self.current().field else { return false }
        return isAppFocused && CFEqual(field, now)
    }

    /// Enough only after the user clicked Replace, in apps that don't report their fields.
    var isAppFocused: Bool { processID != nil && Self.current().processID == processID }

    func focusField() {
        guard let field else { return }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
}
