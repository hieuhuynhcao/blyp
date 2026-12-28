import ApplicationServices
import XCTest
@testable import TypeTide

/// Uppercases every request and remembers it.
private final class ShoutingProvider: TranslationProvider {
    let id = "shout-\(UUID())"   // never shares cached results
    private(set) var requests: [String] = []

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request.text)
        return AsyncThrowingStream { $0.yield(request.text.uppercased()); $0.finish() }
    }
}

/// Lines are only joined for reading; text that will be replaced keeps every line.
@MainActor
final class LineKeepingTests: XCTestCase {
    /// Two chat lines that look exactly like a sentence wrapped by a PDF.
    private let chat = "i will send you the report later this afternoon\nthanks for waiting"
    private var provider: ShoutingProvider!

    override func setUp() async throws {
        provider = ShoutingProvider()
        TranslationService.shared.providerOverride = provider
        RewriteTarget.currentOverride = { RewriteTarget(processID: 1, field: AXUIElementCreateApplication(1001)) }
    }

    override func tearDown() async throws {
        TranslationService.shared.providerOverride = nil
        RewriteTarget.currentOverride = nil
        TextReplacer.replacementOverride = nil
        PopupController.shared.close()
    }

    /// Only for this process: other test classes run at the same time and share the real settings.
    private func withPreview(_ isOn: Bool, _ body: () async throws -> Void) async rethrows {
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging([AppSettings.Keys.rewritePreview: isOn]) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        try await body()
    }

    private func rewrite() async {
        let capture = RewriteCapture(text: chat, document: nil, isWholeField: true, element: nil, selectedRange: nil, method: .accessibility)
        await TriggerController.shared.startRewrite {
            await TriggerController.shared.rewrite(capture, in: .current(), action: .foreignReplace, requestID: $0)
        }.value
    }

    /// Waits for the popup to finish and returns what the engine was sent since the last call.
    private func finished(_ model: TranslationPopupModel, after count: Int) async throws -> [String] {
        for _ in 0..<200 where provider.requests.count <= count || model.phase != .complete { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .complete)
        return Array(provider.requests.dropFirst(count))
    }

    func testDirectRewriteKeepsChatLines() async {
        var pasted: [String] = []
        TextReplacer.replacementOverride = { text, _ in pasted.append(text) }
        await withPreview(false) { await rewrite() }
        XCTAssertEqual(provider.requests, [chat])
        XCTAssertEqual(pasted, [chat.uppercased()])
    }

    func testRewritePreviewKeepsChatLinesWhateverIsChanged() async throws {
        try await withPreview(true) {
            await rewrite()
            let model = try XCTUnwrap(PopupController.shared.currentModel)
            var sent = try await finished(model, after: 0)
            XCTAssertEqual(sent, [chat])
            let changes: [(String, () -> Void)] = [
                ("retry", { model.onRetry?() }),
                ("language", { model.onRetarget?(.french) }),
                ("prompt", { model.onPromptChange?(.learning) }),
                ("LLM", { model.targetLanguage = .spanish; model.onProfileChange?(.apple) })
            ]
            for (name, change) in changes {
                let count = provider.requests.count
                change()
                sent = try await finished(model, after: count)
                XCTAssertEqual(sent, [chat], name)
            }
        }
    }

    func testServicesKeepChatLines() async throws {
        let pasteboard = NSPasteboard(name: .init("LineKeepingTests.\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(chat, forType: .string)
        var error: NSString = ""
        SystemServiceProvider.shared.translateSelection(pasteboard, userData: "", error: &error)
        for _ in 0..<200 where pasteboard.string(forType: .string) == chat { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(pasteboard.string(forType: .string), chat.uppercased())
    }

    func testReadingJoinsLinesOnlyWhenTheSourceCannotSurelyBeEdited() async throws {
        let joined = chat.replacingOccurrences(of: "\n", with: " ")
        for (isEditable, expected) in [(true, chat), (nil, joined), (false, joined)] as [(Bool?, String)] {
            provider = ShoutingProvider()   // nothing cached yet
            TranslationService.shared.providerOverride = provider
            var count = 0
            TriggerController.shared.presentRead(text: chat, element: nil, range: nil, isEditable: isEditable, dismissOnInteraction: false)
            let model = try XCTUnwrap(PopupController.shared.currentModel)
            var sent = try await finished(model, after: count)
            XCTAssertEqual(sent, [expected], "\(isEditable as Any)")
            for change in [{ model.onRetry?() }, { model.onRetarget?(.french) }] {
                count = provider.requests.count
                change()
                sent = try await finished(model, after: count)
                XCTAssertEqual(sent, [expected], "\(isEditable as Any)")
            }
            PopupController.shared.close()
        }
    }

    func testCacheIsSeparateForJoinedAndKeptLines() async throws {
        let joined = chat.replacingOccurrences(of: "\n", with: " ")
        let service = TranslationService.shared
        // The joined text equals this one-line text, so only the mode can tell their keys apart.
        for (text, joinsLines) in [(chat, true), (chat, false), (joined, false)] {
            _ = try await service.translateFully(text: text, from: .english, to: .vietnamese, joinsLines: joinsLines)
        }
        XCTAssertEqual(provider.requests, [joined, chat, joined])
        let again = try await service.translateFully(text: chat, from: .english, to: .vietnamese)
        XCTAssertEqual(again, chat.uppercased())
        XCTAssertEqual(provider.requests.count, 3, "same text and mode comes from the cache")
    }
}

/// Which line breaks reading undoes. All texts are written for these tests.
final class LineJoiningRuleTests: XCTestCase {
    private func read(_ text: String) -> String { PreparedText(text: text).identity }

    private func assertJoined(_ text: String, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(read(text), expected, line: line)
        XCTAssertEqual(PreparedText(text: text, joinsLines: false).identity, text, "kept when it will be replaced", line: line)
    }
    private func assertKept(_ text: String, line: UInt = #line) { XCTAssertEqual(read(text), text, line: line) }

    // MARK: Joined

    func testNextLineStartsWithAParenthesisOrNumber() {
        assertJoined("""
            If the kettle leaks after the first week, please call our repair desk at
            (555) 010-0199 and have the receipt ready, because the person who answers
            will ask for it. The desk is open on weekdays and handles about
            40 calls a day.
            """, """
            If the kettle leaks after the first week, please call our repair desk at (555) 010-0199 and have the receipt ready, \
            because the person who answers will ask for it. The desk is open on weekdays and handles about 40 calls a day.
            """)
    }

    func testNextLineStartsWithACapital() {
        assertJoined("""
            The survey was paid for by a small grant that came from the Harbor City
            Department of Parks, which had asked for a count of every tree that was
            planted since the storm.
            """, """
            The survey was paid for by a small grant that came from the Harbor City Department of Parks, \
            which had asked for a count of every tree that was planted since the storm.
            """)
    }

    func testNextLineStartsWithAURL() {
        assertJoined("""
            The full list of trees and the map that goes with it can be found online at
            https://example.com/trees and will be updated whenever a new street has been
            counted by the team.
            """, """
            The full list of trees and the map that goes with it can be found online at https://example.com/trees \
            and will be updated whenever a new street has been counted by the team.
            """)
    }

    func testAURLCountsWithItsRealLength() {
        // Masked as ⟦1⟧ the first line would look half empty.
        assertJoined("""
            Read https://example.com/reports/2024/harbor-trees first and then ask
            Maria for the older notes, which are kept in the green cabinet by the
            door.
            """, """
            Read https://example.com/reports/2024/harbor-trees first and then ask Maria for the older notes, \
            which are kept in the green cabinet by the door.
            """)
    }

    func testWrappedListItems() {
        assertJoined("""
            • Water the young trees twice a week during the first summer, and ask the
            Harbor City office for a second hose when the street is longer than usual
            and the tap is far away.
            • Report broken branches.
            1. Take a picture of the branch.
            """, """
            • Water the young trees twice a week during the first summer, and ask the Harbor City office for a second hose \
            when the street is longer than usual and the tap is far away.
            • Report broken branches.
            1. Take a picture of the branch.
            """)
    }

    // MARK: Kept

    func testPoem() {
        assertKept("""
            The harbor sleeps beneath a silver moon tonight
            The gulls have folded up their wings of white
            And every boat that rocked upon the bay
            Now dreams of islands half a world away
            """)
    }

    func testAddressAndLabels() {
        assertKept("""
            Harbor City Tree Office
            Department of Parks and Gardens
            1200 North Lighthouse Avenue, Building 4
            Harbor City, HC 01234
            """)
        assertKept("""
            Name: Anna Larsen of the Harbor City Tree Office
            Address: 1200 North Lighthouse Avenue, Building 4
            Phone: (555) 010-0199
            role: administrator
            """)
        // A label after real prose stays on its own line.
        assertJoined("""
            Send the form to the office that is nearest to you before the end of the
            month, and write the following on the envelope so that it reaches the team
            Attention: Tree Office
            """, """
            Send the form to the office that is nearest to you before the end of the \
            month, and write the following on the envelope so that it reaches the team
            Attention: Tree Office
            """)
    }

    func testLogAndCode() {
        assertKept("""
            2024-03-01 10:00:01 INFO worker started with 8 threads and a queue of 200
            2024-03-01 10:00:02 WARN queue is nearly full, slowing the producer down
            retrying the connection to the database in 5 seconds because it was closed
            2024-03-01 10:00:07 INFO connection restored after two attempts by worker 3
            """.replacingOccurrences(of: "down\nretrying", with: "down.\nretrying"))
        assertKept("""
            let total = orders.filter { $0.isPaid }.map(\\.amount).reduce(0, +)
            let average = total / Double(max(orders.count, 1)) // never divide by 0
            Logger.shared.log("average is \\(average) for \\(orders.count) orders")
            """)
        // One line of code is enough to leave the new rule off for its neighbours.
        assertJoined("""
            The helper below returns the number of trees that were counted on a given
            street and it is called by the report. It was written by the people at the
            Harbor office.
            func count(on street: String) -> Int { trees[street]?.count ?? 0 }
            """, """
            The helper below returns the number of trees that were counted on a given \
            street and it is called by the report. It was written by the people at the
            Harbor office.
            func count(on street: String) -> Int { trees[street]?.count ?? 0 }
            """)
    }

    func testTableOfContents() {
        assertKept("""
            1.1 Why the city counts its trees every year ............ 3
            1.2 How the streets were chosen for the survey ......... 12
            Appendix with every street and its number of trees ..... 48
            """)
        assertKept("""
            Why the city counts its trees every year and what it does with 3
            the numbers 5
            How the streets were chosen for the survey and by whom it was 12
            Appendix with every street and its number of trees 48
            """)
    }

    func testShortChat() {
        assertKept("are you home\nyes just got here\nOK see you at 7\n(bring the keys)")
    }

    func testParagraphsAndHeadingsNextToEachOther() {
        assertJoined("""
            How we counted
            The team walked down every street in the city and wrote down each tree that
            was taller than a person.
            Results
            Most of the trees were found near the water, where the soil is deep and the
            wind is mild in winter. "It was a surprise to all of us in the tree office."
            Next year the team will count the parks.
            """, """
            How we counted
            The team walked down every street in the city and wrote down each tree that \
            was taller than a person.
            Results
            Most of the trees were found near the water, where the soil is deep and the \
            wind is mild in winter. "It was a surprise to all of us in the tree office."
            Next year the team will count the parks.
            """)
    }

    func testFullnessLooksAtTheLineItselfNotTheJoinedText() {
        // "taller than a person" is short, so the heading after it stays, however long the joined text is.
        assertJoined("""
            The team walked down every street in the city and wrote down each tree that
            was taller than a person
            Results of the survey
            """, """
            The team walked down every street in the city and wrote down each tree that \
            was taller than a person
            Results of the survey
            """)
    }

    func testListMarkersThatAreNotRealListsYet() {
        for marker in ["(a)", "(2)", "[3]", "2.1", "IV.", "✓"] {
            let text = """
                Every volunteer gets a map, a pencil and a list of the streets that have
                not been counted yet, and is asked to follow these rules on the way there
                \(marker) Walk on the left side
                """
            XCTAssertTrue(read(text).hasSuffix("\n\(marker) Walk on the left side"), marker)
            XCTAssertTrue(read(text).contains("have not"), marker)
        }
    }

    func testNoEvidenceOfWrappingKeepsEveryLine() {
        assertKept("""
            Harbor City Counts Its Trees Again After the Long Winter Storm
            Volunteers Wanted for the Second Weekend of the Spring Survey
            Lighthouse Avenue Closed on Sunday Because of the Planting Day
            """)
    }
}

/// Words a PDF broke at the end of a line. These go through the service, so they use the real macOS dictionary.
@MainActor
final class HyphenationTests: XCTestCase {
    override func tearDown() async throws { TranslationService.shared.providerOverride = nil }

    private func sent(_ text: String, joinsLines: Bool = true) async throws -> String {
        let provider = ShoutingProvider()
        TranslationService.shared.providerOverride = provider
        for try await _ in TranslationService.shared.stream(text: text, from: .english, to: .vietnamese, joinsLines: joinsLines) {}
        return provider.requests.joined(separator: "|")
    }

    func testABrokenWordIsPutBackTogether() async throws {
        let result = try await sent("The agreement about the river was signed by nine coun-\ntries in the spring.")
        XCTAssertEqual(result, "The agreement about the river was signed by nine countries in the spring.")
    }

    /// The dictionary also has "ment", "ing" and "com", which are only parts of words here.
    func testPrefixesAndSuffixesAreNotWordsOfTheirOwn() async throws {
        for (first, second) in [("arrange", "ment"), ("measure", "ments"), ("train", "ing"), ("com", "pare"), ("inter", "national"), ("teach", "er")] {
            let result = try await sent("The people of the harbor were talking about \(first)-\n\(second) all day long.")
            XCTAssertEqual(result, "The people of the harbor were talking about \(first)\(second) all day long.")
        }
    }

    func testRealHyphensStay() async throws {
        for (first, second) in [("well-", "known"), ("long-", "term"), ("re-", "sign"), ("state-of-the-", "art"), ("two-", "thirds")] {
            let result = try await sent("The people of the harbor were talking about a \(first)\n\(second) plan for the trees.")
            XCTAssertEqual(result, "The people of the harbor were talking about a \(first)\(second) plan for the trees.")
        }
    }

    func testTheSelectionItselfCanSettleIt() async throws {
        // No dictionary has this name.
        var result = try await sent("Blorvik is a small town. Many people visit the market in Blor-\nvik every year.")
        XCTAssertEqual(result, "Blorvik is a small town. Many people visit the market in Blorvik every year.")
        result = try await sent("Many people who live near the water visit the market in Blor-\nvik every year.")
        XCTAssertEqual(result, "Many people who live near the water visit the market in Blor-vik every year.", "unsure")
        // "coop" is in the dictionary, but this text writes it with a hyphen.
        result = try await sent("Our co-op is open. Everyone in the street is a member of the co-\nop since May.")
        XCTAssertEqual(result, "Our co-op is open. Everyone in the street is a member of the co-op since May.")
    }

    func testSoftHyphensAlwaysGo() async throws {
        var result = try await sent("The market in Blor\u{AD}\nvik is open.")
        XCTAssertEqual(result, "The market in Blorvik is open.")
        result = try await sent("The market in Blor\u{AD}\n\nNext page")
        XCTAssertEqual(result, "The market in Blor\n\nNext page")
    }

    func testReplacedTextKeepsItsHyphens() async throws {
        for hyphen in ["-", "\u{AD}"] {
            let text = "The agreement about the river was signed by nine coun\(hyphen)\ntries in the spring."
            let result = try await sent(text, joinsLines: false)
            XCTAssertEqual(result, text)
        }
    }
}

/// A two-column paper as Chromium copies it: it joins hyphenated lines itself, so some are two or three columns long.
/// `paper-brave.txt` was copied in Brave from a PDF made for these tests.
final class TwoColumnPaperTests: XCTestCase {
    private func read(_ text: String) -> String { PreparedText(text: text).identity }
    private func assertKept(_ text: String, line: UInt = #line) { XCTAssertEqual(read(text), text, line: line) }

    func testPaperCopiedFromBrave() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "paper-brave", withExtension: "txt"))
        let lines = read(try String(contentsOf: url, encoding: .utf8)).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 11, lines.joined(separator: "\n"))
        XCTAssertEqual(lines[0], "1 Introduction")
        XCTAssertTrue(lines[1].hasPrefix("Large gardens have become a common sight in coastal towns, and recent observations suggest that their watering"))
        XCTAssertTrue(lines[1].hasSuffix("combining temperature measurements with information that volunteers collected."))
        XCTAssertEqual(lines[2], """
            Our procedure relies on models known as Leafy Layout Maps (LLMs), which describe the arrangement of branches and the \
            characteristics of the surrounding soil. Similar arrangements were investigated by several authors (Marlowe and Quint, \
            2011; Oduya et al., 2014; Lindqvist and Harrow, 2016; Benedetti, 2019; Tamsin and Overbeck, 2021), although none of them \
            considered the influence of Harbor City weather.
            """)
        XCTAssertEqual(lines[4], "2 Method")
        XCTAssertEqual(lines.suffix(3), ["Contributions of this report", "We describe a procedure that volunteers can follow.",
                                         "We publish measurements for eleven coastal towns."])
    }

    func testAnAbbreviationInBracketsStartsTheNextLine() {
        XCTAssertEqual(read("""
            The reading group used a set of Leafy Layout Maps
            (LLMs) to plan the garden, and every member agreed that the arrangement was easier to understand than before when
            Harbor City printed its own maps on thin paper
            and nobody could read them.
            """), """
            The reading group used a set of Leafy Layout Maps (LLMs) to plan the garden, and every member agreed that the \
            arrangement was easier to understand than before when Harbor City printed its own maps on thin paper \
            and nobody could read them.
            """)
    }

    func testACitationBrokenAfterASemicolon() {
        XCTAssertEqual(read("""
            Gardens near the sea were studied by many people
            before us (Marlowe and Quint, 2011; Oduya, 2014;
            Lindqvist and Harrow, 2016; Benedetti et al.
            2019; Tamsin, 2021), and most of them agree that
            the wind matters more than the rain does.
            The next part describes our own garden.
            """), """
            Gardens near the sea were studied by many people before us (Marlowe and Quint, 2011; Oduya, 2014; \
            Lindqvist and Harrow, 2016; Benedetti et al. 2019; Tamsin, 2021), and most of them agree that \
            the wind matters more than the rain does.
            The next part describes our own garden.
            """)
    }

    func testNamesNumbersAndBracketsDoNotTurnTheRuleOff() {
        let text = """
            No part of this book may be copied or shared in any form without the
            written consent of the owner. Requests should be sent to the office at
            (555) 010-4477, fax (555) 010-4478, or by letter to the Permissions
            Department, Example Press, 12 River Street, Springfield, or by phone to
            Anna Example, Head of Rights, at the same address. The terms are set by
            Example Press for all countries.
            """
        XCTAssertEqual(read(text), text.replacing("\n", with: " "))
    }

    /// The web address counts as it was written, not as the capital-free mark that stands in for it.
    func testAWebAddressIsNotACapital() {
        let text = """
            The timetable of the garden club is printed every spring and
            sent to all members. Anyone else can read it for free at
            https://garden.example/timetable or ask for a copy from
            Anna Example, who keeps the list, at the front desk of the
            Harbor City library on weekdays.
            """
        XCTAssertEqual(read(text), text.replacing("\n", with: " "))
    }

    /// Nothing here goes on in lowercase, so an address alone must not turn the rule on.
    func testTitlesFollowedByWebAddresses() {
        assertKept("""
            A short history of gardens along the northern coast
            https://garden.example/history
            How to read the wind before the first autumn storm
            https://garden.example/wind
            """)
    }

    func testAListWithoutBulletsAndOneWrappedItem() {
        // The older rule joins the wrapped item; the new one must not go on to join the others.
        XCTAssertEqual(read("""
            Bring a pair of gloves that are thick enough for thorns
            Leave the gate open for the people who come after you
            Write the name of the street on every sheet before you
            hand it in
            Ask the office for a map of the northern districts now
            Return the pencils and the boards when you are finished
            """), """
            Bring a pair of gloves that are thick enough for thorns
            Leave the gate open for the people who come after you
            Write the name of the street on every sheet before you hand it in
            Ask the office for a map of the northern districts now
            Return the pencils and the boards when you are finished
            """)
    }

    func testChatWithOneVeryLongMessage() {
        assertKept("""
            Good morning everyone
            I walked past the harbor this morning and the big tree next to the bakery has lost a branch, so please take the other street if you come by bike because the path is blocked
            Thanks for telling us
            On my way
            """)
    }

    func testParagraphsAndHeadingsBetweenLongLines() {
        XCTAssertEqual(read("""
            Results
            The first garden needed less water than we had
            expected, although the summer was dry and the soil in the northern part of the town is known to be poor and full of stones.
            The second garden was larger, and it stood closer
            to the sea than the first one.
            Discussion
            Both gardens did well.
            """), """
            Results
            The first garden needed less water than we had expected, although the summer was dry and the soil \
            in the northern part of the town is known to be poor and full of stones.
            The second garden was larger, and it stood closer to the sea than the first one.
            Discussion
            Both gardens did well.
            """)
    }

    func testASoftHyphenBeforeACapitalIsARealOne() {
        XCTAssertEqual(read("The committee signed the Harbor\u{AD}\nAlder treaty."), "The committee signed the Harbor-Alder treaty.")
        XCTAssertEqual(read("The committee signed nine coun\u{AD}\ntries up."), "The committee signed nine countries up.")
    }
}

/// Preview copies every line of a PDF as a paragraph of its own. The fixtures were copied in Preview from PDFs made for these tests.
@MainActor
final class PreviewTests: XCTestCase {
    private func copied(_ name: String) throws -> CapturedText {
        let pasteboard = NSPasteboard(name: .init("PreviewTests.\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        for (type, ending) in [(NSPasteboard.PasteboardType.html, "html"), (.string, "txt")] {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ending))
            pasteboard.setData(try Data(contentsOf: url), forType: type)
        }
        return try XCTUnwrap(CapturedText(pasteboard: pasteboard, keepsFormatting: true))
    }

    private func units(_ name: String) throws -> [String] {
        let captured = try copied(name)
        XCTAssertNotNil(captured.document, "the copy has formatting")
        let document = SelectionCapture.documentForReading(captured, from: "com.apple.Preview")
        return (document.map(PreparedText.init(document:)) ?? PreparedText(text: captured.text, isWord: { Hyphenation.isInDictionary($0, language: .english) })).units
    }

    func testOneColumnWithBoldHeadingsAndAList() throws {
        XCTAssertEqual(try units("preview-one-column"), [
            "How the city counts trees",
            "The city counts its trees every year because the numbers decide how much water the gardeners need in the summer. The survey was paid for by a small grant from the Harbor City Department of Parks, which had asked for a complete investigation of every neighborhood since the storm.",
            "Results",
            "Volunteers walked down every street and wrote down each tree. No tree was counted twice, because every team had its own map and its own color. If a tree is damaged, please call the office at (555) 010-0199 and describe the place.",
            "Water the young trees twice a week during the first summer, and ask the Harbor City office for a second hose when the street is long.",
            "Report broken branches."
        ])
    }

    func testTwoColumnPaperWithHyphenatedWords() throws {
        let units = try units("paper-preview")
        XCTAssertEqual(units.count, 11, units.joined(separator: "\n"))
        XCTAssertTrue(units[2].contains("the arrangement of branches and the characteristics of the surrounding soil. Similar arrangements were investigated by"), units[2])
        XCTAssertTrue(units[2].hasSuffix("although none of them considered the influence of Harbor City weather."), units[2])
    }

    func testOtherAppsKeepTheirFormatting() throws {
        let captured = try copied("preview-one-column")
        for app in ["com.brave.Browser", "com.apple.TextEdit", nil] {
            XCTAssertEqual(SelectionCapture.documentForReading(captured, from: app), captured.document)
        }
    }
}
