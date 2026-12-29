import AppKit
import SwiftUI

/// Selectable, scrolling text. Streamed text is appended to the storage instead of
/// laying the whole translation out again.
struct TranslationTextView: NSViewRepresentable {
    let text: FormattedText
    let fontSize: Double
    let color: NSColor
    let label: String
    /// Another owner means another text, which is read from its start.
    var owner: ObjectIdentifier?

    final class Coordinator {
        var text = ""
        var isMarkdown = false
        var hasFormulas = false
        /// Where the last Markdown block starts; earlier blocks don't change while text is appended.
        var lastBlock = 0
        var fontSize = 0.0
        var color: NSColor?
        var owner: ObjectIdentifier?
    }

    /// Lets a drag select text even when the panel isn't the key window yet.
    private final class TextView: NSTextView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // NSTextView ends a resize with the first character against the edge, which
        // scrolls the top inset away. Stay at the very top if we were there.
        // Not only a drag resizes it: with a mouse, macOS shows a scroller that takes room from the text.
        override func setFrameSize(_ newSize: NSSize) {
            let clip = enclosingScrollView?.contentView
            let isAtTop = clip.map { $0.bounds.minY <= 0 } ?? false
            super.setFrameSize(newSize)
            if isAtTop, let clip, clip.bounds.minY > 0 { clip.scroll(to: .zero) }
        }

        private var wasAtTop = false

        /// Copies without the popup's text color, which would be white in dark mode.
        override func copy(_ sender: Any?) {
            guard let storage = textStorage, selectedRange().length > 0 else { return }
            var hasScripts = false
            storage.enumerateAttribute(.baselineOffset, in: selectedRange()) { shift, _, _ in hasScripts = hasScripts || shift != nil }
            FormattedText.write(selectedRange(), of: storage, to: .general,
                                keepsFormatting: copiesFormatting || (hasScripts && AppSettings.keepsFormatting))
        }
        var copiesFormatting = false

        override func viewWillStartLiveResize() {
            wasAtTop = visibleRect.minY <= 0
            super.viewWillStartLiveResize()
        }

        override func viewDidEndLiveResize() {
            super.viewDidEndLiveResize()
            if wasAtTop { enclosingScrollView?.contentView.scroll(to: .zero) }
        }
    }

    static func attributes(fontSize: Double, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        return [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    static func height(of text: FormattedText, fontSize: Double, width: CGFloat) -> CGFloat {
        let inset = Theme.Popup.textInset
        let size = NSSize(width: width - inset.width * 2, height: .greatestFiniteMagnitude)
        let height: CGFloat
        if text.isMarkdown || text.formulaSpans != nil {
            // Tables are only measured correctly by a layout manager.
            let storage = NSTextStorage(attributedString: text.attributed(fontSize: fontSize, color: nil))
            let layout = NSLayoutManager(), container = NSTextContainer(size: size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: container)
            height = layout.usedRect(for: container).height
        } else {
            height = NSAttributedString(string: text.visible, attributes: attributes(fontSize: fontSize, color: .black))
                .boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        }
        return ceil(height) + inset.height * 2 + 2
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = TextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = Theme.Popup.textInset
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = .width

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? TextView, let storage = textView.textStorage else { return }
        let old = context.coordinator
        let visible = text.visible, hasFormulas = text.formulaSpans != nil
        let attributes = Self.attributes(fontSize: fontSize, color: color)
        let isNew = owner != old.owner
        let extendsOld = !isNew && !old.text.isEmpty && visible.hasPrefix(old.text)
            && text.isMarkdown == old.isMarkdown && color == old.color
        textView.copiesFormatting = text.isMarkdown

        if let document = text.document {
            guard visible != old.text || !extendsOld || fontSize != old.fontSize else { return }
            let new = DocumentRenderer.render(document, fontSize: fontSize, color: color)
            let start = extendsOld && fontSize == old.fontSize ? min(old.lastBlock, storage.length, new.text.length) : 0
            storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                      with: new.text.attributedSubstring(from: NSRange(location: start, length: new.text.length - start)))
            old.lastBlock = new.lastBlock
            didReplaceText()
        } else if extendsOld, hasFormulas || old.hasFormulas {
            let new = text.attributed(fontSize: fontSize, color: color)
            let start = fontSize == old.fontSize ? (storage.string.commonPrefix(with: new.string, options: .literal) as NSString).length : 0
            if start < max(storage.length, new.length) {
                let isAppending = start == storage.length
                storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                          with: new.attributedSubstring(from: NSRange(location: start, length: new.length - start)))
                if !isAppending { didReplaceText() }
            }
        } else if extendsOld {
            let added = String(visible.dropFirst(old.text.count))
            if !added.isEmpty { storage.append(NSAttributedString(string: added, attributes: attributes)) }
            if fontSize != old.fontSize {
                storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
        } else {
            storage.setAttributedString(text.attributed(fontSize: fontSize, color: color))
            didReplaceText()
        }

        func didReplaceText() {
            // AppKit only redraws the new lines, so a longer old text would stay visible right below them.
            textView.needsDisplay = true
            if color != old.color || isNew {
                // The insertion point follows new text; keep the reader at the start.
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                scroll.contentView.scroll(to: .zero)
            }
        }
        old.text = visible
        old.hasFormulas = hasFormulas
        old.isMarkdown = text.isMarkdown
        old.fontSize = fontSize
        old.color = color
        old.owner = owner
        textView.setAccessibilityLabel(label)
    }
}
