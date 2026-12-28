//
//  SelectionCapture.swift
//  TypeTide
//
//  取词：优先 AX kAXSelectedText，兜底模拟 ⌘C 复制并还原剪贴板。
//

import ApplicationServices
import AppKit

/// 改写模式抓取的上下文
struct RewriteCapture {
    let text: String
    /// Structure of the text, when it was copied with formatting.
    let document: RichDocument?
    /// true = 取的是整个输入框（替换时需先全选）；false = 取的是当前选区
    let isWholeField: Bool
    let element: AXUIElement?
    let selectedRange: CFRange?
    let method: CaptureMethod
}

enum CaptureMethod: String {
    case accessibility
    case clipboardFallback
}

/// A snapshot lets the rewrite decision be tested without granting Accessibility.
struct RewriteCaptureContext {
    var element: AXUIElement? = nil
    var selectedText: String? = nil
    var selectedRange: CFRange? = nil
    var value: String? = nil
    var isEditable = false
    var isProtected = false
}

struct ClipboardCaptureOperations {
    var press: (CGKeyCode) -> Bool
    var hasFocus: () -> Bool
    var restoreSelection: () -> Void
}

enum SelectionCapture {

    // MARK: 读模式：拿到选中的文字

    struct Selection {
        let text: String
        let document: RichDocument?
        let element: AXUIElement?
        let range: CFRange?
    }

    /// 读模式取词。Only after a shortcut or a click: it may press ⌘C.
    /// Keeping formatting needs a copy, because Accessibility gives plain text only.
    @MainActor
    static func readSelection(keepsFormatting: Bool = AppSettings.keepsFormatting) async -> Selection? {
        let element = focusedElement()
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let role = element.flatMap { axString($0, kAXRoleAttribute) }
        guard element.flatMap({ axString($0, kAXSubroleAttribute) }) != kAXSecureTextFieldSubrole else {
            recordCapture(outcome: "failure", method: nil, characterCount: nil)
            return nil
        }
        let range = element.flatMap { axSelectedRange($0) }
        let selected = element.flatMap { axSelectedText($0) }.flatMap { isBlank($0) ? nil : $0 }
        let canCopy = !isSelectionEmpty(role: role, range: range, selectedText: selected, value: element.flatMap { axValue($0) })

        if canCopy, keepsFormatting || selected == nil,
           let copied = await copyViaPasteboard(keepsFormatting: keepsFormatting), !isBlank(copied.text) {
            recordCapture(outcome: "success", method: .clipboardFallback, characterCount: copied.text.count)
            return Selection(text: copied.text, document: documentForReading(copied, from: app), element: element, range: range)
        }
        if let selected {
            recordCapture(outcome: "success", method: .accessibility, characterCount: selected.count)
            return Selection(text: selected, document: nil, element: element, range: range)
        }
        recordCapture(outcome: "failure", method: nil, characterCount: nil)
        return nil
    }

    /// Preview copies every line of a PDF as a paragraph. Its plain text can be joined into sentences again,
    /// which is worth more than its bold words.
    static func documentForReading(_ captured: CapturedText, from app: String?) -> RichDocument? {
        app == "com.apple.Preview" ? nil : captured.document
    }

    /// True only when Accessibility is sure nothing is selected; then ⌘C could copy a whole line in a code editor.
    /// An editor that reports an empty value isn't telling the truth about its selection either.
    static func isSelectionEmpty(role: String?, range: CFRange?, selectedText: String?, value: String?) -> Bool {
        canSelectWholeField(role: role, subrole: nil) && range?.length == 0
            && (selectedText ?? "").isEmpty && !(value ?? "").isEmpty
    }

    /// True only when the element clearly can't take a paste, such as the text of a web page.
    static func isReadOnly(_ element: AXUIElement?) -> Bool {
        guard let element else { return false }
        return isReadOnly(role: axString(element, kAXRoleAttribute), canSetText: canSetText(element))
    }

    /// True only when the app says its text can be changed.
    static func canSetText(_ element: AXUIElement?) -> Bool {
        guard let element else { return false }
        return [kAXValueAttribute, kAXSelectedTextAttribute].contains { attribute in
            var settable: DarwinBoolean = false
            return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
        }
    }

    static func isReadOnly(role: String?, canSetText: Bool) -> Bool {
        !canSetText && ["AXWebArea", kAXStaticTextRole, kAXImageRole, "AXLink", "AXHeading"].contains(role)
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    // MARK: 写模式：拿到选区或整个输入框

    @MainActor
    static func captureForRewrite() async -> RewriteCapture? {
        var context = RewriteCaptureContext()
        if let element = focusedElement() {
            context.element = element
            context.selectedText = axSelectedText(element)
            context.selectedRange = axSelectedRange(element)
            context.value = axValue(element)
            let role = axString(element, kAXRoleAttribute)
            let subrole = axString(element, kAXSubroleAttribute)
            context.isProtected = subrole == kAXSecureTextFieldSubrole
            context.isEditable = canSelectWholeField(role: role, subrole: subrole)
        }
        let capture = await captureForRewrite(context: context, prefersCopy: AppSettings.keepsFormatting) { selectAll in
            await copyViaPasteboard(selectAll: selectAll, element: context.element)
        }
        recordCapture(outcome: capture == nil ? "failure" : "success",
                      method: capture?.method, characterCount: capture?.text.count)
        return capture
    }

    @MainActor
    static func captureForRewrite(context: RewriteCaptureContext, prefersCopy: Bool = false,
                                  copy: (Bool) async -> CapturedText?) async -> RewriteCapture? {
        guard !context.isProtected, !Task.isCancelled else { return nil }
        func capture(_ captured: CapturedText?, wholeField: Bool, method: CaptureMethod) -> RewriteCapture? {
            guard let captured, !isBlank(captured.text) else { return nil }
            return RewriteCapture(text: captured.text, document: captured.document, isWholeField: wholeField, element: context.element,
                                  selectedRange: wholeField ? nil : context.selectedRange, method: method)
        }
        let selectedText = context.selectedText.map { CapturedText(text: $0) }
        let value = context.value.map { CapturedText(text: $0) }
        if prefersCopy {
            // Formatting needs a copy; plain Accessibility text below is the fallback.
            if context.selectedRange?.length == 0 {
                if context.isEditable, let whole = capture(await copy(true), wholeField: true, method: .clipboardFallback) { return whole }
            } else if selectedText.map({ !isBlank($0.text) }) ?? false,
                      let selected = capture(await copy(false), wholeField: false, method: .clipboardFallback) {
                return selected
            }
            guard !Task.isCancelled else { return nil }
        }
        if (context.selectedRange?.length ?? 1) > 0,
           let selected = capture(selectedText, wholeField: false, method: .accessibility) {
            return selected
        }
        // A known selection must never silently expand to the entire editor.
        if let range = context.selectedRange, range.length > 0 {
            return capture(await copy(false), wholeField: false, method: .clipboardFallback)
        }
        if let whole = capture(value, wholeField: true, method: .accessibility) {
            return whole
        }
        // Unknown AX selection information can still hide a user-selected range.
        if context.selectedRange == nil,
           let selected = capture(await copy(false), wholeField: false, method: .clipboardFallback) {
            return selected
        }
        guard context.isEditable, !Task.isCancelled else { return nil }
        return capture(await copy(true), wholeField: true, method: .clipboardFallback)
    }

    static func canSelectWholeField(role: String?, subrole: String?) -> Bool {
        guard subrole != kAXSecureTextFieldSubrole else { return false }
        return role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole
    }

    static func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: - AX helpers

    static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused)
        guard err == .success, let element = focused else { return nil }
        return (element as! AXUIElement)
    }

    static func axSelectedText(_ element: AXUIElement) -> String? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value)
        guard err == .success else { return nil }
        return value as? String
    }

    static func axValue(_ element: AXUIElement) -> String? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        guard err == .success else { return nil }
        return value as? String
    }

    static func axSelectedRange(_ element: AXUIElement) -> CFRange? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard err == .success, let value else { return nil }
        var range = CFRange()
        if AXValueGetValue(value as! AXValue, .cfRange, &range) {
            return range
        }
        return nil
    }

    // MARK: - 模拟复制兜底

    @MainActor
    static func copyViaPasteboard(selectAll: Bool = false, element: AXUIElement? = nil,
                                  keepsFormatting: Bool = AppSettings.keepsFormatting) async -> CapturedText? {
        let originalRange = element.flatMap { axSelectedRange($0) }
        let originalPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let hasFocus = {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == originalPID else { return false }
            guard let element else { return true }
            guard let focused = focusedElement() else { return false }
            return CFEqual(element, focused)
        }
        let operations = ClipboardCaptureOperations(
            press: { Keyboard.press($0, command: true) },
            hasFocus: hasFocus,
            restoreSelection: {
                guard hasFocus() else { return }
                if let element, var range = originalRange,
                   let value = AXValueCreate(.cfRange, &range),
                   AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success {
                    return
                }
                // Some web editors do not expose a restorable AX range.
                Keyboard.press(Keyboard.rightArrowKey)
            })
        return await copyViaPasteboard(selectAll: selectAll, pasteboard: .general, operations: operations,
                                       keepsFormatting: keepsFormatting)
    }

    @MainActor
    static func copyViaPasteboard(selectAll: Bool, pasteboard: NSPasteboard,
                                  operations: ClipboardCaptureOperations,
                                  keepsFormatting: Bool = true) async -> CapturedText? {
        let saved = PasteboardHelper.snapshot(from: pasteboard)
        // Follows our own copy only: anything newer belongs to the user.
        var ownCount = pasteboard.changeCount
        let originalCount = ownCount
        defer {
            if ownCount != originalCount { PasteboardHelper.restore(saved, to: pasteboard, ifUnchangedSince: ownCount) }
        }
        guard !Task.isCancelled, operations.hasFocus() else { return nil }
        if selectAll {
            guard operations.press(Keyboard.aKey) else { return nil }
        }
        defer { if selectAll { operations.restoreSelection() } }
        do {
            if selectAll { try await Task.sleep(for: .milliseconds(40)) }
            guard !Task.isCancelled, operations.hasFocus() else { return nil }
            let beforeCount = pasteboard.changeCount
            guard operations.press(Keyboard.cKey) else { return nil }
            for _ in 0..<20 {
                // Once ⌘C is sent the copy will arrive, so wait for it even when cancelled, to undo it.
                if Task.isCancelled { await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value }
                else { try? await Task.sleep(for: .milliseconds(20)) }
                if pasteboard.changeCount != beforeCount {
                    ownCount = pasteboard.changeCount
                    guard !Task.isCancelled, operations.hasFocus() else { return nil }
                    return CapturedText(pasteboard: pasteboard, keepsFormatting: keepsFormatting)
                }
            }
        } catch { return nil }
        return nil
    }

    private static func recordCapture(outcome: String, method: CaptureMethod?, characterCount: Int?) {
        let event = DiagnosticEvent(
            name: .selectionCapture,
            outcome: outcome,
            captureMethod: method?.rawValue,
            inputCharacterCount: characterCount
        )
        Task { await LocalDiagnostics.shared.record(event) }
    }
}
