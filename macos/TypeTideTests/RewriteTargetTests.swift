import AppKit
import ApplicationServices
import XCTest
@testable import TypeTide

private struct SlowProvider: TranslationProvider {
    let id = "slow"
    let whileWaiting: @MainActor @Sendable () -> Void

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                whileWaiting()
                continuation.yield("Hello, how are you?")
                continuation.finish()
            }
        }
    }
}

/// ⌥R must only paste where it was pressed.
@MainActor
final class RewriteTargetTests: XCTestCase {
    // Stand-ins for two apps and two text fields; nothing is read from them.
    private let app = pid_t(1), otherApp = pid_t(2)
    private let field = AXUIElementCreateApplication(1001), otherField = AXUIElementCreateApplication(1002)
    private var focus = RewriteTarget(processID: nil, field: nil)
    private var savedPreview: Any?

    override func setUp() async throws {
        AppLanguage.override = .english
        savedPreview = UserDefaults.standard.object(forKey: AppSettings.Keys.rewritePreview)
        UserDefaults.standard.set(false, forKey: AppSettings.Keys.rewritePreview)
        focus = RewriteTarget(processID: app, field: field)
        RewriteTarget.currentOverride = { [unowned self] in focus }
    }

    override func tearDown() async throws {
        AppLanguage.override = nil
        UserDefaults.standard.set(savedPreview, forKey: AppSettings.Keys.rewritePreview)
        RewriteTarget.currentOverride = nil
        TextReplacer.replacementOverride = nil
        TranslationService.shared.providerOverride = nil
        PopupController.shared.close()
    }

    /// Runs the direct rewrite with a translation that takes a moment; returns what was pasted.
    private func rewrite(whileWaiting change: @escaping @MainActor @Sendable () -> Void) async -> [String] {
        var pasted: [String] = []
        TextReplacer.replacementOverride = { text, _ in pasted.append(text) }
        TranslationService.shared.providerOverride = SlowProvider(whileWaiting: change)
        let target = RewriteTarget.current()
        let capture = RewriteCapture(text: "Chào bạn, bạn khoẻ không? \(UUID().uuidString.prefix(4))", document: nil, isWholeField: true,
                                     element: nil, selectedRange: nil, method: .accessibility)
        await TriggerController.shared.startRewrite {
            await TriggerController.shared.rewrite(capture, in: target, action: .foreignReplace, requestID: $0)
        }.value
        return pasted
    }

    private func assertShownInsteadOfPasted(_ pasted: [String], line: UInt = #line) {
        XCTAssertEqual(pasted, [], line: line)
        let model = PopupController.shared.currentModel
        XCTAssertEqual(model?.translation, "Hello, how are you?", line: line)
        XCTAssertEqual(model?.phase, .complete, line: line)
        XCTAssertNotNil(model?.onReplace, line: line)
        XCTAssertNotNil(model?.warning, line: line)
        XCTAssertEqual(model?.warningOffersRetry, false, line: line)
    }

    func testNothingChanged() async {
        let pasted = await rewrite {}
        XCTAssertEqual(pasted, ["Hello, how are you?"])
        XCTAssertFalse(PopupController.shared.isVisible)
    }

    func testAnotherAppWhileWaiting() async {
        let pasted = await rewrite { self.focus = .init(processID: self.otherApp, field: self.otherField) }
        assertShownInsteadOfPasted(pasted)
    }

    func testAnotherFieldInTheSameAppWhileWaiting() async {
        let pasted = await rewrite { self.focus = .init(processID: self.app, field: self.otherField) }
        assertShownInsteadOfPasted(pasted)
    }

    func testAppThatDoesNotReportItsField() async {
        focus = .init(processID: app, field: nil)
        let pasted = await rewrite {}
        assertShownInsteadOfPasted(pasted)
    }

    func testReplaceInThePopupPastesOnceTheFieldIsBack() async throws {
        let first = await rewrite { self.focus = .init(processID: self.app, field: self.otherField) }
        assertShownInsteadOfPasted(first)
        var pasted: [String] = []
        TextReplacer.replacementOverride = { text, _ in pasted.append(text) }

        // Still elsewhere: nothing pasted, and the translation isn't lost.
        PopupController.shared.currentModel?.onReplace?()
        try await Task.sleep(for: .milliseconds(400))
        assertShownInsteadOfPasted(pasted)

        focus = .init(processID: app, field: field)
        PopupController.shared.currentModel?.onReplace?()
        for _ in 0..<40 where pasted.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(pasted, ["Hello, how are you?"])
        XCTAssertFalse(PopupController.shared.isVisible)
    }

    // MARK: Around the key presses

    private func replace(focusLostAfter change: CGKeyCode?, startsFocused: Bool = true) async -> (done: Bool, keys: [CGKeyCode], clipboard: String?) {
        TextReplacer.replacementOverride = nil
        let pasteboard = NSPasteboard(name: .init("RewriteTargetTests.\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("original clipboard", forType: .string)
        var keys: [CGKeyCode] = [], focused = startsFocused
        let done = await TextReplacer.replace(with: .init(string: "Hello"), selectAll: true, pasteboard: pasteboard, press: {
            keys.append($0)
            if $0 == change { focused = false }
            return true
        }, hasFocus: { focused })
        return (done, keys, pasteboard.string(forType: .string))
    }

    func testFocusIsCheckedBeforeEachKey() async {
        let same = await replace(focusLostAfter: nil)
        XCTAssertTrue(same.done)
        XCTAssertEqual(same.keys, [Keyboard.aKey, Keyboard.vKey])
        XCTAssertEqual(same.clipboard, "original clipboard")

        let afterSelectAll = await replace(focusLostAfter: Keyboard.aKey)
        XCTAssertFalse(afterSelectAll.done)
        XCTAssertEqual(afterSelectAll.keys, [Keyboard.aKey], "no ⌘V")
        XCTAssertEqual(afterSelectAll.clipboard, "original clipboard")

        let before = await replace(focusLostAfter: nil, startsFocused: false)
        XCTAssertFalse(before.done)
        XCTAssertEqual(before.keys, [])
        XCTAssertEqual(before.clipboard, "original clipboard")
    }

    func testLicenseIsInTheApp() {
        XCTAssertTrue(LicenseView.text.contains("Copyright (c) 2026 AtomSprout"))
    }
}
