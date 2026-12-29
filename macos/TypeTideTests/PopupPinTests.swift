import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

final class PopupPinLayoutTests: XCTestCase {
    private let main = PopupDisplay(id: "main", frame: NSRect(x: 0, y: 0, width: 1440, height: 900),
                                    visible: NSRect(x: 0, y: 0, width: 1440, height: 860))
    private let left = PopupDisplay(id: "left", frame: NSRect(x: -1920, y: 200, width: 1920, height: 1080),
                                    visible: NSRect(x: -1920, y: 200, width: 1920, height: 1055))
    private let frame = NSRect(x: -700, y: 700, width: 420, height: 300)

    func testComesBackToTheSamePlaceOnItsOwnScreen() throws {
        let pin = try XCTUnwrap(PopupPin(frame: frame, in: [main, left]))
        XCTAssertEqual(pin.display, "left")
        XCTAssertEqual(pin.frame(in: [main, left]), frame)
        XCTAssertEqual(pin.frame(in: [left, main]), frame, "the order of the screens means nothing")
    }

    func testMovesWithItsScreen() throws {
        let pin = try XCTUnwrap(PopupPin(frame: frame, in: [main, left]))
        let right = PopupDisplay(id: "left", frame: left.frame.offsetBy(dx: 3360, dy: -200), visible: left.visible.offsetBy(dx: 3360, dy: -200))
        XCTAssertEqual(pin.frame(in: [main, right]), frame.offsetBy(dx: 3360, dy: -200))
    }

    func testAnUnpluggedScreenPutsItInViewAndPluggingInRestoresIt() throws {
        let pin = try XCTUnwrap(PopupPin(frame: frame, in: [main, left]))
        let moved = pin.frame(in: [main])
        XCTAssertTrue(main.visible.contains(moved))
        XCTAssertEqual(moved.size, frame.size)
        XCTAssertEqual(pin.frame(in: [main, left]), frame)
    }

    func testALowerResolutionPutsItInViewAndTheOldOneRestoresIt() throws {
        let corner = NSRect(x: 900, y: 8, width: 500, height: 700)
        let pin = try XCTUnwrap(PopupPin(frame: corner, in: [main]))
        let small = PopupDisplay(id: "main", frame: NSRect(x: 0, y: 0, width: 1024, height: 640), visible: NSRect(x: 0, y: 0, width: 1024, height: 600))
        XCTAssertTrue(small.visible.contains(pin.frame(in: [small])))
        XCTAssertEqual(pin.frame(in: [main]), corner)
    }

    func testAutomaticSizeKeepsTheTopLeftCorner() {
        let start = NSRect(x: 900, y: 100, width: 520, height: 700)
        let fitted = PopupLayout.fitted(start, toHeight: 300, visible: main.visible)
        XCTAssertEqual(fitted, NSRect(x: 900, y: 500, width: PopupLayout.defaultWidth, height: 300))
        // No room to the right or below: smaller, not moved.
        let tight = PopupLayout.fitted(NSRect(x: 1092, y: 60, width: 340, height: 200), toHeight: 460, visible: main.visible)
        XCTAssertEqual(tight, NSRect(x: 1092, y: 8, width: 340, height: 252))
    }
}

/// Answers with the text itself, or never.
private struct EchoProvider: TranslationProvider {
    let id = "echo"
    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield("Dịch: " + request.text)
            continuation.finish()
        }
    }
}

@MainActor
final class PopupPinTests: XCTestCase {
    private let popup = PopupController.shared
    private var store: UserDefaults!
    private let storeName = "com.hansel.blyp.tests.pin.\(UUID().uuidString)"

    private var savedStore: UserDefaults!

    override func setUp() async throws {
        // Test processes run at the same time.
        savedStore = AppSettings.pinStore
        store = UserDefaults(suiteName: storeName)
        AppSettings.pinStore = store
        TranslationService.shared.providerOverride = EchoProvider()
    }

    override func tearDown() async throws {
        PopupController.shared.close()
        PopupController.notices.close()
        PopupDisplay.override = nil
        AppSettings.pinStore = savedStore
        store.removePersistentDomain(forName: storeName)
        TranslationService.shared.providerOverride = nil
        ReplaceSource.currentTextOverride = nil
        TextReplacer.replacementOverride = nil
        RewriteTarget.currentOverride = nil
    }

    private var visible: NSRect { NSScreen.screens[0].visibleFrame }
    private func anchor(_ x: CGFloat) -> NSRect { NSRect(x: visible.minX + x, y: visible.maxY - 200, width: 80, height: 18) }

    @discardableResult
    private func show(_ text: String = "Hi", x: CGFloat = 40, from icon: NSRect? = nil) -> TranslationPopupModel {
        popup.show(original: text, target: .vietnamese, anchor: anchor(x), onReplace: nil, expandingFrom: icon)
    }

    private func read(_ text: String) throws -> TranslationPopupModel {
        TriggerController.shared.presentRead(text: text, element: nil, range: nil)
        return try XCTUnwrap(popup.currentModel)
    }

    private func finished(_ model: TranslationPopupModel) async throws {
        for _ in 0..<200 where model.phase != .complete { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .complete)
    }

    private var panels: [NSPanel] {
        NSApp.windows.compactMap { $0 as? NSPanel }.filter { $0.isVisible && $0.level == .floating }
    }

    private func textView(_ view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap(textView).first
    }

    func testPinnedPlaceIsUsedForEveryTranslationAndSurvivesClosing() throws {
        show(x: 40)
        let place = try XCTUnwrap(popup.frame)
        XCTAssertFalse(popup.isPinned)
        popup.togglePin()
        XCTAssertTrue(popup.isPinned)
        XCTAssertEqual(popup.frame, place, "pinning moves nothing")
        popup.close()
        XCTAssertNotNil(AppSettings.popupPin)
        XCTAssertEqual(store.string(forKey: AppSettings.Keys.popupPin).flatMap(PopupPin.init(stored:)), AppSettings.popupPin)

        show(x: 500)
        XCTAssertEqual(popup.frame, place)
        popup.togglePin()
        XCTAssertNil(AppSettings.popupPin)
        popup.close()
        show(x: 500)
        XCTAssertNotEqual(popup.frame, place)
    }

    func testPinnedPopupDoesNotFollowItsText() async throws {
        let model = show()
        popup.togglePin()
        let place = popup.frame
        model.appendTranslation(String(repeating: "Một câu dài. ", count: 400))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(popup.frame, place)
        XCTAssertEqual(panels.first?.frame, place)
    }

    func testPinnedPopupDoesNotGrowOutOfTheIcon() throws {
        show()
        popup.togglePin()
        let place = popup.frame
        popup.close()
        show(from: NSRect(x: 700, y: 400, width: 32, height: 32))
        XCTAssertEqual(panels.first?.frame, place)
    }

    func testTwentyTranslationsInARowUseOnePanel() async throws {
        let first = try read("Text 0")
        popup.togglePin()
        try await finished(first)
        let panel = try XCTUnwrap(panels.first), place = panel.frame
        let view = try XCTUnwrap(textView(try XCTUnwrap(panel.contentView)))
        var last = first
        for index in 1...20 {
            last = try read("Text \(index)")
            XCTAssertEqual(panels, [panel])
            XCTAssertEqual(panel.alphaValue, 1)
            // Some are still being translated when the next one comes.
            if index % 2 == 0 { try await finished(last) }
        }
        try await finished(last)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(panel.frame, place)
        XCTAssertFalse(popup.isKey)
        XCTAssertTrue(textView(try XCTUnwrap(panel.contentView)) === view, "the text changes in place")
        XCTAssertEqual(view.string, "Dịch: Text 20")
    }

    func testANewTranslationCancelsTheOldOneAndStartsAtTheTop() async throws {
        let long = String(repeating: "Một câu dài.\n", count: 200)
        let old = try read(long)
        popup.togglePin()
        try await finished(old)
        try await Task.sleep(for: .milliseconds(100))
        let scroll = try XCTUnwrap(textView(try XCTUnwrap(panels.first?.contentView))?.enclosingScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 600))
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)

        var dismissed = false
        let dismiss = old.onDismiss
        old.onDismiss = { dismissed = true; dismiss?() }
        try await finished(try read(long + "thêm"))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(dismissed)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
    }

    func testReplaceBelongsToTheNewText() async throws {
        RewriteTarget.currentOverride = { RewriteTarget(processID: NSWorkspace.shared.frontmostApplication?.processIdentifier, field: nil) }
        var checked = "", pasted: [String] = []
        ReplaceSource.currentTextOverride = { checked }
        TextReplacer.replacementOverride = { text, _ in pasted.append(text) }
        let old = try read("Old")
        popup.togglePin()
        try await finished(old)
        let new = try read("New")
        try await finished(new)
        checked = "Old"
        old.onReplace?()   // a click that was on its way
        new.onReplace?()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(pasted, [], "the new text isn't selected")
        checked = "New"
        for _ in 0..<100 where new.isReplacing { try await Task.sleep(for: .milliseconds(20)) }
        new.onReplace?()
        for _ in 0..<100 where pasted.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(pasted, ["Dịch: New"])
    }

    func testANewTranslationShowsAPopupThatWasHiddenForReplacing() throws {
        show()
        popup.togglePin()
        popup.setHidden(true)
        show("Another")
        XCTAssertTrue(popup.isOnScreen)
    }

    func testTheMessageThatNothingWasCapturedLeavesThePinnedTranslationAlone() async throws {
        let model = try read("Text")
        popup.togglePin()
        try await finished(model)
        let place = popup.frame
        TriggerController.shared.presentCaptureFailure("Nothing was selected")
        XCTAssertTrue(popup.currentModel === model)
        XCTAssertEqual(popup.frame, place)
        let notice = PopupController.notices
        XCTAssertTrue(notice.isVisible)
        XCTAssertTrue(notice.closesOnOutsideClick)
        XCTAssertFalse(popup.closesOnOutsideClick)
        _ = try read("Next")
        XCTAssertFalse(notice.isVisible, "a translation takes the place of the message")
        XCTAssertNotNil(AppSettings.popupPin)
    }

    func testAutomaticSizeWhilePinnedOnlyChangesTheSizeOnce() async throws {
        let model = show()
        model.appendTranslation(String(repeating: "Một câu dài. ", count: 120))
        try await Task.sleep(for: .milliseconds(400))
        popup.togglePin()
        let place = try XCTUnwrap(popup.frame)
        model.setTranslation("Ngắn")
        popup.useAutomaticSize()
        let fitted = try XCTUnwrap(popup.frame)
        XCTAssertEqual(fitted.minX, place.minX)
        XCTAssertEqual(fitted.maxY, place.maxY)
        XCTAssertEqual(fitted.height, PopupLayout.minSize.height)
        XCTAssertEqual(AppSettings.popupPin?.frame(in: PopupDisplay.current), fitted)
        model.setTranslation(String(repeating: "Một câu dài. ", count: 120))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(popup.frame, fitted)
    }

    func testUnpluggingAndPluggingInWhileItIsOpen() async throws {
        let main = PopupDisplay(id: "main", frame: NSRect(x: 0, y: 0, width: 1440, height: 900), visible: NSRect(x: 0, y: 0, width: 1440, height: 860))
        let other = PopupDisplay(id: "other", frame: NSRect(x: 1440, y: 0, width: 1440, height: 900), visible: NSRect(x: 1440, y: 0, width: 1440, height: 860))
        let home = NSRect(x: 2000, y: 300, width: 420, height: 300)
        PopupDisplay.override = [main, other]
        AppSettings.popupPin = PopupPin(frame: home, in: [main, other])
        let pin = AppSettings.popupPin
        show()
        XCTAssertEqual(popup.frame, home)
        for (displays, isHome) in [([main], false), ([main, other], true)] {
            PopupDisplay.override = displays
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            try await Task.sleep(for: .milliseconds(400))
            let frame = try XCTUnwrap(popup.frame)
            XCTAssertEqual(frame == home, isHome)
            XCTAssertTrue(displays.contains { $0.visible.contains(frame) })
            XCTAssertEqual(AppSettings.popupPin, pin, "only the user moves the pin")
        }
    }

    func testDamagedPinIsIgnored() {
        store.set("garbage", forKey: AppSettings.Keys.popupPin)
        XCTAssertNil(AppSettings.popupPin)
    }
}
