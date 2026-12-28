import AppKit
import ApplicationServices

/// Where a popup's text came from. The popup can stay open for a long time, so before Replace pastes,
/// the same app, field and text must still be there.
@MainActor
struct ReplaceSource {
    let target: RewriteTarget
    /// The text as it was captured.
    let original: String
    let isWholeField: Bool
    /// Kept from the start, because an app that has quit no longer tells.
    let appName: String?
    /// The same text as Accessibility gives it; nil when the app doesn't, or gives something else.
    private let reported: String?

#if DEBUG
    /// Tests stand in for the text in the source app.
    static var currentTextOverride: (() -> String?)?
    static var appNameOverride: String?
#endif

    init(target: RewriteTarget, original: String, isWholeField: Bool) {
        self.target = target
        self.original = original
        self.isWholeField = isWholeField
#if DEBUG
        appName = Self.appNameOverride ?? target.app?.localizedName
#else
        appName = target.app?.localizedName
#endif
        let text = Self.reportedText(in: target.field, isWholeField: isWholeField)
        func letters(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber } }
        reported = text.flatMap { letters($0) == letters(original) ? $0 : nil }
    }

    /// Ask with the popup out of the way: the source app needs the keyboard focus.
    func isUnchanged() async -> Bool {
        guard hasFocus else { return false }
#if DEBUG
        if let currentTextOverride = Self.currentTextOverride { return currentTextOverride() == original }
        if TextReplacer.replacementOverride != nil { return true }   // such a test has no source app at all
#endif
        if let reported, let now = Self.reportedText(in: target.field, isWholeField: isWholeField) { return now == reported }
        // The app doesn't say what is selected, so copy it again. This puts the clipboard back.
        let copied = await SelectionCapture.copyViaPasteboard(selectAll: isWholeField, element: target.field, keepsFormatting: false)
        return copied?.text == original && hasFocus
    }

    /// Nil when that can't be told: the focus is elsewhere, or the app doesn't report its text.
    func isOriginalStillThere() -> Bool? {
        guard hasFocus else { return nil }
#if DEBUG
        if let currentTextOverride = Self.currentTextOverride { return currentTextOverride().map { $0 == original } }
#endif
        guard let reported, let now = Self.reportedText(in: target.field, isWholeField: isWholeField) else { return nil }
        return now == reported
    }

    var hasFocus: Bool { target.hasFocus }

    private static func reportedText(in field: AXUIElement?, isWholeField: Bool) -> String? {
        field.flatMap { isWholeField ? SelectionCapture.axValue($0) : SelectionCapture.axSelectedText($0) }
    }
}
