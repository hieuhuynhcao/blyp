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
    /// The same text as Accessibility gives it; nil when the app doesn't, or gives something else.
    private let reported: String?

#if DEBUG
    /// Tests stand in for the text in the source app.
    static var currentTextOverride: (() -> String?)?
#endif

    init(target: RewriteTarget, original: String, isWholeField: Bool) {
        self.target = target
        self.original = original
        self.isWholeField = isWholeField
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

    /// An app that doesn't report its fields can only be recognized as a whole; the text is still compared.
    var hasFocus: Bool { target.field == nil ? target.isAppFocused : target.isFocused }

    private static func reportedText(in field: AXUIElement?, isWholeField: Bool) -> String? {
        field.flatMap { isWholeField ? SelectionCapture.axValue($0) : SelectionCapture.axSelectedText($0) }
    }
}
