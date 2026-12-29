import Foundation

/// The block model between HTML/RTF, Markdown and the popup. Lists are flat: every item knows its level.
nonisolated struct RichDocument: Equatable, Sendable {
    struct Span: Equatable, Sendable {
        var text: String
        var bold = false
        var italic = false
        var code = false
        var link: String?
        /// Set for a formula; `text` is then its plain form.
        var symbol: SymbolFormula?

        func hasSameStyle(as other: Span) -> Bool {
            bold == other.bold && italic == other.italic && code == other.code && link == other.link
                && symbol == nil && other.symbol == nil
        }
    }

    enum Kind: Equatable, Sendable {
        case paragraph
        case heading(Int)
        /// `number` is nil for a bullet.
        case item(level: Int, number: Int?)
        case code(String)
        case table([[[Span]]])
    }

    struct Block: Equatable, Sendable {
        var kind: Kind
        /// A "\n" inside is a line break within the block.
        var spans: [Span] = []
        var quote = 0
        /// "*", "`" and "#" are plain characters here, also in a translation that forgets to escape them.
        var isLiteral = false

        var isItem: Bool { if case .item = kind { true } else { false } }
    }

    var blocks: [Block]

    /// False when plain text says just as much.
    var hasFormatting: Bool {
        blocks.contains { block in
            block.kind != .paragraph || block.quote > 0
                || block.spans.contains { $0.bold || $0.italic || $0.code || $0.link != nil }
        }
    }

    /// False when everything is code, which is never translated.
    var hasTextOutsideCode: Bool {
        func hasLetters(_ spans: [Span]) -> Bool { spans.contains { !$0.code && $0.text.contains(where: \.isLetter) } }
        return blocks.contains { block in
            switch block.kind {
            case .code: false
            case .table(let rows): rows.joined().contains(where: hasLetters)
            default: hasLetters(block.spans)
            }
        }
    }

    var plainText: String {
        var out = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 { out += block.isItem && blocks[index - 1].isItem ? "\n" : "\n\n" }
            let text = block.spans.map(\.text).joined()
            switch block.kind {
            case .paragraph, .heading: out += text
            case .item(let level, let number):
                let indent = String(repeating: "    ", count: level)
                out += indent + (number.map { "\($0). " } ?? "- ") + text.replacingOccurrences(of: "\n", with: "\n\(indent)  ")
            case .code(let code): out += code
            case .table(let rows):
                out += rows.map { row in
                    row.map { $0.map(\.text).joined().replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t")
                }.joined(separator: "\n")
            }
        }
        return out
    }

    /// Tidies what a reader produced: trims, merges equal spans, drops empty blocks, turns typed
    /// markers ("• x") into list items, and makes list levels start at 0 without gaps.
    func normalized() -> RichDocument {
        var result: [Block] = []
        for var block in blocks {
            switch block.kind {
            case .code(let code):
                guard !code.allSatisfy(\.isWhitespace) else { continue }
                result.append(block)
            case .table(let rows):
                let width = rows.map(\.count).max() ?? 0
                let cells = rows.map { row in
                    row.map(Self.tidied) + Array(repeating: [], count: width - row.count)
                }.filter { $0.contains { !$0.isEmpty } }
                guard !cells.isEmpty else { continue }
                block.kind = .table(cells)
                result.append(block)
            default:
                block.spans = Self.tidied(block.spans)
                guard !block.spans.isEmpty else { continue }
                result += block.kind == .paragraph ? Self.splittingTypedMarkers(block) : [block]
            }
        }
        var previous: (level: Int, quote: Int)?
        for index in result.indices {
            guard case .item(let level, let number) = result[index].kind else { previous = nil; continue }
            let quote = result[index].quote
            let highest = previous.flatMap { $0.quote == quote ? $0.level + 1 : nil } ?? 0
            result[index].kind = .item(level: min(level, highest), number: number)
            previous = (min(level, highest), quote)
        }
        return RichDocument(blocks: result)
    }

    static func tidied(_ spans: [Span]) -> [Span] {
        var merged: [Span] = []
        for span in spans where !span.text.isEmpty {
            if let last = merged.last, last.hasSameStyle(as: span) { merged[merged.count - 1].text += span.text }
            else { merged.append(span) }
        }
        while let first = merged.first {
            let text = String(first.text.drop(while: \.isWhitespace))
            if text.isEmpty { merged.removeFirst() } else { merged[0].text = text; break }
        }
        while let last = merged.last {
            var text = last.text
            while text.last?.isWhitespace == true { text.removeLast() }
            if text.isEmpty { merged.removeLast() } else { merged[merged.count - 1].text = text; break }
        }
        return merged
    }

    private static func splittingTypedMarkers(_ block: Block) -> [Block] {
        let lines = splitLines(block.spans)
        let markers = lines.map { TextLine(parsing: $0.map(\.text).joined()).listMarker }
        guard markers.contains(where: { $0 != nil }) else { return [block] }
        return zip(lines, markers).compactMap { spans, marker in
            var spans = spans
            guard let marker else {
                let text = tidied(spans)
                return text.isEmpty ? nil : Block(kind: .paragraph, spans: text, quote: block.quote)
            }
            var remaining = marker.length
            for index in spans.indices where remaining > 0 {
                let count = min(remaining, spans[index].text.count)
                spans[index].text.removeFirst(count)
                remaining -= count
            }
            let text = tidied(spans)
            return text.isEmpty ? nil : Block(kind: .item(level: 0, number: marker.number), spans: text, quote: block.quote)
        }
    }

    static func splitLines(_ spans: [Span]) -> [[Span]] {
        var lines: [[Span]] = [[]]
        for span in spans {
            for (index, part) in span.text.components(separatedBy: "\n").enumerated() {
                if index > 0 { lines.append([]) }
                guard !part.isEmpty else { continue }
                var piece = span
                piece.text = part
                lines[lines.count - 1].append(piece)
            }
        }
        return lines
    }

    /// Only schemes that are safe to click or paste.
    static func safeLink(_ link: String?) -> String? {
        guard let link = link?.trimmingCharacters(in: .whitespacesAndNewlines),
              let scheme = URL(string: link)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return link
    }
}

/// One line of plain text: indentation and marker are layout, the rest is translated.
nonisolated struct TextLine: Equatable, Sendable {
    var blankLinesBefore = 0
    /// Never joined with a line next to it.
    var isFixed = false
    var prefix: String
    var text: String

    init(parsing line: String, blankLinesBefore: Int = 0) {
        self.blankLinesBefore = blankLinesBefore
        let match = line.firstMatch(of: /^\s*(?:(?:[-–—•*◦▪‣·]|\d{1,3}[.)]|[A-Za-z][.)])\s+)?/)
        prefix = match.map { String($0.0) } ?? ""
        text = String(line.dropFirst(prefix.count))
        while text.last?.isWhitespace == true { text.removeLast() }
        if text.isEmpty { text = prefix.trimmingCharacters(in: .whitespaces); prefix = "" }
    }

    var hasMarker: Bool { prefix.contains { !$0.isWhitespace } }

    /// A bullet or decimal number, which rich text shows as a real list. "a)" stays text.
    var listMarker: (length: Int, number: Int?)? {
        let marker = prefix.trimmingCharacters(in: .whitespaces)
        guard let first = marker.first else { return nil }
        if first.isNumber { return (prefix.count, Int(marker.dropLast())) }
        return first.isLetter || "–—".contains(first) ? nil : (prefix.count, nil)
    }
}
