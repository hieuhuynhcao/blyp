import ApplicationServices
import XCTest
@testable import TypeTide

private struct FixedProvider: TranslationProvider {
    let id = "fixed-\(UUID())"
    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.yield("Bản dịch"); $0.finish() }
    }
}

/// Replace in a popup that has been open for a while: the source may have changed in the meantime.
@MainActor
final class ReplaceSourceTests: XCTestCase {
    private let app = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 1, otherApp = pid_t(2)
    private let field = AXUIElementCreateApplication(1001), otherField = AXUIElementCreateApplication(1002)
    private var focus = RewriteTarget(processID: nil, field: nil)
    private var current: String?
    private var pasted: [String] = []

    override func setUp() async throws {
        AppLanguage.override = .english
        focus = RewriteTarget(processID: app, field: field)
        RewriteTarget.currentOverride = { [unowned self] in focus }
        ReplaceSource.currentTextOverride = { [unowned self] in current }
        TextReplacer.replacementOverride = { [unowned self] text, _ in pasted.append(text) }
        TranslationService.shared.providerOverride = FixedProvider()
    }

    override func tearDown() async throws {
        AppLanguage.override = nil
        RewriteTarget.currentOverride = nil
        ReplaceSource.currentTextOverride = nil
        TextReplacer.replacementOverride = nil
        TranslationService.shared.providerOverride = nil
        PopupController.shared.close()
    }

    private func finished() async throws -> TranslationPopupModel {
        let model = try XCTUnwrap(PopupController.shared.currentModel)
        for _ in 0..<200 where model.phase != .complete { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .complete)
        return model
    }

    private func openReading(_ text: String = "The original text") async throws -> TranslationPopupModel {
        current = text
        TriggerController.shared.presentRead(text: text, element: focus.field, range: nil)
        return try await finished()
    }

    private func openRewritePreview(isWholeField: Bool) async throws -> TranslationPopupModel {
        current = "Chữ gốc"
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging([AppSettings.Keys.rewritePreview: true]) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let capture = RewriteCapture(text: "Chữ gốc", document: nil, isWholeField: isWholeField, element: field, selectedRange: nil, method: .accessibility)
        await TriggerController.shared.startRewrite {
            await TriggerController.shared.rewrite(capture, in: .current(), action: .foreignReplace, requestID: $0)
        }.value
        return try await finished()
    }

    private func assertReplaced(_ model: TranslationPopupModel, line: UInt = #line) async throws {
        model.onReplace?()
        for _ in 0..<100 where PopupController.shared.isVisible { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(pasted, ["Bản dịch"], line: line)
        XCTAssertFalse(PopupController.shared.isVisible, line: line)
    }

    private func assertRefused(_ model: TranslationPopupModel, line: UInt = #line) async throws {
        model.warning = nil
        model.onReplace?()
        for _ in 0..<100 where model.warning == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(pasted, [], line: line)
        XCTAssertTrue(PopupController.shared.currentModel === model, "the same popup is still open", line: line)
        XCTAssertTrue(PopupController.shared.isOnScreen, line: line)
        XCTAssertEqual(model.translation, "Bản dịch", line: line)
        XCTAssertTrue(model.warning?.contains("Copy") == true, line: line)
        XCTAssertFalse(model.warningOffersRetry, line: line)
    }

    func testNothingChanged() async throws {
        try await assertReplaced(openReading())
    }

    func testClickingTwicePastesOnce() async throws {
        for pause in [0, 40, 120] {
            pasted = []
            let model = try await openReading()
            model.onReplace?()
            if pause > 0 { try await Task.sleep(for: .milliseconds(pause)) }
            model.onReplace?()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(pasted, ["Bản dịch"], "second click after \(pause) ms")
            XCTAssertFalse(PopupController.shared.isVisible)
        }
    }

    func testClickingTwiceWithoutSuccessAndThenAgain() async throws {
        let model = try await openReading()
        current = "Something else"
        model.onReplace?()
        try await assertRefused(model)
        current = "The original text"
        try await assertReplaced(model)
    }

    func testAnotherSelectionAndThenTheOriginalAgain() async throws {
        let model = try await openReading()
        current = "Something else"
        try await assertRefused(model)
        current = "The original text"
        try await assertReplaced(model)
    }

    func testNothingSelectedAnymoreOrUnknown() async throws {
        let model = try await openReading()
        for text in ["", nil] as [String?] {
            current = text
            try await assertRefused(model)
        }
    }

    func testAnotherField() async throws {
        let model = try await openReading()
        focus = .init(processID: app, field: otherField)
        try await assertRefused(model)
    }

    func testAnotherApp() async throws {
        let model = try await openReading()
        focus = .init(processID: otherApp, field: otherField)
        try await assertRefused(model)
    }

    func testAnAppThatReportsNoFieldIsStillChecked() async throws {
        focus = .init(processID: app, field: nil)
        let model = try await openReading()
        current = "Something else"
        try await assertRefused(model)
        current = "The original text"
        try await assertReplaced(model)
    }

    func testRewritePreviewOfASelection() async throws {
        let model = try await openRewritePreview(isWholeField: false)
        current = "Chữ khác"
        try await assertRefused(model)
        current = "Chữ gốc"
        try await assertReplaced(model)
    }

    func testRewritePreviewOfAWholeFieldThatWasEditedMeanwhile() async throws {
        let model = try await openRewritePreview(isWholeField: true)
        current = "Chữ gốc và thêm nữa"
        try await assertRefused(model)
        current = "Chữ gốc"
        try await assertReplaced(model)
    }

    func testPopupOpenedDuringTheCheckIsNotTouched() async throws {
        let old = try await openReading()
        current = "Something else"
        old.onReplace?()
        TriggerController.shared.presentRead(text: "A newer text", element: nil, range: nil)
        let new = try XCTUnwrap(PopupController.shared.currentModel)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(PopupController.shared.currentModel === new)
        XCTAssertTrue(PopupController.shared.isOnScreen)
        XCTAssertNil(new.warning)
        XCTAssertEqual(pasted, [])
    }
}
