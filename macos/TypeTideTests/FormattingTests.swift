import AppKit
import XCTest
@testable import TypeTide

private typealias Kind = RichDocument.Kind

@MainActor
private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)"))
}

@MainActor
private func html(_ name: String) throws -> RichDocument {
    try XCTUnwrap(HTMLReader.document(String(decoding: fixture(name), as: UTF8.self)))
}

private extension RichDocument.Block {
    var text: String { spans.map(\.text).joined() }
}

private extension RichDocument {
    func span(_ text: String) -> Span? {
        blocks.lazy.flatMap(\.spans).first { $0.text.trimmingCharacters(in: .whitespaces) == text }
    }
    var tableText: [[String]] {
        for case .table(let rows) in blocks.map(\.kind) { return rows.map { $0.map { $0.map(\.text).joined() } } }
        return []
    }
}

@MainActor
final class FormattingReaderTests: XCTestCase {
    func testChromeHTML() throws {
        let document = try html("chrome.html")
        XCTAssertEqual(document.blocks.map(\.kind), [
            .heading(2), .paragraph,
            .item(level: 0, number: nil), .item(level: 1, number: nil), .item(level: 2, number: nil), .item(level: 0, number: nil),
            .item(level: 0, number: 3), .item(level: 0, number: 4), .paragraph,
            .table([[[.init(text: "Table")], [.init(text: "Mode")]],
                    [[.init(text: "Sales")], [.init(text: "DirectQuery | live")]],
                    [[.init(text: "Targets")], [.init(text: "Import")]]]),
            .code("SELECT *\nFROM Sales;")
        ])
        XCTAssertEqual(document.blocks[1].text, "Use Dual for shared tables. See the docs and run git status.")
        XCTAssertEqual(document.span("Dual")?.bold, true)
        XCTAssertEqual(document.span("shared")?.italic, true)
        XCTAssertEqual(document.span("git status")?.code, true)
        XCTAssertEqual(document.span("the docs")?.link, "https://example.com/docs?a=1&b=2")
        XCTAssertEqual(document.blocks[7].text, "Step four\nMore about step four")
        XCTAssertEqual(document.blocks[8].quote, 1)
    }

    func testGoogleDocsHTML() throws {
        let document = try html("google-docs.html")
        XCTAssertEqual(document.blocks.map(\.kind), [
            .heading(1), .paragraph,
            .item(level: 0, number: nil), .item(level: 1, number: nil), .item(level: 2, number: nil), .item(level: 0, number: nil)
        ])
        XCTAssertEqual(document.blocks[1].text, "Sales went up again")
        XCTAssertEqual(document.span("Sales went")?.bold, false, "the wrapper <b> has font-weight:normal")
        XCTAssertEqual(document.span("up")?.bold, true)
        XCTAssertEqual(document.span("again")?.italic, true)
    }

    func testWordHTML() throws {
        let document = try html("word.html")
        XCTAssertEqual(document.blocks.prefix(5).map(\.kind), [
            .heading(1), .paragraph, .item(level: 0, number: nil), .item(level: 1, number: nil), .item(level: 0, number: 1)
        ])
        XCTAssertEqual(document.blocks[1].text, "The first phase ends in May.")
        XCTAssertEqual(document.span("first phase")?.bold, true)
        XCTAssertEqual(document.blocks[2].text, "Collect data", "the marker isn't part of the text")
        XCTAssertEqual(document.tableText, [["Owner", "Date"], ["Team A", "5 May"]])
    }

    func testTextEditRTF() throws {
        let document = try XCTUnwrap(RTFReader.document(fixture("textedit.rtf")))
        XCTAssertEqual(document.blocks.map(\.text).filter { !$0.isEmpty }, [
            "Shopping plan", "Buy fresh and cheap food at this shop.", "Fruit", "Apples", "Green ones", "Bread",
            "Pay", "Leave", "Done for today."
        ])
        XCTAssertEqual(document.blocks.prefix(8).map(\.kind), [
            .heading(1), .paragraph,
            .item(level: 0, number: nil), .item(level: 1, number: nil), .item(level: 2, number: nil), .item(level: 0, number: nil),
            .item(level: 0, number: 1), .item(level: 0, number: 2)
        ])
        XCTAssertEqual(document.span("fresh")?.bold, true)
        XCTAssertEqual(document.span("cheap")?.italic, true)
        XCTAssertEqual(document.span("this shop")?.link, "https://example.com/shop")
        XCTAssertEqual(document.tableText, [["Item", "Price"], ["Milk", "2"]])
    }

    func testScriptsImagesAndUnsafeLinksAreDropped() throws {
        // A local listener proves that nothing is fetched while reading.
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(Darwin.bind(listener, $0, size), 0)
                XCTAssertEqual(getsockname(listener, $0, &size), 0)
            }
        }
        XCTAssertEqual(listen(listener, 1), 0)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        let base = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))"

        let document = try XCTUnwrap(HTMLReader.document("""
            <!DOCTYPE html SYSTEM "\(base)/x.dtd"><link rel="stylesheet" href="\(base)/a.css">
            <p onclick="x()">Safe <b>text</b><script src="\(base)/a.js">alert(1)</script><img src="\(base)/a.png" alt="pic">
            <iframe src="\(base)"></iframe><a href="javascript:alert(1)">link</a></p><p style="display:none">hidden</p>
            """))
        XCTAssertEqual(document.plainText, "Safe text link")
        XCTAssertNil(document.span("link")?.link)
        usleep(200_000)
        XCTAssertEqual(Darwin.accept(listener, nil, nil), -1, "something connected")
    }

    func testTypedBulletsBecomeAListAndLayoutTablesDoNot() throws {
        let bullets = try XCTUnwrap(HTMLReader.document("<p>Pick <b>one</b>:<br>• Red<br>• Blue</p>"))
        XCTAssertEqual(bullets.blocks.map(\.kind), [.paragraph, .item(level: 0, number: nil), .item(level: 0, number: nil)])
        XCTAssertEqual(bullets.blocks.map(\.text), ["Pick one:", "Red", "Blue"])
        let mail = try XCTUnwrap(HTMLReader.document("<table><tr><td><table><tr><td><p>Dear all,</p><p>Hello.</p></td></tr></table></td></tr></table>"))
        XCTAssertEqual(mail.blocks.map(\.kind), [.paragraph, .paragraph])
    }
}

@MainActor
final class MarkdownTests: XCTestCase {
    func testInlineFormulasKeepTheirBrackets() {
        for text in ["Gọi \\(Q_N\\) là số quý.", "\\(x\\) và \\(y\\)"] {
            let document = RichDocument(blocks: [.init(kind: .paragraph, spans: [.init(text: text)])])
            XCTAssertEqual(Markdown.string(document), text, "sent as written")
            XCTAssertEqual(Markdown.document(text), document, "read as written")
        }
        // Without an opening bracket it is still an escaped ")".
        XCTAssertEqual(Markdown.spans("1\\) a").map(\.text), ["1) a"])
    }

    func testEveryFixtureSurvivesMarkdownAndHTML() throws {
        let documents = try [html("chrome.html"), html("google-docs.html"), html("word.html"),
                             XCTUnwrap(RTFReader.document(fixture("textedit.rtf")))]
        for document in documents {
            let markdown = Markdown.string(document), parsed = Markdown.document(markdown)
            XCTAssertEqual(Markdown.string(parsed), markdown)
            XCTAssertEqual(parsed.blocks.map(\.kind), document.blocks.map(\.kind))
            XCTAssertEqual(parsed.plainText, document.plainText)
            let again = try XCTUnwrap(HTMLReader.document(HTMLWriter.string(document)))
            XCTAssertEqual(again.blocks.map(\.kind), document.blocks.map(\.kind))
            XCTAssertEqual(again.plainText, document.plainText)
        }
    }

    func testLiteralSymbolsSurvive() {
        for text in ["2 * 3 * 4", "f(*args, **kw)", "a*b*c", "# not a heading", "> not a quote", "| not | a table",
                     "back\\slash \\* `tick`", "[x](y)", "1. not a list\n- nor this", "snake_case __init__", "a <br> b", "required*"] {
            let document = RichDocument(blocks: [.init(kind: .paragraph, spans: [.init(text: text)])])
            XCTAssertEqual(Markdown.document(Markdown.string(document)).blocks.map(\.text), [text], Markdown.string(document))
        }
        let table = RichDocument(blocks: [.init(kind: .table([[[.init(text: "a|b")], [.init(text: "c\nd")]]]))])
        XCTAssertEqual(Markdown.document(Markdown.string(table)), table)
    }

    func testNestedStyles() {
        let spans: [RichDocument.Span] = [.init(text: "a "), .init(text: "b ", bold: true), .init(text: "c", bold: true, italic: true),
                                          .init(text: " d "), .init(text: "e", italic: true)]
        XCTAssertEqual(Markdown.inline(spans), "a **b *c*** d *e*")
        XCTAssertEqual(Markdown.spans("a **b *c*** d *e*").map(\.text), ["a ", "b ", "c", " d ", "e"])
        XCTAssertEqual(Markdown.spans("an open **style").map(\.text).joined(), "an open **style")
    }
}

/// Answers each request with a function, so that pieces can be translated in any order.
private final class FunctionProvider: TranslationProvider {
    let id = "function-\(UUID())"   // never shares cached results
    let usesPrompt: Bool
    private(set) var requests: [TranslationRequest] = []
    private let reply: (TranslationRequest) -> String

    init(usesPrompt: Bool = true, _ reply: @escaping (TranslationRequest) -> String) {
        self.usesPrompt = usesPrompt
        self.reply = reply
    }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let text = reply(request)
        return AsyncThrowingStream { continuation in
            for character in text { continuation.yield(String(character)) }
            continuation.finish()
        }
    }
}

@MainActor
final class StructurePreservationTests: XCTestCase {
    override func tearDown() async throws { TranslationService.shared.providerOverride = nil }

    /// Uppercases words but leaves placeholders and syntax alone: a perfect "translator".
    private func shout(_ request: TranslationRequest) -> String { request.text.uppercased() }

    private func translate(_ text: String, document: RichDocument? = nil, prompt: PromptTemplate = .general,
                           with provider: TranslationProvider) async throws -> String {
        TranslationService.shared.providerOverride = provider
        return try await TranslationService.shared.translateFully(text: text + "", document: document, from: .english, to: .vietnamese, prompt: prompt)
    }

    private let list = """
        Before you start:
          • Open the file `config.json`
          • Read https://example.com/Guide?x=1.
              - Nested point

        1. First step
        2) Second step
        a) Option one
        """

    func testPlainTextKeepsIndentationMarkersCodeAndURLs() async throws {
        let provider = FunctionProvider(shout)
        let result = try await translate(list, with: provider)
        XCTAssertEqual(result, """
            BEFORE YOU START:
              • OPEN THE FILE `config.json`
              • READ https://example.com/Guide?x=1.
                  - NESTED POINT

            1. FIRST STEP
            2) SECOND STEP
            a) OPTION ONE
            """)
        XCTAssertEqual(provider.requests.count, 1)
        XCTAssertFalse(provider.requests[0].text.contains("config.json"))
        XCTAssertFalse(provider.requests[0].text.contains("https://"))
        XCTAssertTrue(try XCTUnwrap(provider.requests[0].formatRules).contains("⟦1⟧"))
    }

    func testReplyMissingAnItemIsTranslatedPieceByPiece() async throws {
        let document = try html("chrome.html")
        let provider = FunctionProvider { [self] request in
            request.text.contains("Back at the top") && request.text.contains("\n")
                ? shout(request).replacingOccurrences(of: "- BACK AT THE TOP\n", with: "") : shout(request)
        }
        let result = try await translate("x", document: document, with: provider)
        let translated = Markdown.document(result)
        XCTAssertGreaterThan(provider.requests.count, 5)
        XCTAssertEqual(translated.blocks.count, document.blocks.count)
        XCTAssertTrue(result.contains("- BACK AT THE TOP"))
        XCTAssertEqual(translated.span("DUAL")?.bold, true)
        XCTAssertEqual(translated.span("THE DOCS")?.link, "https://example.com/docs?a=1&b=2")
        XCTAssertEqual(translated.span("git status")?.code, true)
        XCTAssertEqual(translated.blocks.last?.kind, .code("SELECT *\nFROM Sales;"))
        XCTAssertEqual(translated.tableText.count, 3)
    }

    func testFormattedDocumentIsTranslatedInOneRequestWhenTheStructureHolds() async throws {
        let document = try html("chrome.html")
        let provider = FunctionProvider(shout)
        let result = try await translate("x", document: document, with: provider)
        XCTAssertEqual(provider.requests.count, 1)
        XCTAssertFalse(provider.requests[0].text.contains("SELECT"))
        XCTAssertEqual(Markdown.document(result).blocks.map(\.text)[2...5], ["FIRST", "SECOND", "THIRD LEVEL", "BACK AT THE TOP"])
    }

    func testLostPlaceholderIsRestoredAroundTheTranslation() async throws {
        // Drops every placeholder, whatever it is asked.
        let provider = FunctionProvider { $0.text.uppercased().replacing(/⟦\d+⟧/, with: "") }
        let result = try await translate("Run `git status` and open https://example.com/a now", with: provider)
        XCTAssertEqual(result, "RUN `git status` AND OPEN https://example.com/a NOW")
    }

    func testEngineWithoutPromptsGetsOnePieceAtATime() async throws {
        let provider = FunctionProvider(usesPrompt: false, shout)
        let result = try await translate(list, with: provider)
        XCTAssertTrue(result.contains("      - NESTED POINT\n\n1. FIRST STEP"))
        XCTAssertTrue(provider.requests.allSatisfy { !$0.text.contains("\n") })
    }

    func testWordListAfterTheTranslationIsAllowedOnlyForPromptsThatAddOne() async throws {
        let text = "First line here\nSecond line here"
        let reply: (TranslationRequest) -> String = { [self] in
            $0.text.contains("\n") ? shout($0) + "\n\n- line: dòng" : shout($0)
        }
        let learning = FunctionProvider(reply)
        let withNotes = try await translate(text, prompt: .learning, with: learning)
        XCTAssertEqual(withNotes, "FIRST LINE HERE\nSECOND LINE HERE\n\n- line: dòng")
        XCTAssertEqual(learning.requests.count, 1)
        let general = try await translate(text, prompt: .general, with: FunctionProvider(reply))
        XCTAssertEqual(general, "FIRST LINE HERE\nSECOND LINE HERE")

        // A lost line falls back to pieces, and the word list is still there.
        let lossy = FunctionProvider { [self] in
            $0.text.contains("\n") ? "FIRST LINE HERE\n\n- line: dòng" : shout($0)
        }
        let repaired = try await translate("First line here\nSecond line here\nThird", prompt: .learning, with: lossy)
        XCTAssertEqual(repaired, "FIRST LINE HERE\nSECOND LINE HERE\nTHIRD\n\n- line: dòng")
    }

    func testWrappedSentencesAreJoinedButShortLinesAreNot() {
        let wrapped = PreparedText(text: "This sentence was wrapped by a PDF viewer in the\nmiddle of a clause.\nName: Anna\nrole: admin")
        XCTAssertEqual(wrapped.units, ["This sentence was wrapped by a PDF viewer in the middle of a clause.", "Name: Anna", "role: admin"])
    }

    func testStreamNeverShowsAHalfPlaceholder() {
        var placeholders = Placeholders(avoiding: "has ⟦1⟧ already")
        let token = placeholders.token(for: "CODE")
        XCTAssertEqual(token, "⟦2⟧")
        var restorer = StreamRestorer(placeholders)
        let shown = "a \(token) b ⟦1⟧ c".map { restorer.add(String($0)) }
        XCTAssertFalse(shown.contains { $0.contains("⟦") && !$0.contains("⟧") })
        XCTAssertEqual(shown.joined() + restorer.finish(), "a CODE b ⟦1⟧ c")
    }

    func testTurningFormattingOffSendsTheTextUntouched() async throws {
        UserDefaults.standard.set(false, forKey: AppSettings.Keys.keepsFormatting)
        defer { UserDefaults.standard.removeObject(forKey: AppSettings.Keys.keepsFormatting) }
        let provider = FunctionProvider(shout)
        _ = try await translate(list, with: provider)
        XCTAssertEqual(provider.requests.map(\.text), [list])
        XCTAssertNil(provider.requests[0].formatRules)
    }

    func testAppleKeepsStructureCodeAndLinks() async throws {
        guard await AppleTranslation.status(from: .english, to: .vietnamese) == .installed else {
            throw XCTSkip("English → Vietnamese isn't installed")
        }
        let document = try html("chrome.html")
        let result = try await translate("x", document: document, with: AppleTranslationProvider())
        let translated = Markdown.document(result)
        XCTAssertEqual(translated.blocks.count, document.blocks.count, result)
        XCTAssertEqual(translated.blocks.last?.kind, document.blocks.last?.kind)
        XCTAssertTrue(result.contains("`git status`"))
        XCTAssertNotEqual(translated.blocks[1].text, document.blocks[1].text)
        let attachment = XCTAttachment(string: result)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
final class FormattingClipboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    override func setUp() async throws { pasteboard = NSPasteboard(name: .init("BlypTests.\(UUID())")) }
    override func tearDown() async throws { pasteboard.releaseGlobally() }

    private func operations(copy: @escaping () -> Void, focus: @escaping () -> Bool = { true }) -> ClipboardCaptureOperations {
        .init(press: { if $0 == Keyboard.cKey { copy() }; return true }, hasFocus: focus, restoreSelection: {})
    }

    private func copyHTML() {
        pasteboard.clearContents()
        pasteboard.setString("<ul><li>One</li><li><b>Two</b></li></ul>", forType: .html)
        pasteboard.setString("One\nTwo", forType: .string)
    }

    func testCopyReadsHTMLAndRestoresTheClipboard() async throws {
        pasteboard.setString("mine", forType: .string)
        let copied = await SelectionCapture.copyViaPasteboard(selectAll: false, pasteboard: pasteboard, operations: operations(copy: copyHTML))
        XCTAssertEqual(copied?.text, "One\nTwo")
        XCTAssertEqual(copied?.document?.blocks.count, 2)
        XCTAssertEqual(pasteboard.string(forType: .string), "mine")
        let plain = await SelectionCapture.copyViaPasteboard(selectAll: false, pasteboard: pasteboard,
                                                             operations: operations(copy: copyHTML), keepsFormatting: false)
        XCTAssertNil(plain?.document)
    }

    func testClipboardIsRestoredWhenFocusIsLostOrTheTaskIsCancelled() async {
        pasteboard.setString("mine", forType: .string)
        var focused = true
        let lost = await SelectionCapture.copyViaPasteboard(selectAll: false, pasteboard: pasteboard,
                                                            operations: operations(copy: { self.copyHTML(); focused = false }, focus: { focused }))
        XCTAssertNil(lost)
        XCTAssertEqual(pasteboard.string(forType: .string), "mine")

        var task: Task<CapturedText?, Never>?
        task = Task {
            await SelectionCapture.copyViaPasteboard(selectAll: false, pasteboard: pasteboard, operations: operations(copy: {
                task?.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.copyHTML() }   // arrives after the cancellation
            }))
        }
        let cancelled = await task?.value
        XCTAssertNil(cancelled ?? nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "mine")
    }

    func testANewerCopyByTheUserIsKept() {
        pasteboard.setString("old", forType: .string)
        let saved = PasteboardHelper.snapshot(from: pasteboard)
        FormattedText(string: "translation").write(to: pasteboard)
        let count = pasteboard.changeCount
        pasteboard.clearContents()
        pasteboard.setString("copied by the user", forType: .string)
        PasteboardHelper.restore(saved, to: pasteboard, ifUnchangedSince: count)
        XCTAssertEqual(pasteboard.string(forType: .string), "copied by the user")
    }

    func testCopyWritesHTMLRTFAndPlainText() throws {
        let markdown = "# Title\n\n- One **bold**\n    1. Two\n\n| a | b |\n| --- | --- |\n| c | d |"
        FormattedText(string: markdown, isMarkdown: true).write(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Title\n\n- One bold\n    1. Two\n\na\tb\nc\td")
        let fromHTML = try XCTUnwrap(HTMLReader.document(XCTUnwrap(pasteboard.string(forType: .html))))
        let fromRTF = try XCTUnwrap(RTFReader.document(XCTUnwrap(pasteboard.data(forType: .rtf))))
        XCTAssertEqual(fromHTML.blocks.map(\.kind), Markdown.document(markdown).blocks.map(\.kind))
        XCTAssertEqual(fromRTF.blocks.prefix(3).map(\.kind), [.heading(1), .item(level: 0, number: nil), .item(level: 1, number: 1)])
        XCTAssertEqual(fromRTF.span("bold")?.bold, true)
        XCTAssertEqual(fromRTF.tableText, [["a", "b"], ["c", "d"]])

        FormattedText(string: markdown, isMarkdown: true).write(to: pasteboard, plainOnly: true)
        XCTAssertNil(pasteboard.string(forType: .html))
        FormattedText(string: "[x](javascript:alert)", isMarkdown: true).write(to: pasteboard)
        XCTAssertFalse(try XCTUnwrap(pasteboard.string(forType: .html)).contains("javascript"))
    }

    func testCodeEditorsAndCodeOnlyCopiesStayPlain() {
        pasteboard.clearContents()
        pasteboard.setString("<div style='white-space:pre'><b>let</b> x</div>", forType: .html)
        pasteboard.setString("  let x", forType: .string)
        pasteboard.setString("{}", forType: .init("vscode-editor-data"))
        XCTAssertEqual(CapturedText(pasteboard: pasteboard, keepsFormatting: true), .init(text: "  let x"))
        pasteboard.clearContents()
        pasteboard.setString("<pre>// a comment</pre>", forType: .html)
        pasteboard.setString("// a comment", forType: .string)
        XCTAssertNil(CapturedText(pasteboard: pasteboard, keepsFormatting: true)?.document)
    }

    func testCopyIsSkippedOnlyWhenTheSelectionIsSurelyEmpty() {
        let caret = CFRange(location: 3, length: 0)
        func isEmpty(_ role: String?, _ range: CFRange?, _ selected: String?, _ value: String?) -> Bool {
            SelectionCapture.isSelectionEmpty(role: role, range: range, selectedText: selected, value: value)
        }
        XCTAssertTrue(isEmpty(kAXTextAreaRole, caret, "", "some code"))
        XCTAssertFalse(isEmpty(kAXTextAreaRole, caret, "", ""), "an editor that hides its text")
        XCTAssertFalse(isEmpty(kAXTextAreaRole, nil, nil, "text"))
        XCTAssertFalse(isEmpty("AXWebArea", caret, "", "text"))
        XCTAssertFalse(isEmpty(kAXTextAreaRole, CFRange(location: 0, length: 4), "some", "some code"))
    }

    func testReplaceIsHiddenOnlyForClearlyReadOnlyText() {
        XCTAssertTrue(SelectionCapture.isReadOnly(role: "AXWebArea", canSetText: false))
        XCTAssertFalse(SelectionCapture.isReadOnly(role: "AXWebArea", canSetText: true))
        XCTAssertFalse(SelectionCapture.isReadOnly(role: kAXTextAreaRole, canSetText: false))
        XCTAssertFalse(SelectionCapture.isReadOnly(role: nil, canSetText: false))
    }

    func testRewritePrefersACopyWithFormatting() async {
        let rich = CapturedText(text: "One", document: .init(blocks: [.init(kind: .heading(1), spans: [.init(text: "One")])]))
        var requests: [Bool] = []
        let selected = await SelectionCapture.captureForRewrite(
            context: .init(selectedText: "One", selectedRange: CFRange(location: 0, length: 3), value: "One two", isEditable: true),
            prefersCopy: true) { requests.append($0); return rich }
        XCTAssertEqual(selected?.document, rich.document)
        XCTAssertEqual(selected?.isWholeField, false)
        XCTAssertEqual(requests, [false], "a selection never expands to the whole field")
        let fallback = await SelectionCapture.captureForRewrite(
            context: .init(selectedText: "One", selectedRange: CFRange(location: 0, length: 3), isEditable: true),
            prefersCopy: true) { _ in nil }
        XCTAssertEqual(fallback?.text, "One")
    }
}

@MainActor
final class DocumentRendererTests: XCTestCase {
    func testEarlierTextIsStableWhileStreaming() throws {
        let markdown = Markdown.string(try html("chrome.html"))
        var previous: (text: NSAttributedString, lastBlock: Int)?
        for count in stride(from: 1, through: markdown.count, by: 3) {
            let next = DocumentRenderer.render(Markdown.document(String(markdown.prefix(count))), fontSize: 14, color: .black)
            if let previous {
                let range = NSRange(location: 0, length: min(previous.lastBlock, next.text.length))
                XCTAssertEqual(previous.text.attributedSubstring(from: range).string, next.text.attributedSubstring(from: range).string)
            }
            previous = next
        }
    }
}
