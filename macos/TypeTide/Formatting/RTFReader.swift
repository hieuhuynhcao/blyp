import AppKit

/// Reads copied RTF (Notes, TextEdit, Pages) through AppKit, which doesn't load anything remote for RTF.
enum RTFReader {
    typealias Span = RichDocument.Span
    typealias Block = RichDocument.Block

    static func document(_ data: Data) -> RichDocument? {
        guard data.count <= 4_000_000,
              let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil), text.length > 0 else { return nil }
        return document(text)
    }

    static func document(_ text: NSAttributedString) -> RichDocument {
        var sizes: [CGFloat: Int] = [:], fixedLength = 0
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let font = value as? NSFont
            sizes[font?.pointSize ?? 12, default: 0] += range.length
            if font?.isFixedPitch == true { fixedLength += range.length }
        }
        let bodySize = sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 12
        // Text that is monospaced throughout is just set that way, not code inside prose.
        let marksCode = fixedLength * 2 < text.length

        var blocks: [Block] = [], counters: [Int: (list: NSTextList, number: Int)] = [:]
        var table: (id: NSTextTable, cells: [Int: [Int: [Span]]])?
        func finishTable() {
            guard let open = table else { return }
            let width = (open.cells.values.flatMap(\.keys).max() ?? 0) + 1
            blocks.append(Block(kind: .table(open.cells.keys.sorted().map { row in
                (0..<width).map { open.cells[row]?[$0] ?? [] }
            })))
            table = nil
        }

        let string = text.string as NSString
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            var spans: [Span] = [], largest: CGFloat = 0
            text.enumerateAttributes(in: range) { attributes, range, _ in
                let content = string.substring(with: range)
                    .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: "")
                    .replacingOccurrences(of: "\u{A0}", with: " ")
                let font = attributes[.font] as? NSFont
                let traits = font?.fontDescriptor.symbolicTraits ?? []
                if content.contains(where: { !$0.isWhitespace }) { largest = max(largest, font?.pointSize ?? 12) }
                let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
                spans.append(Span(text: content, bold: traits.contains(.bold), italic: traits.contains(.italic),
                                  code: marksCode && font?.isFixedPitch == true, link: RichDocument.safeLink(link)))
            }

            if let cell = style?.textBlocks.last as? NSTextTableBlock {
                if table?.id !== cell.table { finishTable(); table = (cell.table, [:]) }
                let previous = table!.cells[cell.startingRow]?[cell.startingColumn] ?? []
                table!.cells[cell.startingRow, default: [:]][cell.startingColumn] =
                    previous + (previous.isEmpty ? [] : [Span(text: "\n")]) + RichDocument.tidied(spans)
                continue
            }
            finishTable()

            if let lists = style?.textLists, !lists.isEmpty {
                let level = lists.count - 1
                let whole = spans.map(\.text).joined()
                var written: Int?
                if let marker = whole.firstMatch(of: /^\t?([^\t\n]{1,8})\t/) {
                    written = Int(marker.1.filter(\.isNumber))
                    var remaining = marker.0.count
                    for index in spans.indices where remaining > 0 {
                        let count = min(remaining, spans[index].text.count)
                        spans[index].text.removeFirst(count)
                        remaining -= count
                    }
                }
                counters = counters.filter { $0.key <= level }
                let previous = counters[level].flatMap { $0.list === lists[level] ? $0.number : nil }
                let number = written ?? (previous ?? lists[level].startingItemNumber - 1) + 1
                counters[level] = (lists[level], number)
                let isOrdered = ["{decimal}", "{lower-alpha}", "{upper-alpha}", "{lower-latin}", "{upper-latin}", "{lower-roman}", "{upper-roman}", "{octal}"]
                    .contains { lists[level].markerFormat.rawValue.contains($0) }
                blocks.append(Block(kind: .item(level: level, number: isOrdered ? number : nil), spans: spans))
                continue
            }
            if !spans.allSatisfy({ $0.text.allSatisfy(\.isWhitespace) }) { counters = [:] }

            var heading = style?.headerLevel ?? 0
            let length = spans.reduce(0) { $0 + $1.text.count }
            if heading == 0, length <= 120, largest >= bodySize * 1.25 {
                heading = largest >= bodySize * 1.4 ? 1 : 2
            }
            if heading > 0 {
                spans = spans.map { var span = $0; span.bold = false; return span }
                blocks.append(Block(kind: .heading(min(heading, 6)), spans: spans))
            } else {
                blocks.append(Block(kind: .paragraph, spans: spans))
            }
        }
        finishTable()
        return RichDocument(blocks: blocks).normalized()
    }
}
