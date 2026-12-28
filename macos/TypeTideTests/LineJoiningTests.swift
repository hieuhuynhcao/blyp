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
