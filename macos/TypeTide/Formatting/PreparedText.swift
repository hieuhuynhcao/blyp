import Foundation

/// Stand-ins for content that must not change: code and URLs.
nonisolated struct Placeholders: Equatable, Sendable {
    private(set) var values: [Int: String] = [:]
    private let source: String
    private var next = 1

    init(avoiding source: String) { self.source = source }

    mutating func token(for value: String) -> String {
        while source.contains("⟦\(next)⟧") { next += 1 }
        defer { next += 1 }
        values[next] = value
        return "⟦\(next)⟧"
    }

    /// Known tokens in the order they appear.
    func tokens(in text: String) -> [Int] {
        text.matches(of: /⟦\s*(\d+)\s*⟧/).compactMap { Int($0.1) }.filter { values[$0] != nil }
    }

    func restore(_ text: String) -> String {
        guard !values.isEmpty else { return text }
        return text.replacing(/⟦\s*(\d+)\s*⟧/) { match in
            Int(match.1).flatMap { values[$0] } ?? String(match.0)
        }
    }
}

/// Restores placeholders in streamed text, holding back one that is only half received.
nonisolated struct StreamRestorer {
    let placeholders: Placeholders
    private var held = ""

    init(_ placeholders: Placeholders) { self.placeholders = placeholders }

    mutating func add(_ delta: String) -> String {
        let text = held + delta
        held = ""
        guard let open = text.lastIndex(of: "⟦"), !text[open...].contains("⟧"), text[open...].count < 12 else {
            return placeholders.restore(text)
        }
        held = String(text[open...])
        return placeholders.restore(String(text[..<open]))
    }

    mutating func finish() -> String {
        defer { held = "" }
        return held
    }
}

/// A source split into layout, which code keeps, and units, which are translated.
nonisolated struct PreparedText: Sendable {
    private enum Content {
        case lines([TextLine])
        case blocks(RichDocument)
    }

    /// What the model receives.
    let request: String
    let placeholders: Placeholders
    private let content: Content
    /// The codes that stand for footnote numbers, in the order of the source.
    let noteTokens: [String]
    var hasNotes: Bool { !noteTokens.isEmpty }

    var isMarkdown: Bool { if case .blocks = content { true } else { false } }
    /// For the cache key: a result with joined lines must never answer a request that keeps them.
    var format: String { isMarkdown ? "markdown" : joinsLines ? "joined lines" : "lines" }
    private let joinsLines: Bool
    /// The complete source, for the cache key.
    var identity: String { placeholders.restore(request) }

    // MARK: Preparing

    /// Plain text: keeps line breaks, blank lines, indentation and markers.
    /// `joinsLines` undoes the breaks inside a sentence that PDFs and mail add, which is only right for reading.
    /// `isWord` looks a word up in a dictionary, to undo hyphenation.
    init(text: String, joinsLines: Bool = true, isWord: @escaping (String) -> Bool = { _ in false }) {
        var placeholders = Placeholders(avoiding: text)
        var masked = text.replacingOccurrences(of: "\r\n", with: "\n")
        masked = masked.replacing(/(?m)^[ \t]*(`{3,})[^`\n]*\n(?:[\s\S]*?\n)?[ \t]*\1[ \t]*$/) { placeholders.token(for: String($0.0)) }
        masked = masked.replacing(/`[^`\n]+`/) { placeholders.token(for: String($0.0)) }
        var notes: [String] = []
        if joinsLines {
            masked = FootnoteMarks.separate(masked, isWord: isWord) { number in
                notes.append(placeholders.token(for: FootnoteMarks.mark(number)))
                return notes.last!
            }
        }
        noteTokens = notes
        masked = Self.maskURLs(masked) { placeholders.token(for: $0) }
        var lines = Self.lines(masked)
        if joinsLines { lines = Self.joiningWrappedLines(lines, placeholders, notes, isWord) }
        self.joinsLines = joinsLines
        content = .lines(lines)
        request = Self.string(lines)
        self.placeholders = placeholders
    }

    init(document: RichDocument) {
        var placeholders = Placeholders(avoiding: document.plainText)
        func mask(_ spans: [RichDocument.Span]) -> [RichDocument.Span] {
            spans.map { span in
                var span = span
                // The token carries the Markdown for the code, so the span itself is plain.
                if span.code {
                    span.text = placeholders.token(for: Markdown.inline([.init(text: span.text, code: true)]))
                    span.code = false
                } else {
                    span.text = Self.maskURLs(span.text) { placeholders.token(for: Markdown.escaping($0)) }
                }
                return span
            }
        }
        /// Spans of one link share its token.
        func maskLinks(_ spans: [RichDocument.Span]) -> [RichDocument.Span] {
            var result = spans, previous: (link: String, token: String)?
            for index in result.indices {
                guard let link = result[index].link else { previous = nil; continue }
                if previous?.link != link {
                    let isSimple = !link.contains { "() <>".contains($0) }
                    previous = (link, placeholders.token(for: isSimple ? link : "<\(link)>"))
                }
                result[index].link = previous!.token
            }
            return result
        }
        var masked = document
        for index in masked.blocks.indices {
            switch masked.blocks[index].kind {
            case .code:
                let code = Markdown.string(RichDocument(blocks: [.init(kind: masked.blocks[index].kind)]))
                let quote = String(repeating: "> ", count: masked.blocks[index].quote)
                masked.blocks[index].kind = .paragraph
                masked.blocks[index].spans = [.init(text: placeholders.token(for: code.replacingOccurrences(of: "\n", with: "\n" + quote)))]
            case .table(let rows):
                masked.blocks[index].kind = .table(rows.map { $0.map { maskLinks(mask($0)) } })
            default:
                masked.blocks[index].spans = maskLinks(mask(masked.blocks[index].spans))
            }
        }
        content = .blocks(masked)
        joinsLines = false
        noteTokens = []
        request = Markdown.string(masked)
        self.placeholders = placeholders
    }

    private static func maskURLs(_ text: String, token: (String) -> String) -> String {
        text.replacing(/https?:\/\/[^\s<>"'“”‘’⟦⟧]+/) { match in
            var url = String(match.0), tail = ""
            while let last = url.last, ".,;:!?)]}*。，、）".contains(last), !(last == ")" && url.contains("(")) {
                tail = String(url.removeLast()) + tail
            }
            return token(url) + tail
        }
    }

    private static func lines(_ text: String) -> [TextLine] {
        var result: [TextLine] = [], blanks = 0
        for line in text.components(separatedBy: "\n") {
            if line.allSatisfy(\.isWhitespace) { blanks += 1; continue }
            result.append(TextLine(parsing: line, blankLinesBefore: result.isEmpty ? 0 : blanks))
            blanks = 0
        }
        return result
    }

    /// PDFs and mail break lines in the middle of a sentence. Those breaks aren't layout, and
    /// translating half sentences reads badly.
    private static func joiningWrappedLines(_ lines: [TextLine], _ placeholders: Placeholders, _ notes: [String],
                                            _ isWord: @escaping (String) -> Bool) -> [TextLine] {
        let wrapping = LineWrapping(lines, placeholders: placeholders)
        let hyphenation = Hyphenation(source: lines, isWord: isWord)
        var result: [TextLine] = []
        for (index, line) in lines.enumerated() {
            if result.last?.text.last == Hyphenation.softHyphen {
                // Only ever visible where a line broke.
                result[result.count - 1].text.removeLast()
                if line.blankLinesBefore == 0, !line.hasMarker {
                    // Words aren't broken before a capital: "Harbor-" + "Alder" has a hyphen of its own.
                    result[result.count - 1].text += (line.text.first?.isUppercase == true ? "-" : "") + line.text
                    continue
                }
            }
            if let last = result.last, line.blankLinesBefore == 0, !line.hasMarker, let end = last.text.last,
               (last.text.count >= 40 && (end.isLetter || end == "," || end == "-") && line.text.first?.isLowercase == true)
                // Some PDF viewers break the line behind every footnote number.
                || (line.text.first?.isLowercase == true && notes.contains { last.text.hasSuffix($0) })
                || wrapping.continues(after: index - 1, joined: last.text) {
                result[result.count - 1].text = end == "-" ? hyphenation.join(last.text, line.text) : last.text + " " + line.text
            } else {
                result.append(line)
            }
        }
        if result.last?.text.last == Hyphenation.softHyphen { result[result.count - 1].text.removeLast() }
        return result
    }

    private static func string(_ lines: [TextLine]) -> String {
        lines.enumerated().map { index, line in
            (index == 0 ? "" : String(repeating: "\n", count: line.blankLinesBefore + 1)) + line.prefix + line.text
        }.joined()
    }

    // MARK: Units

    /// The parts to translate, without markers or block syntax.
    var units: [String] { Self.units(content) }

    /// Whether translating as one string could lose something code should keep.
    var hasLayout: Bool { isMarkdown || units.count > 1 || !placeholders.values.isEmpty }

    private static func units(_ content: Content) -> [String] {
        switch content {
        case .lines(let lines): lines.map(\.text)
        case .blocks(let document):
            document.blocks.flatMap { block in
                if case .table(let rows) = block.kind { rows.joined().map(Markdown.inline) } else { [Markdown.inline(block.spans)] }
            }
        }
    }

    /// The source's layout around translated units, with code and URLs back in place.
    /// Fewer units than the source has gives the beginning only, to show progress.
    func compose(_ units: [String]) -> String {
        var remaining = units[...]
        switch content {
        case .lines(var lines):
            lines = Array(lines.prefix(units.count))
            for index in lines.indices { lines[index].text = remaining.removeFirst() }
            return placeholders.restore(Self.string(lines))
        case .blocks(let document):
            var blocks: [RichDocument.Block] = []
            for var block in document.blocks {
                guard !remaining.isEmpty else { break }
                if case .table(let rows) = block.kind {
                    block.kind = .table(rows.map { $0.map { _ in Markdown.spans(remaining.popFirst() ?? "") } })
                } else {
                    block.spans = Markdown.spans(remaining.removeFirst())
                }
                blocks.append(block)
            }
            return placeholders.restore(Markdown.string(RichDocument(blocks: blocks)))
        }
    }

    // MARK: Checking

    /// The finished translation if the reply kept the structure, otherwise nil.
    /// `allowsNotes` accepts extra blocks after the translation, such as a word list.
    func accept(_ reply: String, allowsNotes: Bool) -> String? {
        let parsed: Content = switch content {
        case .lines: .lines(Self.lines(reply))
        case .blocks: .blocks(Markdown.document(reply))
        }
        let expected = Self.shape(content), found = Self.shape(parsed)
        guard placeholders.tokens(in: withoutNotes(reply)).sorted() == placeholders.tokens(in: withoutNotes(request)).sorted() else { return nil }
        // A single paragraph has no structure to lose.
        if expected == ["text"] { return placeholders.restore(attachingNotes(to: reply, of: request)) }
        guard found.starts(with: expected), allowsNotes || found.count == expected.count else { return nil }

        let units = Self.units(parsed)
        let count = self.units.count
        let translation = compose(zip(units, self.units).map { attachingNotes(to: $0, of: $1) })
        guard found.count > expected.count else { return translation }
        return translation + "\n\n" + placeholders.restore(withoutNotes(Self.dropping(expected.count, from: parsed)))
    }

    /// The word list at the end of a reply whose translation part was rejected.
    func notes(in reply: String) -> String? {
        let parsed: Content = isMarkdown ? .blocks(Markdown.document(reply)) : .lines(Self.lines(reply))
        func trailingItems(_ shape: [String]) -> Int { shape.reversed().prefix { $0.hasPrefix("item") }.count }
        let shape = Self.shape(parsed)
        let count = trailingItems(shape) - trailingItems(Self.shape(content))
        return count > 0 ? placeholders.restore(Self.dropping(shape.count - count, from: parsed)) : nil
    }

    private static func dropping(_ count: Int, from content: Content) -> String {
        switch content {
        case .lines(let lines): string(Array(lines.dropFirst(count)))
        case .blocks(let document): Markdown.string(RichDocument(blocks: Array(document.blocks.dropFirst(count))))
        }
    }

    /// One entry per line or block; two texts match when their entries do.
    private static func shape(_ content: Content) -> [String] {
        switch content {
        case .lines(let lines): lines.map { $0.hasMarker ? "item" : "text" }
        case .blocks(let document):
            document.blocks.map { block in
                let kind = switch block.kind {
                case .paragraph: "text"
                case .heading(let level): "heading\(level)"
                case .item(let level, let number): "item\(level)\(number == nil ? "bullet" : "number")"
                case .code: "code"
                case .table(let rows): "table\(rows.count)x\(rows.first?.count ?? 0)"
                }
                return block.quote > 0 ? "\(kind)>\(block.quote)" : kind
            }
        }
    }

    // MARK: Footnote numbers

    func withoutNotes(_ text: String) -> String {
        FootnoteMarks.strip(text, noteTokens)
    }

    /// `text`, a translation of `unit`, with exactly the numbers that `unit` has.
    func attachingNotes(to text: String, of unit: String, guide: String? = nil) -> String {
        guard hasNotes else { return text }
        let own = noteTokens.filter(unit.contains)
        let text = FootnoteMarks.strip(text, noteTokens.filter { !own.contains($0) })
        return FootnoteMarks.attach(own, to: text, of: unit, guide: guide)
    }

    // MARK: One unit at a time

    static func needsTranslation(_ unit: String) -> Bool {
        unit.replacing(/⟦\s*\d+\s*⟧/, with: "").contains(where: \.isLetter)
    }

    /// Makes a unit's reply fit back into its place; nil when a placeholder went missing.
    func cleaned(_ reply: String, for unit: String) -> String? {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        // Engines add blank lines of their own; inside one block they would split it.
        text = text.replacing(/\s*\n\s*/, with: unit.contains("\n") ? "\n" : " ")
        if !TextLine(parsing: unit).hasMarker { text = TextLine(parsing: text).text }
        if isMarkdown, Self.emphasisCount(text) != Self.emphasisCount(unit) { text = Self.withoutEmphasis(text) }
        return placeholders.tokens(in: text).sorted() == placeholders.tokens(in: unit).sorted() ? text : nil
    }

    /// The text between placeholders, for engines that won't keep them. Links become plain text.
    func segments(_ unit: String) -> [(text: String, isPlaceholder: Bool)] {
        let text = isMarkdown ? Self.withoutEmphasis(unit.replacing(/\[([^\]]*)\]\(⟦\s*\d+\s*⟧\)/) { String($0.1) }) : unit
        var result: [(String, Bool)] = [], start = text.startIndex
        for match in text.matches(of: /⟦\s*\d+\s*⟧/) {
            if start < match.range.lowerBound { result.append((String(text[start..<match.range.lowerBound]), false)) }
            result.append((String(match.0), true))
            start = match.range.upperBound
        }
        if start < text.endIndex { result.append((String(text[start...]), false)) }
        return result
    }

    private static func emphasisCount(_ text: String) -> Int {
        text.replacing(/\\./, with: "").count { $0 == "*" }
    }

    private static func withoutEmphasis(_ text: String) -> String {
        text.replacing(/\\.|\*/) { $0.0 == "*" ? "" : String($0.0) }
    }
}
