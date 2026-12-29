import AppKit
import XCTest
@testable import TypeTide

/// Footnote numbers that a PDF puts right behind a word. The fixtures were copied in Brave and Preview from a PDF made for these tests.
@MainActor
final class FootnoteTests: XCTestCase {
    private func isWord(_ word: String) -> Bool { Hyphenation.isInDictionary(word, language: .english) }
    private func prepare(_ text: String, joinsLines: Bool = true) -> PreparedText {
        PreparedText(text: text, joinsLines: joinsLines, isWord: isWord)
    }
    /// The numbers it found, in order.
    private func marks(_ text: String) -> [String] {
        FootnoteMarks.pieces(of: prepare(text).identity).filter(\.isMark).map(\.text)
    }
    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)"), encoding: .utf8)
    }

    // MARK: Finding

    func testNumbersBehindWords() {
        XCTAssertEqual(marks("We extend the indexing technique9 that earlier systems introduced."), ["9"])
        XCTAssertEqual(marks("The same idea appears in web search.9 Later systems changed it."), ["9"])
        XCTAssertEqual(marks("They combined it with language models,12 which made results easier to read."), ["12"])
        XCTAssertEqual(marks("Most teams follow the original recipe3"), ["3"])
        XCTAssertEqual(marks("This needs a lot of fine-tuning7 before it works."), ["7"])
    }

    func testNumbersBeforeAWebAddress() {
        let prepared = prepare("Read the notes below.\n11https://example.com/a\n12https://example.org/b")
        XCTAssertEqual(FootnoteMarks.pieces(of: prepared.identity).filter(\.isMark).map(\.text), ["11", "12"])
        XCTAssertTrue(prepared.identity.contains("https://example.com/a"))
        XCTAssertEqual(marks("See page 11 https://example.com/a for more."), [])
    }

    func testNamesAndNumbersStay() {
        for text in ["We store MP3 and GPT4 files, then run T5 on CO2 data with x2 and utf8 text.",
                     "The hash is sha256 and the score is top5, computed with word2vec on the A100.",
                     "Open report12.pdf and notes.12 or image9.png in the folder called data.",
                     "Use python3 with base64 on windows11, then compare version2 and version3 of it.",
                     "Look at table3, figure2 and section4, then repeat step2 for the test1 group.",
                     "The rate rose to 4.12 in 2024, about 3,12 points higher than in the year 1999.",
                     "The value of rate.12 is small, and config.9 file names are fine as they are.",
                     "The variables beta1 and beta2 are set, and alpha9 is unused in this model.",
                     "Set the field price9 = 4 and call total12() before user_name9 or path/name9 is read.",
                     "We compared sample9 with sample12 and found that both were broken in one way.",
                     "The server listens on port80 and the ratio:12 is not a note in this text here.",
                     "apple,12\nbanana,15", "button9", "Read `the technique9 here` as code in this long sentence.",
                     "The plan covers 20years and week12 of the season, which ends in week14 for us.",
                     "Files in \"latin1\" and (rarely) koi8 still exist, so read the 'chapter9' setting first.",
                     "New assembly for powerpc64 and mips64 was added, and the graphite2 backend works on solaris2 again.",
                     "The gnome3 session and the salsa20 cipher are supported, and stream2 is the one to open here.",
                     "He scored higher12% than the others in the group who were asked about it."] {
            XCTAssertEqual(marks(text), [], text)
        }
    }

    func testOnlyWhenReadingAndOnlyKnownWords() {
        XCTAssertFalse(prepare("We extend the indexing technique9 that others made.", joinsLines: false).hasNotes)
        XCTAssertEqual(marks("We extend the indexing tecknikue9 that others made."), [])
    }

    // MARK: Joining

    func testAShortLineThatEndsWithANoteGoesOn() {
        XCTAssertEqual(prepare("The indexing technique9\n that earlier systems made").units.count, 1)
        XCTAssertEqual(prepare("Most of them follow the recipe3\nand change the last step").units.count, 1)
        XCTAssertEqual(prepare("Most of them follow the recipe3\n\nand change the last step").units.count, 2)
        XCTAssertEqual(prepare("Most of them follow the recipe3\nThe last step differs").units.count, 2)
        XCTAssertEqual(prepare("They have 9\nand more").units.count, 2, "not a note")
    }

    func testCopiedPages() throws {
        for name in ["footnotes-brave.txt", "footnotes-preview.txt"] {
            let prepared = prepare(try fixture(name))
            let found = FootnoteMarks.pieces(of: prepared.identity).filter(\.isMark).map(\.text)
            // "technique9" is there twice: that could be a name, so both stay as they are.
            XCTAssertEqual(found, ["10", "12", "3", "12", "14", "11", "12"], name)
            XCTAssertTrue(prepared.request.contains("GPT4 and MP3 files on version 2.5"), name)
            XCTAssertFalse(prepared.units.contains { $0.hasPrefix("and change") }, name)
        }
    }

    // MARK: Putting back

    private func reply(_ text: String, to source: String) -> String? {
        prepare(source).accept(text, allowsNotes: false).map(shown)
    }
    /// "⁹" for a mark, to read the tests easily.
    private func shown(_ text: String) -> String {
        FootnoteMarks.pieces(of: text).map { piece in piece.isMark ? "[" + piece.text + "]" : piece.text }.joined()
    }

    func testAModelKeepsMostMarksInPlace() {
        let source = "We extend the technique9 that earlier systems made. It is used in web search,12 and it works."
        XCTAssertEqual(reply("Chúng tôi mở rộng kỹ thuật ⟦1⟧ của các hệ thống trước. Nó dùng trong tìm kiếm web,⟦2⟧ và chạy tốt.", to: source),
                       "Chúng tôi mở rộng kỹ thuật[9] của các hệ thống trước. Nó dùng trong tìm kiếm web,[12] và chạy tốt.")
        // Missing or doubled: never lost, never twice.
        XCTAssertEqual(reply("Chúng tôi mở rộng kỹ thuật của các hệ thống trước. Nó dùng trong tìm kiếm web,⟦2⟧ và ⟦2⟧ chạy tốt.", to: source),
                       "Chúng tôi mở rộng kỹ thuật của các hệ thống trước.[9] Nó dùng trong tìm kiếm web,[12] và chạy tốt.")
    }

    func testMarksStayOnTheirOwnLine() {
        let source = "- We extend the technique9 that others made\n- It is used in web search,12 and works"
        XCTAssertEqual(reply("- Mở rộng kỹ thuật của người khác\n- Dùng trong tìm kiếm ⟦1⟧web,⟦2⟧ và chạy", to: source),
                       "- Mở rộng kỹ thuật của người khác[9]\n- Dùng trong tìm kiếm web,[12] và chạy")
    }

    /// Apple translates the sentence as if the number weren't there; a second translation only shows the place.
    private struct Engine: TranslationProvider {
        let id = "engine"
        var usesPrompt: Bool { false }
        let answers: [String: String]
        func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.yield(answers[request.text] ?? "?"); $0.finish() }
        }
    }

    private func translate(_ text: String, _ answers: [String: String]) async throws -> String {
        shown(try await {
            var full = ""
            for try await event in TranslationService.shared.stream(text: text, from: .english, to: .vietnamese, joinsLines: true,
                                                                    useCache: false, using: Engine(answers: answers)) {
                switch event {
                case .delta(let text): full += text
                case .replace(let text): full = text
                case .reset: full = ""
                case .warning: XCTFail("warning")
                }
            }
            return full
        }())
    }

    func testAnEngineWithoutPromptsTranslatesWholeSentences() async throws {
        let source = "Most teams follow the original recipe3\nand change only the last step."
        let clean = "Most teams follow the original recipe and change only the last step."
        let marked = "Most teams follow the original recipe⟦1⟧ and change only the last step."
        var result = try await translate(source, [clean: "Hầu hết các đội làm theo công thức gốc và chỉ đổi bước cuối.",
                                                  marked: "Đa số đội theo công thức gốc⟦1⟧ và thay bước cuối."])
        XCTAssertEqual(result, "Hầu hết các đội làm theo công thức gốc[3] và chỉ đổi bước cuối.")
        // The words behind it say where it belongs when the ones in front differ.
        result = try await translate(source, [clean: "Hầu hết các đội làm theo công thức gốc hơn và chỉ đổi bước cuối.",
                                              marked: "Hầu hết các đội làm theo công thức gốc⟦1⟧ và chỉ đổi một bước."])
        XCTAssertEqual(result, "Hầu hết các đội làm theo công thức gốc hơn[3] và chỉ đổi bước cuối.")
        // Behind a comma the next words may differ.
        result = try await translate("The idea appears in web search,9 which made the results better.",
                                     ["The idea appears in web search, which made the results better.": "Ý này có trong tìm kiếm web, giúp kết quả tốt hơn.",
                                      "The idea appears in web search,⟦1⟧ which made the results better.": "Ý này có trong tìm kiếm web,⟦1⟧ điều này giúp kết quả tốt hơn."])
        XCTAssertEqual(result, "Ý này có trong tìm kiếm web,[9] giúp kết quả tốt hơn.")
        // The place isn't sure, or the code got lost.
        for other in ["Đa số đội theo công thức gốc⟦1⟧ rồi đổi bước cuối.", "Đa số đội theo cách làm cũ⟦1⟧ rồi đổi bước cuối.", "Đa số đội theo công thức gốc."] {
            result = try await translate(source, [clean: "Hầu hết các đội làm theo công thức gốc và chỉ đổi bước cuối.", marked: other])
            XCTAssertEqual(result, "Hầu hết các đội làm theo công thức gốc và chỉ đổi bước cuối.[3]")
        }
    }

    func testAMarkedWebAddressIsNotTranslated() async throws {
        let result = try await translate("The list is online.\n11https://example.com/a", ["The list is online.": "Danh sách ở trên mạng."])
        XCTAssertEqual(result, "Danh sách ở trên mạng.\n[11]https://example.com/a")
    }

    // MARK: Showing and copying

    func testShownRaisedAndCopiedAsInTheSource() throws {
        // Without a source, as for Apple Translation.
        let text = FormattedText(string: "Mở rộng kỹ thuật" + FootnoteMarks.mark("9") + " này.")
        XCTAssertEqual(text.plain, "Mở rộng kỹ thuật9 này.")
        let shown = text.attributed(fontSize: 14, color: .black)
        XCTAssertEqual(shown.string, "Mở rộng kỹ thuật9 này.")
        let place = (shown.string as NSString).range(of: "9").location
        XCTAssertGreaterThan(try XCTUnwrap(shown.attribute(.baselineOffset, at: place, effectiveRange: nil) as? Double), 0)
        XCTAssertLessThan(try XCTUnwrap(shown.attribute(.font, at: place, effectiveRange: nil) as? NSFont).pointSize, 14)

        let pasteboard = NSPasteboard(name: .init("FootnoteTests.\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        text.write(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Mở rộng kỹ thuật9 này.")
        XCTAssertTrue(try XCTUnwrap(pasteboard.string(forType: .html)).contains("kỹ thuật<sup>9</sup> này."))
        XCTAssertTrue(try XCTUnwrap(pasteboard.data(forType: .rtf).map { String(decoding: $0, as: UTF8.self) }).contains("\\super"))
        FormattedText.write(NSRange(location: 0, length: shown.length), of: shown, to: pasteboard, keepsFormatting: false)
        XCTAssertEqual(pasteboard.string(forType: .string), "Mở rộng kỹ thuật9 này.")
    }

    func testNextToSymbolsOfAnLLM() {
        let text = FormattedText(string: "Gọi $Q_N$" + FootnoteMarks.mark("9") + " là số.", source: SymbolSource("Let QN9 be"))
        XCTAssertEqual(text.attributed(fontSize: 14, color: nil).string, "Gọi QN9 là số.")
    }
}
