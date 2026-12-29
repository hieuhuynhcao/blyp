import Foundation

/// Tells which line breaks come from the width of a page (a PDF, a mail) rather than from the writer.
/// It adds to the older rule in `PreparedText`, which only joins before a lowercase letter.
nonisolated struct LineWrapping {
    private let lines: [TextLine]
    /// With code and URLs back in place, because that is what the page was wide enough for.
    private let originals: [String]
    /// The width of the block a line belongs to; nil where this rule stays off.
    private var widths: [Double?]

    init(_ lines: [TextLine], placeholders: Placeholders) {
        self.lines = lines
        originals = lines.map { FootnoteMarks.removing(from: placeholders.restore($0.prefix + $0.text)).trimmingCharacters(in: .whitespaces) }
        widths = Array(repeating: nil, count: lines.count)
        var start = 0
        while start < lines.count {
            let end = lines.indices.dropFirst(start + 1).first { lines[$0].blankLinesBefore > 0 } ?? lines.count
            let block = start..<end
            let width = Self.width(of: block.filter { !isSingleWord($0) }.map { originals[$0].count })
            if width >= 40, !hasFixedLines(block) {
                for index in block { widths[index] = Double(width) }
                // In prose many lines go on with something other than a capital; in a list without bullets hardly any do.
                let next = block.dropLast().filter { isFull($0) && !endsSentence($0) && !startsItsOwnLine($0 + 1) }.map { $0 + 1 }
                let other = next.filter { originals[$0].first?.isUppercase != true }.count
                // A web address alone proves nothing, so this looks at the line without it.
                let isProse = next.contains { lines[$0].text.first?.isLowercase == true }
                if !isProse || Double(other) < Double(next.count) * 0.4 { for index in block { widths[index] = nil } }
            }
            start = end
        }
    }

    /// The most common line length. Some PDF viewers join hyphenated lines themselves, so the longest line can be
    /// several columns wide.
    private static func width(of lengths: [Int]) -> Int {
        var best = (width: 0, count: 1)
        for length in Set(lengths).sorted() where length >= 40 {
            let count = lengths.count { $0 <= length && Double($0) >= Double(length) * 0.8 }
            if count > best.count { best = (length, count) }
        }
        return best.width > 0 ? best.width : lengths.max() ?? 0
    }

    /// Whether the line at `index` goes on in the one after it. `joined` is that line with the ones already joined to it:
    /// inside an open bracket, as in a list of citations, a period or semicolon doesn't end the sentence.
    func continues(after index: Int, joined: String) -> Bool {
        isFull(index) && (!endsSentence(index) || Self.hasOpenBracket(joined)) && !startsItsOwnLine(index + 1)
    }

    private static func hasOpenBracket(_ text: String) -> Bool {
        text.reduce(0) { $1 == "(" ? $0 + 1 : $1 == ")" ? max($0 - 1, 0) : $0 } > 0
    }

    /// Reaches the page's edge.
    private func isFull(_ index: Int) -> Bool {
        guard let width = widths[index], !isSingleWord(index) else { return false }
        return Double(originals[index].count) >= width * 0.8
    }

    private func endsSentence(_ index: Int) -> Bool {
        let end = originals[index].reversed().first { !")]}\"'”’»」』）】".contains($0) }
        return end.map { ".!?:;…。！？：".contains($0) } ?? true
    }

    /// One long word or URL says nothing about the width of the page.
    private func isSingleWord(_ index: Int) -> Bool {
        let words = originals[index].split(whereSeparator: \.isWhitespace).count
        return words - (lines[index].hasMarker ? 1 : 0) <= 1
    }

    /// A list item, a quoted mail line or a "Label: value".
    private func startsItsOwnLine(_ index: Int) -> Bool {
        let line = lines[index]
        if line.hasMarker { return true }
        // Markers that aren't kept as a list, but still begin something new. "(555)" isn't one.
        if line.text.contains(/^(?:\([A-Za-z0-9]{1,2}\)|\[\d{1,3}\]|\d{1,2}(?:\.\d{1,2})+\.?(?=\s+\p{Lu})|[IVX]{1,5}[.)]|[>|#+☐☑✓✔✗✘□■○●➤→])\s/) { return true }
        guard let label = line.text.firstMatch(of: /^[\p{L}\p{N}][^:.!?,;]{0,30}:(?:\s|$)/) else { return false }
        return label.0.split(separator: " ").count <= 4
    }

    /// Code, logs, tables and tables of contents: their line breaks always mean something.
    private func hasFixedLines(_ block: Range<Int>) -> Bool {
        let endsWithNumber = block.filter { originals[$0].contains(/\s\d{1,4}$/) }.count
        if block.count >= 3, endsWithNumber * 2 > block.count { return true }
        return block.contains { index in
            let line = originals[index]
            return lines[index].isFixed || line.contains("\n") || line.contains("\t")   // a fenced code block, table cells
                || line.contains(/\.{4,}|(?:\. ){3,}|…{2,}/)
                // Code
                || line.contains(/[{}]$|^[}{]|\);$|=>|->|==|!=|&&|\|\||:=|<\/|\/>|\w\(\)/)
                || line.contains(/^(?:\/\/|\/\*|#include|#!|\$ |<\w+[ >])/)
                || line.contains(/^(?:(?:let|var|const|int|string|auto|final|static)\s+)?[\w.\[\]]+\s*[+\-*\/]?=\s/)
                || line.contains(/^(?:SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|JOIN|GROUP BY|ORDER BY)\s/)
                || line.contains(/^(?:def|class|if|for|while|elif)\b.*\)\s*:$/)
                // Logs
                || line.contains(/^\[?\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}|^\[?\d{2}:\d{2}:\d{2}|^\p{Lu}\p{Ll}{2}\s+\d{1,2} \d{2}:\d{2}:\d{2}/)
                || line.contains(/^\[?(?:ERROR|WARN|INFO|DEBUG|TRACE|FATAL)\b|^at \S+\(.*\)$/)
                || line.matches(of: /\b\w+=\S/).count >= 2
        }
    }
}
