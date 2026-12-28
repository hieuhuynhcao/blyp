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
    /// And for bringing the app back, which would disturb whoever uses the Mac.
    static var bringToFrontOverride: (() -> Void)?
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

    var hasQuit: Bool { processID != nil && app?.isTerminated ?? true }

    /// Both the app and the field are known and still have the focus. An unknown field never counts:
    /// pasting without asking needs certainty.
    var isFocused: Bool {
        guard let field, let now = Self.current().field else { return false }
        return isAppFocused && CFEqual(field, now)
    }

    /// Enough only after the user clicked Replace, in apps that don't report their fields.
    var isAppFocused: Bool { processID != nil && Self.current().processID == processID }

    /// An app that doesn't report its fields can only be recognized as a whole.
    var hasFocus: Bool { field == nil ? isAppFocused : isFocused }

    /// Brings the app and the field's window back and waits until they really have the focus, which can take a second
    /// when the screen changes to another Space. Stops early if the user goes somewhere else meanwhile.
    func takeBackFocus(whileWaiting: () -> Void) async -> Bool {
        let before = Self.current().processID, start = ContinuousClock.now
        var hasArrived = false, triedLaunchServices = false
        // Also when the app is in front with another of its windows.
        if !hasFocus {
            guard bringToFront() else { return false }
        }
        while true {
            whileWaiting()
            if hasFocus { return true }
            let front = Self.current().processID, elapsed = start.duration(to: .now)
            if front == processID {
                hasArrived = true
                focusField()
            } else if hasArrived || (front != nil && front != before) {
                return false
            } else if !triedLaunchServices, elapsed > .milliseconds(400) {
                triedLaunchServices = true
                openRunningApp()
            }
            guard elapsed < .milliseconds(1500) else { return false }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// Through Accessibility: macOS ignores `NSRunningApplication.activate()` from an app that isn't active itself,
    /// and Blyp's popup never makes it active. False when the app has quit.
    private func bringToFront() -> Bool {
#if DEBUG
        if Self.currentOverride != nil {
            guard app != nil else { return false }
            Self.bringToFrontOverride?()
            return true
        }
#endif
        guard let app, !app.isTerminated else { return false }
        var window: AnyObject?
        if let field, AXUIElementCopyAttributeValue(field, kAXWindowAttribute as CFString, &window) == .success, let window {
            AXUIElementSetAttributeValue(window as! AXUIElement, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window as! AXUIElement, kAXRaiseAction as CFString)
        }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return true
    }

    /// The other way, for apps that ignore the first. Never starts an app that has quit.
    private func openRunningApp() {
#if DEBUG
        if Self.currentOverride != nil { return }
#endif
        guard let app, !app.isTerminated, let url = app.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func focusField() {
        guard let field else { return }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    }
}
