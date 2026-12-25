import AppKit
import SwiftUI

/// Selectable, scrolling text. Streamed text is appended to the storage instead of
/// laying the whole translation out again.
struct TranslationTextView: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let color: NSColor
    let label: String

    final class Coordinator {
        var text = ""
        var fontSize = 0.0
        var color: NSColor?
    }

    /// Lets a drag select text even when the panel isn't the key window yet.
    private final class TextView: NSTextView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // NSTextView ends a resize with the first character against the edge, which
        // scrolls the top inset away. Stay at the very top if we were there.
        private var wasAtTop = false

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

    static func height(of text: String, fontSize: Double, width: CGFloat) -> CGFloat {
        let inset = Theme.Popup.textInset
        let bounds = NSAttributedString(string: text, attributes: attributes(fontSize: fontSize, color: .black))
            .boundingRect(with: NSSize(width: width - inset.width * 2, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(bounds.height) + inset.height * 2 + 2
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
        guard let textView = scroll.documentView as? NSTextView, let storage = textView.textStorage else { return }
        let old = context.coordinator
        let attributes = Self.attributes(fontSize: fontSize, color: color)

        if !old.text.isEmpty, text.hasPrefix(old.text), color == old.color {
            let added = String(text.dropFirst(old.text.count))
            if !added.isEmpty { storage.append(NSAttributedString(string: added, attributes: attributes)) }
            if fontSize != old.fontSize {
                storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
        } else {
            storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            if color != old.color {
                // The insertion point follows new text; keep the reader at the start.
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                scroll.contentView.scroll(to: .zero)
            }
        }
        old.text = text
        old.fontSize = fontSize
        old.color = color
        textView.setAccessibilityLabel(label)
    }
}
