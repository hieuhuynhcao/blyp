import AppKit
import XCTest
@testable import TypeTide

final class PopupLayoutTests: XCTestCase {
    private let main = NSRect(x: 0, y: 0, width: 1440, height: 860)
    private let left = NSRect(x: -1920, y: 200, width: 1920, height: 1055)

    private func place(_ anchor: NSRect, size: NSSize = NSSize(width: 420, height: 200),
                       reserving: CGFloat = 460, in visible: NSRect? = nil) -> (frame: NSRect, fixedEdge: PopupLayout.FixedEdge) {
        PopupLayout.placement(size: size, reserving: reserving, anchor: anchor, visible: visible ?? main)
    }

    private func assertOnScreen(_ frame: NSRect, _ visible: NSRect, line: UInt = #line) {
        XCTAssertTrue(visible.contains(frame), "\(frame) outside \(visible)", line: line)
    }

    func testPlacesBelowSelectionWhenThereIsRoom() {
        let anchor = NSRect(x: 300, y: 700, width: 100, height: 20)
        let result = place(anchor)
        XCTAssertEqual(result.fixedEdge, .top)
        XCTAssertEqual(result.frame, NSRect(x: 300, y: 492, width: 420, height: 200))
    }

    func testPlacesAboveNearTheBottomAndNeverCoversSelectionWhileGrowing() {
        let anchor = NSRect(x: 300, y: 250, width: 100, height: 20)   // 200 pt would fit below, 460 would not
        let result = place(anchor)
        XCTAssertEqual(result.fixedEdge, .bottom)
        XCTAssertEqual(result.frame.minY, anchor.maxY + PopupLayout.margin)
        let grown = PopupLayout.resized(result.frame, toHeight: 460, fixedEdge: result.fixedEdge, visible: main)
        XCTAssertEqual(grown.minY, result.frame.minY)
        XCTAssertFalse(grown.intersects(anchor))
        assertOnScreen(grown, main)
    }

    func testGrowingBelowKeepsTheTopEdge() {
        let start = place(NSRect(x: 300, y: 700, width: 100, height: 20)).frame
        let grown = PopupLayout.resized(start, toHeight: 400, fixedEdge: .top, visible: main)
        XCTAssertEqual(grown.maxY, start.maxY)
        XCTAssertEqual(grown.height, 400)
    }

    func testStaysOnScreenAtEveryEdgeAndCorner() {
        for x in [-50.0, 0, 700, 1439, 1500] {
            for y in [-50.0, 0, 430, 859, 900] {
                let anchor = NSRect(x: x, y: y, width: 40, height: 18)
                assertOnScreen(place(anchor).frame, main)
                assertOnScreen(place(anchor, size: NSSize(width: 5000, height: 5000), reserving: 5000).frame, main)
            }
        }
    }

    func testAnchorLargerThanTheScreenStillGivesAVisibleFrame() {
        assertOnScreen(place(NSRect(x: -100, y: -100, width: 3000, height: 3000)).frame, main)
    }

    func testChoosesTheScreenHoldingTheAnchor() {
        let screens = [main, left]
        XCTAssertEqual(PopupLayout.visibleFrame(for: NSRect(x: -500, y: 900, width: 10, height: 10), in: screens), left)
        XCTAssertEqual(PopupLayout.visibleFrame(for: NSRect(x: 500, y: 400, width: 10, height: 10), in: screens), main)
        let anchor = NSRect(x: -30, y: 900, width: 20, height: 18)
        assertOnScreen(place(anchor, in: left).frame, left)
    }

    func testDisconnectedScreenFallsBackToTheNearestOne() {
        let stranded = NSRect(x: -1500, y: 700, width: 600, height: 400)
        let visible = PopupLayout.visibleFrame(for: stranded, in: [main])
        XCTAssertEqual(visible, main)
        let frame = PopupLayout.clamped(stranded, in: visible)
        assertOnScreen(frame, main)
        XCTAssertEqual(frame.size, stranded.size)
    }

    func testSizeLimits() {
        XCTAssertEqual(PopupLayout.clamped(NSSize(width: 10, height: 10), in: main), PopupLayout.minSize)
        XCTAssertEqual(PopupLayout.clamped(NSSize(width: 9999, height: 9999), in: main), NSSize(width: 1424, height: 844))
    }
}

/// Never answers.
private struct StalledProvider: TranslationProvider {
    let id = "stalled"
    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { _ in } }
}

@MainActor
final class PopupBehaviorTests: XCTestCase {
    private let keys = [AppSettings.Keys.popupSize, AppSettings.Keys.popupFontSize]
    private var saved: [Any?] = []

    override func setUp() async throws {
        saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() async throws {
        PopupController.shared.close()
        for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
    }

    func testPopupSizeRoundTripsAndClears() {
        XCTAssertNil(AppSettings.popupSize)
        AppSettings.popupSize = NSSize(width: 512.5, height: 333)
        XCTAssertEqual(AppSettings.popupSize, NSSize(width: 512.5, height: 333))
        AppSettings.popupSize = nil
        XCTAssertNil(AppSettings.popupSize)
        UserDefaults.standard.set("garbage", forKey: AppSettings.Keys.popupSize)
        XCTAssertNil(AppSettings.popupSize)
    }

    func testFontSizeIsLimited() {
        XCTAssertEqual(AppSettings.popupFontSize, 14)
        UserDefaults.standard.set(80.0, forKey: AppSettings.Keys.popupFontSize)
        XCTAssertEqual(AppSettings.popupFontSize, 22)
        UserDefaults.standard.set(2.0, forKey: AppSettings.Keys.popupFontSize)
        XCTAssertEqual(AppSettings.popupFontSize, 12)
    }

    private func show() -> TranslationPopupModel {
        let visible = NSScreen.screens[0].visibleFrame
        return PopupController.shared.show(original: "Hi", target: .vietnamese,
                                           anchor: NSRect(x: visible.midX, y: visible.maxY - 60, width: 80, height: 18),
                                           onReplace: nil, dismissOnInteraction: false)
    }

    func testSavedSizeIsUsedAndDoesNotFollowContent() async throws {
        AppSettings.popupSize = NSSize(width: 500, height: 300)
        let model = show()
        model.appendTranslation(String(repeating: "Một câu dài. ", count: 200))
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(PopupController.shared.frame?.size, NSSize(width: 500, height: 300))
    }

    func testAutomaticSizeGrowsWithContentUpToTheLimit() async throws {
        let model = show()
        let start = try XCTUnwrap(PopupController.shared.frame)
        XCTAssertEqual(start.height, PopupLayout.minSize.height)
        model.appendTranslation(String(repeating: "Một câu dài. ", count: 400))
        try await Task.sleep(for: .milliseconds(80))
        let grown = try XCTUnwrap(PopupController.shared.frame)
        XCTAssertGreaterThan(grown.height, start.height)
        XCTAssertLessThanOrEqual(grown.height, PopupLayout.maxAutomaticHeight)
        XCTAssertEqual(grown.maxY, start.maxY)
        // Growing by itself must not count as the user choosing a size.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(AppSettings.popupSize)
    }

    func testLongTextStaysAtTheTopWithItsInsetAfterGrowing() async throws {
        let model = show()
        model.appendTranslation(String(repeating: "Một câu dài. ", count: 400))
        try await Task.sleep(for: .milliseconds(600))
        func find(_ view: NSView) -> NSTextView? {
            (view as? NSTextView) ?? view.subviews.lazy.compactMap(find).first
        }
        let text = try XCTUnwrap(NSApp.windows.filter { $0 is NSPanel && $0.isVisible }
            .compactMap(\.contentView).lazy.compactMap(find).first)
        XCTAssertEqual(text.enclosingScrollView?.contentView.bounds.minY, 0)
        XCTAssertEqual(text.frame.minY, 0)
        XCTAssertEqual(text.textContainerOrigin.y, Theme.Popup.textInset.height)
    }

    /// Only the user closes a translation: with the close button, Esc, or by translating something else.
    func testOnlyTheMessageThatNothingWasCapturedClosesOnAnOutsideClick() async throws {
        TranslationService.shared.providerOverride = StalledProvider()
        defer { TranslationService.shared.providerOverride = nil }
        TriggerController.shared.presentRead(text: "Hello", element: nil, range: nil)
        XCTAssertTrue(PopupController.shared.isVisible)
        XCTAssertFalse(PopupController.shared.closesOnOutsideClick)
        XCTAssertFalse(PopupController.shared.isKey)
        let first = try XCTUnwrap(PopupController.shared.currentModel)
        XCTAssertTrue(first.isTranslating)

        TriggerController.shared.presentRead(text: "Another one", element: nil, range: nil)
        XCTAssertFalse(PopupController.shared.currentModel === first, "a new translation takes the place of the old one")

        TriggerController.shared.presentCaptureFailure("Nothing was selected")
        XCTAssertTrue(PopupController.shared.closesOnOutsideClick)
    }

    func testThePanelStaysInOtherAppsAndSpaces() throws {
        _ = show()
        let panel = try XCTUnwrap(NSApp.windows.lazy.compactMap { $0 as? NSPanel }.first { $0.isVisible && $0.level == .floating })
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertTrue(PopupController.shared.isVisible)
    }

    func testShowingThePopupDoesNotTakeFocus() {
        _ = show()
        XCTAssertFalse(PopupController.shared.isKey)
    }

    func testCoalescerDeliversFirstDeltaNowMergesTheRestAndLosesNothing() async throws {
        var chunks: [String] = []
        let coalescer = StreamCoalescer(interval: .milliseconds(30)) { chunks.append($0) }
        coalescer.add("a")
        XCTAssertEqual(chunks, ["a"])
        coalescer.add("b"); coalescer.add("c")
        XCTAssertEqual(chunks, ["a"])
        try await Task.sleep(for: .milliseconds(120))   // a stalled stream still shows what arrived
        XCTAssertEqual(chunks, ["a", "bc"])
        coalescer.add("d"); coalescer.add("e")
        coalescer.finish()
        XCTAssertEqual(chunks.joined(), "abcde")
        coalescer.add("x"); coalescer.add("y")
        coalescer.cancel()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(chunks.joined(), "abcdex")
    }
}

final class PopupThemeTests: XCTestCase {
    /// WCAG contrast with the sheet at its most transparent, over the worst possible backdrop.
    func testTextStaysReadableAtMinimumOpacity() throws {
        func luminance(_ white: Double) -> Double {
            white <= 0.04045 ? white / 12.92 : pow((white + 0.055) / 1.055, 2.4)
        }
        func white(_ color: NSColor, _ name: NSAppearance.Name) throws -> Double {
            var result: NSColor?
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                result = color.usingColorSpace(.sRGB)
            }
            return Double(try XCTUnwrap(result).redComponent)
        }
        let opacity = Theme.Popup.sheetOpacities.lowerBound
        for (name, backdrop) in [(NSAppearance.Name.aqua, 0.0), (.darkAqua, 1.0)] {
            let sheet = try white(Theme.Popup.sheet, name) * opacity + backdrop * (1 - opacity)
            for color in [Theme.Popup.text, Theme.Popup.secondaryText] {
                let pair = [luminance(sheet), luminance(try white(color, name))].sorted()
                XCTAssertGreaterThanOrEqual((pair[1] + 0.05) / (pair[0] + 0.05), 4.5, "\(name.rawValue)")
            }
        }
    }
}
