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
