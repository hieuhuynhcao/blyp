import Foundation
import libxml2

/// Reads copied HTML into blocks. libxml2 only builds a tree: no scripts, no images, and
/// `HTML_PARSE_NONET` forbids network access.
nonisolated struct HTMLReader {
    typealias Span = RichDocument.Span
    typealias Block = RichDocument.Block

    static func document(_ html: String) -> RichDocument? {
        guard html.utf8.count <= 4_000_000 else { return nil }
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_RECOVER.rawValue
            | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        guard let tree = htmlReadMemory(html, Int32(html.utf8.count), nil, "UTF-8", Int32(options)) else { return nil }
        defer { xmlFreeDoc(tree) }
        var reader = HTMLReader()
        if let root = xmlDocGetRootElement(tree) { reader.read(root, Style()) }
        reader.finish()
        return RichDocument(blocks: reader.blocks).normalized()
    }

    private struct Style { var bold = false, italic = false, code = false, preserved = false; var link: String? }

    private var blocks: [Block] = []
    private var current: Block?
    private var needsLineBreak = false
    private var quote = 0
    private var lists: [(isOrdered: Bool, number: Int)] = []
    private var isInItem = false

    private static let skipped: Set<String> = [
        "head", "script", "style", "title", "meta", "link", "noscript", "iframe", "object", "embed", "svg", "img",
        "picture", "video", "audio", "canvas", "template", "xml", "select", "input", "textarea"
    ]
    private static let blockElements: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "main", "aside", "nav", "figure", "figcaption",
        "address", "dl", "dt", "dd", "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption", "form", "fieldset", "details", "summary"
    ]

    // MARK: Blocks

    private mutating func finish() {
        if let current { blocks.append(current) }
        current = nil
        needsLineBreak = false
    }

    /// Start of a block-level element. Inside a list item it is only a new line of the item.
    private mutating func startLine() {
        if isInItem, current?.isItem == true { needsLineBreak = !(current?.spans.isEmpty ?? true) } else { finish() }
    }

    private mutating func append(_ text: String, _ style: Style) {
        var text = text
        if !style.preserved {
            text = text.replacing(/[ \t\r\n]+/, with: " ")
            let last = current?.spans.last?.text.last
            if needsLineBreak || last == nil || last == " " || last == "\n" { text = String(text.drop { $0 == " " }) }
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{A0}", with: " ")
        guard !text.isEmpty else { return }
        if current == nil {
            guard !text.allSatisfy(\.isWhitespace) else { return }
            current = Block(kind: .paragraph, quote: quote)
        }
        if needsLineBreak {
            guard !text.allSatisfy(\.isWhitespace) else { return }
            current!.spans.append(Span(text: "\n"))
            needsLineBreak = false
        }
        if case .heading = current!.kind {
            current!.spans.append(Span(text: text, italic: style.italic, code: style.code, link: style.link))
        } else {
            current!.spans.append(Span(text: text, bold: style.bold, italic: style.italic, code: style.code, link: style.link))
        }
    }

    // MARK: Tree

    private mutating func readChildren(of node: xmlNodePtr, _ style: Style) {
        var child = node.pointee.children
        while let next = child {
            read(next, style)
            child = next.pointee.next
        }
    }

    private mutating func read(_ node: xmlNodePtr, _ inherited: Style) {
        if node.pointee.type == XML_TEXT_NODE || node.pointee.type == XML_CDATA_SECTION_NODE {
            if let content = node.pointee.content { append(String(cString: content), inherited) }
            return
        }
        guard node.pointee.type == XML_ELEMENT_NODE else { return }
        let name = Self.name(node)
        guard !Self.skipped.contains(name) else { return }
        let css = Self.css(node)
        guard css["display"] != "none", css["mso-hide"] != "all" else { return }

        var style = inherited
        switch name {
        case "b", "strong": style.bold = true
        case "i", "em", "cite", "var": style.italic = true
        case "code", "kbd", "samp", "tt": style.code = true
        case "a": style.link = RichDocument.safeLink(Self.attribute(node, "href"))
        default: break
        }
        if let weight = css["font-weight"] { style.bold = weight.hasPrefix("bold") || (Int(weight) ?? 0) >= 600 }
        if let slant = css["font-style"] { style.italic = slant == "italic" || slant == "oblique" }
        if let space = css["white-space"] { style.preserved = ["pre", "pre-wrap", "break-spaces"].contains(space) }

        switch name {
        case "br":
            if current != nil { current!.spans.append(Span(text: "\n")) }
        case "hr":
            finish()
        case "h1", "h2", "h3", "h4", "h5", "h6":
            if isInItem, current?.isItem == true {
                startLine()
                readChildren(of: node, style)
            } else {
                finish()
                current = Block(kind: .heading(Int(name.dropFirst())!), quote: quote)
                readChildren(of: node, style)
                finish()
            }
        case "ul", "ol", "menu":
            finish()
            lists.append((name == "ol", (Self.attribute(node, "start").flatMap { Int($0) } ?? 1) - 1))
            let wasInItem = isInItem
            isInItem = false
            readChildren(of: node, style)
            finish()
            isInItem = wasInItem
            lists.removeLast()
        case "li":
            finish()
            var number: Int?
            if let list = lists.last, list.isOrdered {
                number = Self.attribute(node, "value").flatMap { Int($0) } ?? list.number + 1
                lists[lists.count - 1].number = number!
            }
            current = Block(kind: .item(level: max(lists.count - 1, 0), number: number), quote: quote)
            isInItem = true
            readChildren(of: node, style)
            isInItem = false
            finish()
        case "blockquote":
            finish()
            let wasInItem = isInItem
            isInItem = false
            quote += 1
            readChildren(of: node, style)
            finish()
            quote -= 1
            isInItem = wasInItem
        case "pre":
            finish()
            var code = Self.rawText(node).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{A0}", with: " ")
            while code.last == "\n" { code.removeLast() }
            if code.first == "\n" { code.removeFirst() }
            blocks.append(Block(kind: .code(code), quote: quote))
        case "table" where Self.isDataTable(node):
            finish()
            blocks.append(Block(kind: .table(Self.rows(node).map(cells)), quote: quote))
        case _ where Self.blockElements.contains(name):
            startLine()
            if let item = css["mso-list"], let level = item.firstMatch(of: /level(\d+)/).flatMap({ Int($0.1) }) {
                // Word: a paragraph styled as a list item, with its marker in an "Ignore" span.
                let marker = Self.wordMarker(node)
                current = Block(kind: .item(level: level - 1, number: marker.flatMap { Int($0.filter(\.isNumber)) }), quote: quote)
            } else if Self.attribute(node, "class") == "MsoTitle" {
                current = Block(kind: .heading(1), quote: quote)
            }
            readChildren(of: node, style)
            startLine()
        default:
            if css["mso-list"]?.lowercased() == "ignore" { return }
            readChildren(of: node, style)
        }
    }

    // MARK: Tables

    private static func rows(_ table: xmlNodePtr) -> [xmlNodePtr] {
        children(table).flatMap { child -> [xmlNodePtr] in
            switch name(child) {
            case "tr": [child]
            case "thead", "tbody", "tfoot": children(child).filter { name($0) == "tr" }
            default: []
            }
        }
    }

    private func cells(_ row: xmlNodePtr) -> [[Span]] {
        Self.children(row).filter { ["td", "th"].contains(Self.name($0)) }.flatMap { cell -> [[Span]] in
            var reader = HTMLReader()
            reader.readChildren(of: cell, Style())
            reader.finish()
            var spans: [Span] = []
            for block in reader.blocks {
                if !spans.isEmpty { spans.append(Span(text: "\n")) }
                if case .code(let code) = block.kind { spans.append(Span(text: code, code: true)) } else { spans += block.spans }
            }
            let extra = min(max((Self.attribute(cell, "colspan").flatMap { Int($0) } ?? 1) - 1, 0), 50)
            return [spans] + Array(repeating: [], count: extra)
        }
    }

    /// Mail and older pages use tables for layout; those are read as ordinary blocks.
    private static func isDataTable(_ table: xmlNodePtr) -> Bool {
        let rows = rows(table).map { children($0).filter { ["td", "th"].contains(name($0)) } }
        guard rows.contains(where: { $0.count > 1 }), attribute(table, "role") != "presentation" else { return false }
        return !rows.joined().contains { contains($0, ["table", "ul", "ol", "h1", "h2", "h3", "blockquote", "pre"]) }
    }

    // MARK: Nodes

    private static func name(_ node: xmlNodePtr) -> String {
        node.pointee.type == XML_ELEMENT_NODE ? String(cString: node.pointee.name).lowercased() : ""
    }

    private static func children(_ node: xmlNodePtr) -> [xmlNodePtr] {
        var result: [xmlNodePtr] = [], child = node.pointee.children
        while let next = child { result.append(next); child = next.pointee.next }
        return result
    }

    private static func contains(_ node: xmlNodePtr, _ names: Set<String>) -> Bool {
        children(node).contains { names.contains(name($0)) || contains($0, names) }
    }

    private static func attribute(_ node: xmlNodePtr, _ name: String) -> String? {
        guard let value = xmlGetProp(node, name) else { return nil }
        defer { xmlFree(value) }
        return String(cString: value)
    }

    private static func css(_ node: xmlNodePtr) -> [String: String] {
        guard let style = attribute(node, "style") else { return [:] }
        var result: [String: String] = [:]
        for rule in style.split(separator: ";") {
            let parts = rule.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 2 { result[parts[0].lowercased()] = parts[1].lowercased() }
        }
        return result
    }

    private static func rawText(_ node: xmlNodePtr) -> String {
        children(node).map { child in
            switch child.pointee.type {
            case XML_TEXT_NODE, XML_CDATA_SECTION_NODE: child.pointee.content.map { String(cString: $0) } ?? ""
            case XML_ELEMENT_NODE:
                if name(child) == "br" { "\n" } else if skipped.contains(name(child)) { "" } else { rawText(child) }
            default: ""
            }
        }.joined()
    }

    private static func wordMarker(_ node: xmlNodePtr) -> String? {
        for child in children(node) {
            if css(child)["mso-list"] == "ignore" { return rawText(child) }
            if let marker = wordMarker(child) { return marker }
        }
        return nil
    }
}
