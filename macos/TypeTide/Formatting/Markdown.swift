import Foundation

/// The small Markdown dialect sent to models and shown in the popup.
/// Single newlines are kept as line breaks; nested lists indent by four spaces.
nonisolated enum Markdown {
    typealias Span = RichDocument.Span
    typealias Block = RichDocument.Block

    // MARK: Writing

    static func string(_ document: RichDocument) -> String {
        var out = ""
        for (index, block) in document.blocks.enumerated() {
            if index > 0 {
                let previous = document.blocks[index - 1]
                out += block.isItem && previous.isItem && block.quote == previous.quote ? "\n" : "\n\n"
            }
            let quote = String(repeating: "> ", count: block.quote)
            out += lines(of: block).map { quote + $0 }.joined(separator: "\n")
        }
        return out
    }

    private static func lines(of block: Block) -> [String] {
        switch block.kind {
        case .paragraph:
            return inline(block.spans).components(separatedBy: "\n").map(escapingLineStart)
        case .heading(let level):
            return [String(repeating: "#", count: level) + " " + inline(block.spans).replacingOccurrences(of: "\n", with: " ")]
        case .item(let level, let number):
            let indent = String(repeating: "    ", count: level)
            let lines = inline(block.spans).components(separatedBy: "\n")
            return [indent + (number.map { "\($0). " } ?? "- ") + lines[0]]
                + lines.dropFirst().map { indent + "    " + escapingLineStart($0) }
        case .code(let code):
            let fence = String(repeating: "`", count: max(3, longestBacktickRun(code) + 1))
            return [fence] + code.components(separatedBy: "\n") + [fence]
        case .table(let rows):
            let lines = rows.map { "| " + $0.map(cell).joined(separator: " | ") + " |" }
            return [lines[0], "|" + String(repeating: " --- |", count: rows[0].count)] + lines.dropFirst()
        }
    }

    private static func cell(_ spans: [Span]) -> String {
        inline(spans).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
    }

    private static func escapingLineStart(_ line: String) -> String {
        if line.firstMatch(of: /^\s*(?:#{1,6} |>|\||[-*+•] )/) != nil {
            let indent = line.prefix(while: \.isWhitespace)
            return indent + "\\" + line.dropFirst(indent.count)
        }
        if let match = line.firstMatch(of: /^(\s*\d{1,3})([.)] )/) {
            return match.1 + "\\" + line[match.2.startIndex...]
        }
        return line
    }

    private static func longestBacktickRun(_ text: String) -> Int {
        text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
    }

    static func inline(_ spans: [Span]) -> String {
        // Whitespace never sits just inside a style's edge: "**bold **" isn't valid emphasis.
        var pieces: [Span] = []
        for span in spans {
            guard !span.code, span.link == nil, span.bold || span.italic else { pieces.append(span); continue }
            let lead = span.text.prefix(while: \.isWhitespace)
            let core = span.text.dropFirst(lead.count)
            let trail = String(core.reversed().prefix(while: \.isWhitespace).reversed())
            pieces.append(Span(text: String(lead)))
            var middle = span
            middle.text = String(core.dropLast(trail.count))
            pieces.append(middle)
            pieces.append(Span(text: trail))
        }
        pieces.removeAll { $0.text.isEmpty }
        for index in pieces.indices.dropFirst().dropLast()
        where !pieces[index].code && pieces[index].text.allSatisfy(\.isWhitespace) {
            pieces[index].bold = pieces[index - 1].bold && pieces[index + 1].bold
            pieces[index].italic = pieces[index - 1].italic && pieces[index + 1].italic
        }

        var out = "", bold = false, italic = false
        func move(toBold newBold: Bool, italic newItalic: Bool) {
            let closing = (bold && !newBold ? "**" : "") + (italic && !newItalic ? "*" : "")
            if closing.isEmpty {
                out += (!bold && newBold ? "**" : "") + (!italic && newItalic ? "*" : "")
                (bold, italic) = (newBold, newItalic)
            } else {
                // Opening right after closing would merge the asterisks, so that style is dropped.
                out += closing
                (bold, italic) = (bold && newBold, italic && newItalic)
            }
        }
        var index = 0
        while index < pieces.count {
            let piece = pieces[index]
            move(toBold: piece.bold, italic: piece.italic)
            if let link = piece.link {
                var group: [Span] = []
                while index < pieces.count, pieces[index].link == link {
                    var inner = pieces[index]
                    inner.link = nil
                    inner.bold = inner.bold && !bold
                    inner.italic = inner.italic && !italic
                    group.append(inner)
                    index += 1
                }
                let isSimple = !link.contains { "() <>".contains($0) }
                out += "[" + inline(group) + "](" + (isSimple ? link : "<\(link)>") + ")"
                continue
            }
            if piece.code {
                let fence = String(repeating: "`", count: longestBacktickRun(piece.text) + 1)
                let pad = fence.count > 1 ? " " : ""
                out += fence + pad + piece.text + pad + fence
            } else {
                out += escaping(piece.text, inStyle: bold || italic)
            }
            index += 1
        }
        move(toBold: false, italic: false)
        return out
    }

    private static let escapable: Set<Character> = ["\\", "*", "`", "[", "|", "#", ">", "-", "+", "•", ".", ")", "<"]

    static func unescaping(_ text: String) -> String {
        text.replacing(/\\(.)/) { match in match.1.first.map(escapable.contains) == true ? String(match.1) : String(match.0) }
    }

    static func escaping(_ text: String, inStyle: Bool = false) -> String {
        let characters = Array(text)
        let mayHoldLink = text.contains("](")
        var out = "", isInFormula = false
        for (index, character) in characters.enumerated() {
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let needsEscape = switch character {
            case "*": inStyle || next?.isWhitespace == false
            case "`": true
            case "[": mayHoldLink
            // The ")" of "\(…\)" isn't an escaped bracket.
            case "\\": !(isInFormula && next == ")") && (next.map(escapable.contains) ?? false)
            case "<": String(characters[index...].prefix(4)).lowercased() == "<br>"
            default: false
            }
            if character == "\\", next == "(" || next == ")" { isInFormula = next == "(" }
            if needsEscape { out += "\\" }
            out.append(character)
        }
        return out
    }

    // MARK: Reading (link targets are returned as written; `FormattedText` checks them)

    static func document(_ markdown: String) -> RichDocument {
        struct Raw { var kind: RichDocument.Kind; var text = ""; var rows: [[String]] = []; var quote = 0 }
        var raws: [Raw] = []
        var indents: [Int] = []
        var isOpen = false          // the last block can still take a line
        var fence: (marker: String, quote: Int, lines: [String])?

        func closeFence() {
            guard let open = fence else { return }
            raws.append(Raw(kind: .code(open.lines.joined(separator: "\n")), quote: open.quote))
            fence = nil
        }

        for var line in markdown.components(separatedBy: "\n") {
            var quote = 0
            let limit = fence?.quote ?? .max
            while quote < limit, let match = line.prefixMatch(of: /\s*> ?/) {
                line.removeSubrange(match.range)
                quote += 1
            }
            if let open = fence {
                if line.trimmingCharacters(in: .whitespaces) == open.marker { closeFence() } else { fence!.lines.append(line) }
                continue
            }
            let indent = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { isOpen = false; continue }

            if let match = text.prefixMatch(of: /(`{3,})[^`]*$/) {
                fence = (String(match.1), quote, [])
                isOpen = false
                indents = []
            } else if let match = text.prefixMatch(of: /(#{1,6})\s+/) {
                raws.append(Raw(kind: .heading(match.1.count), text: String(text[match.range.upperBound...]), quote: quote))
                isOpen = false
                indents = []
            } else if text.hasPrefix("|") {
                let cells = splitRow(text)
                let isRule = cells.allSatisfy { $0.wholeMatch(of: /:?-+:?/) != nil }
                if isOpen, let last = raws.last, case .table = last.kind, last.quote == quote {
                    if !isRule { raws[raws.count - 1].rows.append(cells) }
                } else {
                    raws.append(Raw(kind: .table([]), rows: [cells], quote: quote))
                }
                isOpen = true
                indents = []
            } else if let match = text.prefixMatch(of: /(?:[-*+•]|(\d{1,3})[.)])\s+/) {
                if raws.last?.quote != quote { indents = [] }
                while let last = indents.last, last > indent { indents.removeLast() }
                if indents.last != indent { indents.append(indent) }
                raws.append(Raw(kind: .item(level: indents.count - 1, number: match.1.flatMap { Int($0) }),
                                text: String(text[match.range.upperBound...]), quote: quote))
                isOpen = true
            } else {
                if isOpen, let last = raws.last, last.quote == quote {
                    let continues = switch last.kind {
                    case .paragraph: true
                    case .item: indent > 0
                    default: false
                    }
                    if continues { raws[raws.count - 1].text += "\n" + text; continue }
                }
                raws.append(Raw(kind: .paragraph, text: text, quote: quote))
                isOpen = true
                indents = []
            }
        }
        closeFence()

        return RichDocument(blocks: raws.map { raw in
            if case .table = raw.kind {
                let width = raw.rows.map(\.count).max() ?? 0
                return Block(kind: .table(raw.rows.map { row in
                    row.map(spans) + Array(repeating: [], count: width - row.count)
                }), quote: raw.quote)
            }
            return Block(kind: raw.kind, spans: spans(raw.text), quote: raw.quote)
        })
    }

    private static func splitRow(_ line: String) -> [String] {
        var cells: [String] = [""]
        var isEscaped = false
        for character in line.dropFirst() {
            if isEscaped {
                cells[cells.count - 1] += character == "|" ? "|" : "\\\(character)"
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|" {
                cells.append("")
            } else {
                cells[cells.count - 1].append(character)
            }
        }
        if cells.count > 1, cells.last!.allSatisfy(\.isWhitespace) { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func spans(_ text: String) -> [Span] {
        let characters = Array(text)
        var out: [Span] = [], buffer = "", bold = false, italic = false, index = 0, isInFormula = false
        func flush() {
            if !buffer.isEmpty { out.append(Span(text: buffer, bold: bold, italic: italic)) }
            buffer = ""
        }
        func run(of character: Character, at start: Int) -> Int {
            var end = start
            while end < characters.count, characters[end] == character { end += 1 }
            return end - start
        }
        /// Whether enough unescaped asterisks follow to close a style opened here.
        func canClose(_ count: Int, from start: Int) -> Bool {
            var found = 0, position = start
            while position < characters.count {
                if characters[position] == "\\" { position += 2; continue }
                if characters[position] == "*", !characters[position - 1].isWhitespace { found += 1 }
                position += 1
            }
            return found >= count
        }

        while index < characters.count {
            let character = characters[index]
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if character == "\\", let next, next == "(" || (next == ")" && isInFormula) {
                isInFormula = next == "("
                buffer += "\\\(next)"
                index += 2
                continue
            }
            if character == "\\", let next, escapable.contains(next) {
                buffer.append(next)
                index += 2
                continue
            }
            if character == "`" {
                let length = run(of: "`", at: index)
                var end = index + length
                while end < characters.count {
                    let closing = run(of: "`", at: end)
                    if closing == length { break }
                    end += max(closing, 1)
                }
                if end < characters.count {
                    flush()
                    var code = String(characters[(index + length)..<end])
                    if length > 1, code.hasPrefix(" "), code.hasSuffix(" "), code.count > 2 { code = String(code.dropFirst().dropLast()) }
                    out.append(Span(text: code, bold: bold, italic: italic, code: true))
                    index = end + length
                    continue
                }
            }
            if character == "[", let link = link(in: characters, at: index) {
                flush()
                out += spans(link.label).map { span in
                    var span = span
                    span.bold = span.bold || bold
                    span.italic = span.italic || italic
                    span.link = link.target
                    return span
                }
                index = link.end
                continue
            }
            if character == "<", String(characters[index...].prefix(4)).lowercased() == "<br>" {
                buffer += "\n"
                index += 4
                continue
            }
            if character == "*" {
                let length = run(of: "*", at: index)
                let isAfterText = index > 0 && !characters[index - 1].isWhitespace
                let isBeforeText = index + length < characters.count && !characters[index + length].isWhitespace
                let (bolds, italics) = (length == 2 || length == 3, length == 1 || length == 3)
                if length <= 3 {
                    let closes = isAfterText && (!bolds || bold) && (!italics || italic)
                    let opens = isBeforeText && !(bolds && bold) && !(italics && italic)
                        && canClose(length, from: index + length)
                    if closes || opens {
                        flush()
                        if bolds { bold = opens }
                        if italics { italic = opens }
                        index += length
                        continue
                    }
                }
                buffer += String(repeating: "*", count: length)
                index += length
                continue
            }
            buffer.append(character)
            index += 1
        }
        flush()
        return out
    }

    private static func link(in characters: [Character], at start: Int) -> (label: String, target: String, end: Int)? {
        var depth = 0, index = start
        while index < characters.count {
            switch characters[index] {
            case "\\": index += 1
            case "[": depth += 1
            case "]": depth -= 1
            default: break
            }
            if depth == 0 { break }
            index += 1
        }
        guard index + 1 < characters.count, characters[index + 1] == "(" else { return nil }
        let isBracketed = index + 2 < characters.count && characters[index + 2] == "<"
        guard let close = characters[(index + 2)...].firstIndex(of: isBracketed ? ">" : ")") else { return nil }
        let end = isBracketed ? close + 1 : close
        guard end < characters.count, characters[end] == ")" else { return nil }
        let target = String(characters[(index + (isBracketed ? 3 : 2))..<close])
        return (String(characters[(start + 1)..<index]), target, end + 1)
    }
}
