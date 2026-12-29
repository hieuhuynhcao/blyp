import AppKit
import XCTest
@testable import TypeTide

@MainActor
final class SelectionIconTests: XCTestCase {
    private let icon = SelectionIconWindow.shared
    private let selection = NSRect(x: 400, y: 400, width: 120, height: 20)

    override func tearDown() async throws { icon.hide() }

    private func panel() throws -> NSPanel {
        try XCTUnwrap(NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.isVisible && $0.level == .floating })
    }

    /// Someone using the Mac meanwhile hides the button with any click, as they should.
    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
        let click = [CGEventType.leftMouseDown, .rightMouseDown].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()!
        try XCTSkipIf(click < Date.now.timeIntervalSince(shownAt), "the mouse was clicked during the test")
    }
    private var shownAt = Date.now

    private func show() {
        shownAt = .now
        icon.show(near: selection, fallback: .zero) { _ in }
    }

    func testKeepsItsPlaceAndSizeInARoomierWindow() throws {
        var tapped: NSRect?
        icon.show(near: selection, fallback: .zero) { tapped = $0 }
        let expected = NSRect(x: selection.maxX + 6, y: selection.midY - 16, width: 32, height: 32)
        XCTAssertEqual(icon.frame, expected)
        let panel = try panel()
        XCTAssertGreaterThanOrEqual(panel.frame.width, 32 * 1.06, "room to grow while hovering")
        XCTAssertEqual(panel.frame.midX, expected.midX)
        XCTAssertEqual(panel.frame.midY, expected.midY)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        icon.tap()
        XCTAssertEqual(tapped, expected, "the popup grows out of the button, not out of its window")
    }

    /// Clicks there belong to the app underneath.
    func testEverythingOutsideTheCircleIsFullyTransparent() async throws {
        show()
        let panel = try panel()
        try await Task.sleep(for: .milliseconds(300))
        let view = try XCTUnwrap(panel.contentView)
        let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / view.bounds.width, center = view.bounds.width / 2
        var inside = 0
        for x in 0..<picture.pixelsWide {
            for y in 0..<picture.pixelsHigh {
                let distance = hypot((CGFloat(x) + 0.5) / scale - center, (CGFloat(y) + 0.5) / scale - center)
                let alpha = picture.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if distance > 17 { XCTAssertEqual(alpha, 0) }
                if distance < 15 { XCTAssertEqual(alpha, 1, accuracy: 0.01); inside += 1 }
            }
        }
        XCTAssertGreaterThan(inside, 0)
    }

    func testHidesAfterThreeSeconds() async throws {
        show()
        try await wait(2.6)
        XCTAssertTrue(icon.isVisible)
        try await wait(0.8)
        XCTAssertFalse(icon.isVisible)
    }

    func testStaysWhileThePointerIsOnItAndHidesSoonAfter() async throws {
        show()
        icon.hoverChanged(true)
        try await wait(3.6)
        XCTAssertTrue(icon.isVisible)
        icon.hoverChanged(false)
        try await wait(1.1)
        XCTAssertTrue(icon.isVisible)
        try await wait(0.8)
        XCTAssertFalse(icon.isVisible)
    }

    func testTheNextIconDoesNotInheritTheOldTimer() async throws {
        show()
        icon.hoverChanged(true)
        icon.hoverChanged(false)
        show()
        try await wait(2)
        XCTAssertTrue(icon.isVisible)
    }
}
