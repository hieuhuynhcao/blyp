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
        RewriteTarget.bringToFrontOverride = nil
        ReplaceSource.currentTextOverride = nil
        ReplaceSource.appNameOverride = nil
        TextReplacer.replacementOverride = nil
        TextReplacer.appOverride = nil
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

    // MARK: The source app is behind another one

    /// The source app gets its focus back `after` this long; nil: never.
    private func moveAway(comesBackAfter delay: Duration?) -> () -> Int {
        let source = focus
        focus = .init(processID: otherApp, field: otherField)
        var requests = 0
        RewriteTarget.bringToFrontOverride = { [unowned self] in
            requests += 1
            guard let delay else { return }
            Task { try? await Task.sleep(for: delay); self.focus = source }
        }
        return { requests }
    }

    func testASlowAppIsWaitedFor() async throws {
        for delay in [50, 400, 1100] {
            pasted = []
            let model = try await openReading()
            let requests = moveAway(comesBackAfter: .milliseconds(delay))
            try await assertReplaced(model)
            XCTAssertGreaterThan(requests(), 0)
        }
    }

    func testAnotherWindowOfTheSameAppIsInFront() async throws {
        let model = try await openReading(), source = focus
        focus = .init(processID: app, field: otherField)
        RewriteTarget.bringToFrontOverride = { [unowned self] in focus = source }
        try await assertReplaced(model)
    }

    func testAnAppThatNeverComesBackIsNamed() async throws {
        let model = try await openReading()
        let name = try XCTUnwrap(NSRunningApplication(processIdentifier: app)?.localizedName)
        let requests = moveAway(comesBackAfter: nil)
        let start = ContinuousClock.now
        try await assertRefused(model)
        XCTAssertLessThan(start.duration(to: .now), .seconds(2.2))
        XCTAssertGreaterThan(requests(), 0)
        XCTAssertTrue(model.warning?.contains("couldn’t return to \(name)") == true, model.warning ?? "")
        // The user goes back there and clicks again.
        focus = .init(processID: app, field: field)
        try await assertReplaced(model)
    }

    func testAnAppThatHasQuitIsNotOpenedAgain() async throws {
        let ended = Process()
        ended.executableURL = URL(filePath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        focus = .init(processID: ended.processIdentifier, field: field)
        let model = try await openReading()
        let requests = moveAway(comesBackAfter: nil)
        try await assertRefused(model)
        XCTAssertEqual(requests(), 0)
    }

    func testAnAppThatHasQuitIsSaidToHaveQuit() async throws {
        let ended = Process()
        ended.executableURL = URL(filePath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        ReplaceSource.appNameOverride = "Drafts"
        for (id, hasQuit) in [(ended.processIdentifier, true), (app, false)] {
            focus = .init(processID: id, field: field)
            let model = try await openReading()
            _ = moveAway(comesBackAfter: nil)
            try await assertRefused(model)
            XCTAssertEqual(model.warning, hasQuit
                ? "Nothing was replaced: Drafts has quit. Use Copy instead."
                : "Nothing was replaced: Blyp couldn’t return to Drafts. Open that app again and click Replace, or use Copy.")
        }
    }

    func testTheUserGoesElsewhereWhileWaiting() async throws {
        for arrivesFirst in [false, true] {
            focus = .init(processID: app, field: field)
            let model = try await openReading(), source = focus
            _ = moveAway(comesBackAfter: nil)
            RewriteTarget.bringToFrontOverride = { [unowned self] in
                Task {
                    try? await Task.sleep(for: .milliseconds(80))
                    // Either straight to a third app, or back to the one before, just after the source app came up.
                    if arrivesFirst {
                        self.focus = .init(processID: self.app, field: self.otherField)
                        try? await Task.sleep(for: .milliseconds(150))
                        self.focus = .init(processID: self.otherApp, field: self.otherField)
                    } else {
                        self.focus = .init(processID: 3, field: self.otherField)
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                    self.focus = source   // too late: the user has moved on
                }
            }
            try await assertRefused(model)
            XCTAssertTrue(model.warning?.contains("couldn’t return to") == true, model.warning ?? "")
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertEqual(pasted, [], "arrives first: \(arrivesFirst)")
        }
    }

    func testTheUserLeavesRightAfterTheAppCameBack() async throws {
        let model = try await openReading()
        _ = moveAway(comesBackAfter: .milliseconds(50))
        ReplaceSource.currentTextOverride = { [unowned self] in
            focus = .init(processID: otherApp, field: otherField)
            return current
        }
        try await assertRefused(model)
        XCTAssertTrue(model.warning?.contains("couldn’t return to") == true, model.warning ?? "")
    }

    func testClickingTwiceWhileTheAppComesBack() async throws {
        let model = try await openReading()
        _ = moveAway(comesBackAfter: .milliseconds(500))
        for _ in 0..<3 { model.onReplace?(); try await Task.sleep(for: .milliseconds(90)) }
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertEqual(pasted, ["Bản dịch"])
        XCTAssertFalse(PopupController.shared.isVisible)
    }

    /// The right app, but the text was given up: the other message.
    func testAnotherSelectionAfterComingBack() async throws {
        let model = try await openReading()
        _ = moveAway(comesBackAfter: .milliseconds(100))
        current = "Something else"
        try await assertRefused(model)
        XCTAssertTrue(model.warning?.contains("no longer selected") == true, model.warning ?? "")
    }

    // MARK: Whether ⌘V arrived

    /// The source app takes ⌘V after this long, reading the clipboard only then; nil: the key press gets lost.
    private func useApp(pastingAfter delay: Duration?, onPress: @escaping () -> Void = {}) -> (pasteboard: NSPasteboard, presses: () -> Int) {
        TextReplacer.replacementOverride = nil
        let pasteboard = NSPasteboard(name: .init("ReplaceSourceTests.\(UUID())"))
        addTeardownBlock { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("original clipboard", forType: .string)
        var presses = 0
        TextReplacer.appOverride = (pasteboard, { [unowned self] key in
            guard key == Keyboard.vKey else { return true }
            presses += 1
            onPress()
            guard let delay else { return true }
            Task {
                try? await Task.sleep(for: delay)
                self.pasted.append(pasteboard.string(forType: .string) ?? "")
                self.current = ""
            }
            return true
        })
        return (pasteboard, { presses })
    }

    private func assertLost(_ model: TranslationPopupModel, _ app: (pasteboard: NSPasteboard, presses: () -> Int), line: UInt = #line) async throws {
        try await assertRefused(model, line: line)
        XCTAssertTrue(model.warning?.contains("didn’t take the paste") == true, model.warning ?? "", line: line)
        XCTAssertEqual(app.presses(), 1, "never pressed again by itself", line: line)
        XCTAssertEqual(app.pasteboard.string(forType: .string), "original clipboard", line: line)
    }

    func testASlowPasteStillGetsTheTranslation() async throws {
        for delay in [0, 300, 800] {
            pasted = []
            let model = try await openReading(), app = useApp(pastingAfter: .milliseconds(delay))
            try await assertReplaced(model)
            XCTAssertEqual(app.pasteboard.string(forType: .string), "original clipboard", "after \(delay) ms")
            XCTAssertNil(model.warning)
        }
    }

    func testALostPasteShowsThePopupAgain() async throws {
        let model = try await openReading()
        try await assertLost(model, useApp(pastingAfter: nil))
        _ = useApp(pastingAfter: .milliseconds(50))
        try await assertReplaced(model)
    }

    func testALostPasteOverAWholeField() async throws {
        let model = try await openRewritePreview(isWholeField: true)
        try await assertLost(model, useApp(pastingAfter: nil))
        _ = useApp(pastingAfter: .milliseconds(300))
        try await assertReplaced(model)
    }

    /// Nothing can be concluded, so nothing is said; the app only gets more time to read the clipboard.
    func testNoConclusionWithoutTheTextOrTheFocus() async throws {
        for losesFocus in [false, true] {
            pasted = []
            focus = .init(processID: app, field: field)
            let model = try await openReading()
            let app = useApp(pastingAfter: .milliseconds(300)) { [unowned self] in
                if losesFocus { focus = .init(processID: otherApp, field: otherField) } else { current = nil }
            }
            let start = ContinuousClock.now
            try await assertReplaced(model)
            XCTAssertLessThan(start.duration(to: .now), .milliseconds(900))
            XCTAssertNil(model.warning)
            XCTAssertEqual(app.pasteboard.string(forType: .string), "original clipboard")
        }
    }

    func testATranslationEqualToTheOriginalSaysNothing() async throws {
        let model = try await openReading("Bản dịch"), app = useApp(pastingAfter: nil)
        model.onReplace?()
        for _ in 0..<60 where PopupController.shared.isVisible { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(PopupController.shared.isVisible)
        XCTAssertNil(model.warning)
        XCTAssertEqual(app.presses(), 1)
    }

    func testWhatTheUserCopiesMeanwhileIsKept() async throws {
        for isLost in [false, true] {
            pasted = []
            let model = try await openReading()
            var pasteboard: NSPasteboard?
            let app = useApp(pastingAfter: isLost ? nil : .milliseconds(50)) {
                Task {
                    try? await Task.sleep(for: .milliseconds(90))
                    pasteboard?.clearContents()
                    pasteboard?.setString("copied by the user", forType: .string)
                }
            }
            pasteboard = app.pasteboard
            if isLost { try await assertRefused(model) } else { try await assertReplaced(model) }
            XCTAssertEqual(app.pasteboard.string(forType: .string), "copied by the user", "lost: \(isLost)")
        }
    }

    /// ⌥R without the popup only keeps the translation on the clipboard for longer.
    func testDirectRewriteWaitsForASlowApp() async throws {
        _ = useApp(pastingAfter: .milliseconds(300))
        let isDone = await TextReplacer.replace(with: .init(string: "Hello"), selectAll: false)
        XCTAssertTrue(isDone)
        XCTAssertEqual(pasted, ["Hello"])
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
