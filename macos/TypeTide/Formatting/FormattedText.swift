import AppKit

/// A translation as the service returns it: plain text, or the app's Markdown when the source had formatting.
struct FormattedText {
    let string: String
    var isMarkdown = false
    /// What an LLM translated: formulas it added are shown as symbols. Nil leaves "$…$" alone.
    var source: SymbolSource?
    /// More text is coming, so an unfinished formula at the end is left out.
    var isPartial = false

    /// The text that can be shown now, still in LaTeX.
    var visible: String {
        guard isPartial, let source else { return string }
        return SymbolScanner.settled(string, source: source)
    }

    /// Nil for plain text. The text came from a model, so links are checked again.
    var document: RichDocument? {
        guard isMarkdown else { return nil }
        func safe(_ spans: [RichDocument.Span]) -> [RichDocument.Span] {
            spans.flatMap { var span = $0; span.link = RichDocument.safeLink(span.link); return reading(span) }
        }
        var document = Markdown.document(visible)
        for index in document.blocks.indices {
            document.blocks[index].spans = safe(document.blocks[index].spans)
            if case .table(let rows) = document.blocks[index].kind { document.blocks[index].kind = .table(rows.map { $0.map(safe) }) }
        }
        return document
    }

    /// Plain text with formulas as one paragraph; nil for Markdown, or when there is no formula.
    var formulaSpans: [RichDocument.Span]? {
        guard !isMarkdown else { return nil }
        let spans = reading(.init(text: visible))
        return spans.contains { $0.symbol != nil } ? spans : nil
    }

    /// The span with its formulas as spans of their own.
    private func reading(_ span: RichDocument.Span) -> [RichDocument.Span] {
        guard let source, !span.code else { return [span] }
        return SymbolScanner.scan(span.text, source: source).map { piece in
            var span = span
            switch piece {
            case .text(let text): span.text = text
            case .formula(let formula): (span.text, span.symbol) = (formula.plain, formula)
            }
            return span
        }
    }

    var plain: String { document?.plainText ?? formulaSpans?.map(\.text).joined() ?? visible }

    /// What the popup shows.
    func attributed(fontSize: Double, color: NSColor?) -> NSAttributedString {
        if let document { return DocumentRenderer.render(document, fontSize: fontSize, color: color).text }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        return DocumentRenderer.text(formulaSpans ?? [.init(text: visible)], size: fontSize, color: color, style: style, lineBreak: "\n")
    }

    /// HTML, RTF and plain text together, so the target app picks the best one it knows.
    func write(to pasteboard: NSPasteboard, plainOnly: Bool = false) {
        let item = NSPasteboardItem()
        if !plainOnly, let document {
            item.setString(HTMLWriter.string(document), forType: .html)
            let text = DocumentRenderer.render(document, fontSize: 13, color: nil).text
            if let rtf = text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]) {
                item.setData(rtf, forType: .rtf)
            }
        }
        item.setString(plain, forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}

/// Copied text, with its structure when the source app offered one worth keeping.
struct CapturedText: Equatable, ExpressibleByStringLiteral {
    let text: String
    var document: RichDocument?

    init(text: String, document: RichDocument? = nil) {
        self.text = text
        self.document = document
    }

    init(stringLiteral value: String) { self.init(text: value) }

    init?(pasteboard: NSPasteboard, keepsFormatting: Bool) {
        let plain = pasteboard.string(forType: .string)
        let document = keepsFormatting ? Self.document(on: pasteboard, plain: plain) : nil
        guard let text = plain ?? document?.plainText else { return nil }
        self.init(text: text, document: document)
    }

    private static func document(on pasteboard: NSPasteboard, plain: String?) -> RichDocument? {
        // VS Code's HTML only carries syntax colors and loses indentation.
        if pasteboard.types?.contains(where: { $0.rawValue.hasPrefix("vscode-") || $0.rawValue == "org.chromium.web-custom-data"
            && pasteboard.data(forType: $0).map { mentionsVSCode($0) } == true }) == true { return nil }
        let readers: [() -> RichDocument?] = [
            { pasteboard.string(forType: .html).flatMap { HTMLReader.document($0) } },
            { pasteboard.data(forType: .rtf).flatMap { RTFReader.document($0) } }
        ]
        for read in readers {
            if let document = read(), document.hasFormatting, document.hasTextOutsideCode,
               plain.map({ says(document.plainText, theSameAs: $0) }) ?? true { return document }
        }
        return nil
    }

    private static func mentionsVSCode(_ data: Data) -> Bool {
        data.range(of: Data("vscode-editor-data".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })) != nil
    }

    /// Guards against rich data that hides or adds text compared with what the user sees.
    private static func says(_ first: String, theSameAs second: String) -> Bool {
        let counts = [first, second].map { $0.count(where: { $0.isLetter || $0.isNumber }) }
        return Double(abs(counts[0] - counts[1])) <= 12 + Double(counts[1]) * 0.15
    }
}
