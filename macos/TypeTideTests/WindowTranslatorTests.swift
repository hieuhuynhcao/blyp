import AppKit
import XCTest
@testable import TypeTide

/// The macOS 15 way to reach Apple Translation, with a stand-in for macOS.
final class WindowTranslatorTests: XCTestCase {
    private let en = Locale.Language(identifier: "en"), vi = Locale.Language(identifier: "vi"), fr = Locale.Language(identifier: "fr")

    /// Counts windows and decides when "macOS" hands out a session.
    private final class FakeHost {
        var pairs: [String] = []
        var closed = 0
        var works: [WindowTranslator.Work] = []
        var startsAtOnce = true
        var answer: ([String]) async throws -> [String] = { $0.map { "<\($0)>" } }
        var translated = 0

        func open(_ source: Locale.Language, _ target: Locale.Language, _ work: @escaping WindowTranslator.Work) -> () -> Void {
            pairs.append("\(source.minimalIdentifier)-\(target.minimalIdentifier)")
            works.append(work)
            if startsAtOnce { Task { await self.start(work) } }
            return { self.closed += 1 }
        }
        func start(_ work: WindowTranslator.Work) async {
            await work { self.translated += 1; return try await self.answer($0) }
        }
    }

    private func translator(_ host: FakeHost, start: Duration = .seconds(5), answer: Duration = .seconds(5)) -> WindowTranslator {
        WindowTranslator(host: host.open, startTimeout: start, answerTimeout: answer)
    }

    private func assertTimesOut(_ work: () async throws -> [String], line: UInt = #line) async {
        do { _ = try await work(); XCTFail("Expected a timeout", line: line) }
        catch let error as TranslationError { XCTAssertEqual(error.category, "timeout", line: line) }
        catch { XCTFail("\(error)", line: line) }
    }

    func testEachRequestGetsItsOwnWindowEvenForTheSameLanguages() async throws {
        let host = FakeHost(), translator = translator(host)
        for text in ["a", "b"] {
            let result = try await translator.translate([text], from: en, to: vi)
            XCTAssertEqual(result, ["<\(text)>"])
        }
        let other = try await translator.translate(["c", "d"], from: en, to: fr)
        XCTAssertEqual(other, ["<c>", "<d>"])
        XCTAssertEqual(host.pairs, ["en-vi", "en-vi", "en-fr"])
        XCTAssertEqual(host.closed, 3)
    }

    func testRequestsAtTheSameTimeKeepTheirOwnResults() async throws {
        let host = FakeHost(), translator = translator(host)
        host.answer = { texts in
            try await Task.sleep(for: .milliseconds(texts[0] == "0" ? 60 : 5))
            return texts.map { "<\($0)>" }
        }
        let results = try await withThrowingTaskGroup(of: (Int, [String]).self) { group in
            for i in 0..<10 { group.addTask { (i, try await translator.translate(["\(i)"], from: self.en, to: self.vi)) } }
            return try await group.reduce(into: [Int: [String]]()) { $0[$1.0] = $1.1 }
        }
        for i in 0..<10 { XCTAssertEqual(results[i], ["<\(i)>"]) }
        XCTAssertEqual(host.closed, 10)
    }

    func testErrorsReachTheCaller() async {
        let host = FakeHost()
        host.answer = { _ in throw URLError(.cannotParseResponse) }
        do {
            _ = try await translator(host).translate(["a"], from: en, to: vi)
            XCTFail("Expected an error")
        } catch { XCTAssertTrue(error is URLError) }
        XCTAssertEqual(host.closed, 1)
    }

    func testNoSessionTimesOutAndALateOneIsNotUsed() async {
        let host = FakeHost()
        host.startsAtOnce = false
        await assertTimesOut { try await self.translator(host, start: .milliseconds(30)).translate(["a"], from: self.en, to: self.vi) }
        XCTAssertEqual(host.closed, 1)
        await host.start(host.works[0])
        XCTAssertEqual(host.translated, 0, "the session's view is gone")
        XCTAssertEqual(host.closed, 1)
    }

    func testSlowAnswerTimesOutButTheWindowStaysUntilAppleIsDone() async throws {
        let host = FakeHost()
        var release: CheckedContinuation<Void, Never>?
        host.answer = { texts in await withCheckedContinuation { release = $0 }; return texts }
        await assertTimesOut { try await self.translator(host, answer: .milliseconds(30)).translate(["a"], from: self.en, to: self.vi) }
        XCTAssertEqual(host.closed, 0)
        try XCTUnwrap(release).resume()
        try await waitUntil { host.closed == 1 }

        // A stuck request must not block the next one.
        host.answer = { $0 }
        let next = try await translator(host).translate(["b"], from: en, to: vi)
        XCTAssertEqual(next, ["b"])
    }

    func testCancellingAnswersAtOnce() async throws {
        let host = FakeHost()
        var release: CheckedContinuation<Void, Never>?
        host.answer = { texts in await withCheckedContinuation { release = $0 }; return texts }
        let task = Task { try await translator(host).translate(["a"], from: en, to: vi) }
        try await waitUntil { release != nil }
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(host.closed, 0, "Apple is still using the session")
        release?.resume()
        try await waitUntil { host.closed == 1 }

        // Cancelled before macOS hands out a session: nothing to wait for.
        host.startsAtOnce = false
        let early = Task { try await translator(host).translate(["a"], from: en, to: vi) }
        try await waitUntil { host.works.count == 2 }
        early.cancel()
        _ = await early.result
        XCTAssertEqual(host.closed, 2)
    }

    func testViewRunningItsTaskTwiceTranslatesOnce() async throws {
        let host = FakeHost()
        host.startsAtOnce = false
        let task = Task { try await translator(host).translate(["a"], from: en, to: vi) }
        try await waitUntil { host.works.count == 1 }
        await host.start(host.works[0])
        await host.start(host.works[0])
        let result = try await task.value
        XCTAssertEqual(result, ["<a>"])
        XCTAssertEqual(host.translated, 1)
        XCTAssertEqual(host.closed, 1)
    }

    func testTheWindowCannotBeNoticed() throws {
        let key = NSApp.keyWindow, active = NSApp.isActive, before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let close = HiddenTranslationWindow.open(from: en, to: vi) { _ in }
        let window = try XCTUnwrap(NSApp.windows.first { !before.contains(ObjectIdentifier($0)) } as? HiddenTranslationWindow)
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(window.canBecomeKey || window.canBecomeMain)
        XCTAssertTrue(window.isExcludedFromWindowsMenu)
        XCTAssertTrue(window.collectionBehavior.isSuperset(of: [.stationary, .ignoresCycle, .canJoinAllSpaces]))
        XCTAssertTrue(NSApp.keyWindow === key)
        XCTAssertEqual(NSApp.isActive, active)
        close()
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(window.contentView)
    }

    /// The real framework through the hidden window; the same languages twice, then the other way.
    func testLiveTranslationThroughTheWindow() async throws {
        for (source, target) in [(Language.english, Language.vietnamese), (.vietnamese, .english)] {
            guard await AppleTranslation.status(from: source, to: target) == .installed else {
                throw XCTSkip("Apple language pack \(source.rawValue)→\(target.rawValue) isn't installed; tests never download it.")
            }
        }
        Compatibility.forcesMacOS15 = true
        defer { Compatibility.forcesMacOS15 = false }
        XCTAssertTrue(AppleTranslation.translator is WindowTranslator)
        let provider = AppleTranslationProvider()
        for (text, source, target, word) in [("Please save the document.", Language.english, Language.vietnamese, "lưu"),
                                             ("Please close the window.", .english, .vietnamese, "đóng"),
                                             ("Vui lòng lưu tài liệu.", .vietnamese, .english, "save")] {
            let result = try await provider.translate([.init(text: text, source: source, target: target)])
            XCTAssertTrue(result[0].lowercased().contains(word), result[0])
        }
        XCTAssertFalse(NSApp.windows.contains { $0 is HiddenTranslationWindow && $0.isVisible })
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}
