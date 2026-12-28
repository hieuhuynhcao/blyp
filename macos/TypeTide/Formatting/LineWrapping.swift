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
        originals = lines.map { placeholders.restore($0.prefix + $0.text).trimmingCharacters(in: .whitespaces) }
        widths = Array(repeating: nil, count: lines.count)
        var start = 0
        while start < lines.count {
            let end = lines.indices.dropFirst(start + 1).first { lines[$0].blankLinesBefore > 0 } ?? lines.count
            let block = start..<end
            let width = block.filter { !isSingleWord($0) }.map { originals[$0].count }.max() ?? 0
            if width >= 40, !hasFixedLines(block) {
                for index in block { widths[index] = Double(width) }
                let isWrapped = block.dropLast().contains {
                    runsOn($0) && lines[$0 + 1].text.first?.isLowercase == true && !startsItsOwnLine($0 + 1)
                }
                if !isWrapped { for index in block { widths[index] = nil } }
            }
            start = end
        }
    }

    /// Whether the line at `index` goes on in the one after it.
    func continues(after index: Int) -> Bool { runsOn(index) && !startsItsOwnLine(index + 1) }

    /// Reaches the page's edge and doesn't end a sentence.
    private func runsOn(_ index: Int) -> Bool {
        guard let width = widths[index], !isSingleWord(index), Double(originals[index].count) >= width * 0.8 else { return false }
        let end = originals[index].reversed().first { !")]}\"'”’»」』）】".contains($0) }
        return end.map { !".!?:;…。！？：".contains($0) } ?? false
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
            return line.contains("\n") || line.contains("\t")   // a fenced code block, table cells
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
