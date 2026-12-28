import AppKit

extension NSAttributedString.Key {
    static let formula = NSAttributedString.Key("com.hansel.blyp.formula")
}

/// Marks the characters of one formula. Two formulas side by side have two marks.
final class FormulaMark: NSObject {
    let plain: String
    /// Of the text around it.
    let font: NSFont

    init(plain: String, font: NSFont) { (self.plain, self.font) = (plain, font) }
}

/// Blocks as attributed text, for the popup and for RTF.
enum DocumentRenderer {
    /// `lastBlock` is where the last block starts: while streaming, only text from there on can still change.
    static func render(_ document: RichDocument, fontSize: Double, color: NSColor?) -> (text: NSAttributedString, lastBlock: Int) {
        let out = NSMutableAttributedString()
        var lastBlock = 0
        for (index, block) in document.blocks.enumerated() {
            // A table ends its own last cell with a newline.
            if index > 0, !out.string.hasSuffix("\n") {
                var attributes = out.attributes(at: out.length - 1, effectiveRange: nil)
                if let formula = attributes.removeValue(forKey: .formula) as? FormulaMark {
                    attributes[.font] = formula.font
                    attributes[.baselineOffset] = nil
                }
                out.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            lastBlock = out.length
            let endsList = index + 1 == document.blocks.count || !document.blocks[index + 1].isItem
            append(block, to: out, fontSize: fontSize, color: color, isLoose: !block.isItem || endsList, isAfterTable: index > 0 && isTable(document.blocks[index - 1]))
        }
        return (out, lastBlock)
    }

    private static func isTable(_ block: RichDocument.Block) -> Bool { if case .table = block.kind { true } else { false } }

    private static func append(_ block: RichDocument.Block, to out: NSMutableAttributedString,
                               fontSize: Double, color: NSColor?, isLoose: Bool, isAfterTable: Bool) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = isLoose ? fontSize * 0.6 : 2
        if isAfterTable { style.paragraphSpacingBefore = fontSize * 0.6 }
        let quoteIndent = CGFloat(block.quote) * fontSize * 1.2
        style.firstLineHeadIndent = quoteIndent
        style.headIndent = quoteIndent

        switch block.kind {
        case .paragraph:
            out.append(text(block.spans, size: fontSize, color: color, style: style))
        case .heading(let level):
            let scale = [1.45, 1.28, 1.14][min(level, 3) - 1]
            style.headerLevel = level
            style.paragraphSpacing = fontSize * 0.4
            out.append(text(block.spans, size: (fontSize * scale).rounded(), color: color, style: style, isBold: true))
        case .item(let level, let number):
            let step = fontSize * 1.7
            let start = quoteIndent + step * CGFloat(level)
            style.firstLineHeadIndent = start
            style.headIndent = start + step
            style.tabStops = [NSTextTab(textAlignment: .left, location: start + step * 0.25),
                              NSTextTab(textAlignment: .left, location: start + step)]
            style.defaultTabInterval = step
            style.textLists = (0...level).map { depth in
                let isOwn = depth == level
                let list = NSTextList(markerFormat: isOwn && number != nil ? .decimal : .disc, options: 0)
                if isOwn, let number { list.startingItemNumber = number }
                return list
            }
            out.append(text([.init(text: "\t" + (number.map { "\($0)." } ?? "•") + "\t")] + block.spans,
                            size: fontSize, color: color, style: style))
        case .code(let code):
            var attributes = attributes(size: fontSize, color: color, style: style)
            attributes[.font] = NSFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
            out.append(NSAttributedString(string: code.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attributes))
        case .table(let rows):
            let table = NSTextTable()
            table.numberOfColumns = rows[0].count
            table.collapsesBorders = true
            table.setContentWidth(98, type: .percentageValueType)
            for (row, cells) in rows.enumerated() {
                for (column, spans) in cells.enumerated() {
                    let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                    cell.setWidth(1, type: .absoluteValueType, for: .border)
                    cell.setWidth(4, type: .absoluteValueType, for: .padding)
                    cell.setBorderColor(.separatorColor)
                    let cellStyle = NSMutableParagraphStyle()
                    cellStyle.lineSpacing = 1
                    cellStyle.textBlocks = [cell]
                    out.append(text(spans + [.init(text: "\r")], size: fontSize - 1, color: color, style: cellStyle, isBold: row == 0))
                }
            }
        }
    }

    /// For RTF: subscripts and superscripts as such, which other apps make smaller themselves.
    static func withRealScripts(_ text: NSAttributedString) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.formula, in: NSRange(location: 0, length: text.length)) { mark, range, _ in
            guard let mark = mark as? FormulaMark else { return }
            text.enumerateAttribute(.baselineOffset, in: range) { shift, range, _ in
                guard let shift = shift as? Double else { return }
                out.removeAttribute(.baselineOffset, range: range)
                out.addAttributes([.superscript: shift > 0 ? 1 : -1, .font: mark.font], range: range)
            }
            out.removeAttribute(.formula, range: range)
        }
        return out
    }

    private static func attributes(size: Double, color: NSColor?, style: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: style]
        attributes[.foregroundColor] = color
        return attributes
    }

    /// Subscripts and superscripts, as parts of the text size. Measured from 12 to 22 pt: a larger font
    /// or shift moves the lines apart, up to 3 pt each.
    private static let scriptScale = 0.65, superscriptShift = 0.3, subscriptShift = -0.1

    static func text(_ spans: [RichDocument.Span], size: Double, color: NSColor?,
                     style: NSParagraphStyle, isBold: Bool = false, lineBreak: String = "\u{2028}") -> NSAttributedString {
        let out = NSMutableAttributedString()
        for span in spans {
            var attributes = attributes(size: size, color: color, style: style)
            var font = span.code ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: span.bold || isBold ? .bold : .regular)
                : NSFont.systemFont(ofSize: size, weight: span.bold || isBold ? .bold : .regular)
            if span.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            attributes[.font] = font
            if let link = span.link, let url = URL(string: link) { attributes[.link] = url }
            if let symbol = span.symbol {
                attributes[.formula] = FormulaMark(plain: symbol.plain, font: font)
                for run in symbol.runs {
                    var attributes = attributes
                    if run.script != 0 {
                        attributes[.font] = NSFont(descriptor: font.fontDescriptor, size: size * scriptScale) ?? font
                        attributes[.baselineOffset] = size * (run.script > 0 ? superscriptShift : subscriptShift)
                    }
                    out.append(NSAttributedString(string: run.text, attributes: attributes))
                }
                continue
            }
            // A line break inside a block isn't a new paragraph; "\r" marks the end of a table cell.
            let string = span.text.replacingOccurrences(of: "\n", with: lineBreak).replacingOccurrences(of: "\r", with: "\n")
            out.append(NSAttributedString(string: string, attributes: attributes))
        }
        return out
    }
}

/// Blocks as clean HTML for the clipboard, without fonts or colors so the target app keeps its own.
nonisolated enum HTMLWriter {
    static func string(_ document: RichDocument) -> String {
        var out = "<meta charset=\"utf-8\">"
        // A single paragraph is pasted into the middle of a line, not as a paragraph of its own.
        if document.blocks.count == 1, document.blocks[0].kind == .paragraph, document.blocks[0].quote == 0 {
            return out + inline(document.blocks[0].spans)
        }
        var lists: [String] = [], quote = 0
        func closeLists(to count: Int) {
            while lists.count > count { out += "</li></\(lists.removeLast())>" }
        }
        for block in document.blocks {
            if block.quote != quote || !block.isItem { closeLists(to: 0) }
            while quote < block.quote { out += "<blockquote>"; quote += 1 }
            while quote > block.quote { out += "</blockquote>"; quote -= 1 }
            switch block.kind {
            case .paragraph: out += "<p>\(inline(block.spans))</p>"
            case .heading(let level): out += "<h\(level)>\(inline(block.spans))</h\(level)>"
            case .item(let level, let number):
                let tag = number == nil ? "ul" : "ol"
                closeLists(to: level + 1)
                if lists.count == level + 1, lists[level] != tag { closeLists(to: level) }
                if lists.count == level + 1 {
                    out += "</li>"
                } else {
                    out += number.map { $0 == 1 ? "<ol>" : "<ol start=\"\($0)\">" } ?? "<ul>"
                    lists.append(tag)
                }
                out += "<li>" + inline(block.spans)
            case .code(let code): out += "<pre><code>\(escape(code))</code></pre>"
            case .table(let rows):
                out += "<table border=\"1\" style=\"border-collapse:collapse\">" + rows.map { row in
                    "<tr>" + row.map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
                }.joined() + "</table>"
            }
        }
        closeLists(to: 0)
        return out + String(repeating: "</blockquote>", count: quote)
    }

    private static func inline(_ spans: [RichDocument.Span]) -> String {
        spans.map { span in
            var text = escape(span.text).replacingOccurrences(of: "\n", with: "<br>")
            if let symbol = span.symbol {
                text = symbol.runs.map { run in
                    let tag = run.script < 0 ? "sub" : "sup"
                    return run.script == 0 ? escape(run.text) : "<\(tag)>\(escape(run.text))</\(tag)>"
                }.joined()
            }
            if span.code { text = "<code>\(text)</code>" }
            if span.italic { text = "<em>\(text)</em>" }
            if span.bold { text = "<strong>\(text)</strong>" }
            if let link = span.link { text = "<a href=\"\(escape(link))\">\(text)</a>" }
            return text
        }.joined()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
