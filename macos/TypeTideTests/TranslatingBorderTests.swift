import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

@MainActor
final class TranslatingBorderTests: XCTestCase {
    func testOutlineFollowsAllFourSides() throws {
        let view = TranslatingBorderView(cornerRadius: 14, isAnimated: true)
        for size in [NSSize(width: 420, height: 180), NSSize(width: 900, height: 560)] {
            view.frame.size = size
            view.layout()
            let width = view.outline.lineWidth
            let box = try XCTUnwrap(view.outline.path).boundingBoxOfPath
            XCTAssertEqual(box.minX, width / 2, accuracy: 0.1)
            XCTAssertEqual(box.minY, width / 2, accuracy: 0.1)
            XCTAssertEqual(box.maxX, size.width - width / 2, accuracy: 0.1)
            XCTAssertEqual(box.maxY, size.height - width / 2, accuracy: 0.1)
            XCTAssertGreaterThanOrEqual(view.gradient.bounds.width, hypot(size.width, size.height))
        }
    }

    func testReduceMotionKeepsTheBorderStill() {
        let view = TranslatingBorderView(cornerRadius: 14, isAnimated: true)
        XCTAssertNotNil(view.gradient.animation(forKey: "turn"))
        view.isAnimated = false
        XCTAssertNil(view.gradient.animation(forKey: "turn"))
    }

    func testBorderExistsOnlyWhileTranslating() async throws {
        let model = TranslationPopupModel(original: "Hello", target: .vietnamese)
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 420, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TranslationPopupView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        func border(in view: NSView?) -> Bool {
            guard let view else { return false }
            return view is TranslatingBorderView || view.subviews.contains { border(in: $0) }
        }
        func waitUntil(_ expected: Bool) async throws {
            for _ in 0..<40 where border(in: window.contentView) != expected {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(border(in: window.contentView), expected)
        }
        try await waitUntil(true)
        model.appendTranslation("Xin")
        try await waitUntil(true)
        model.finishTranslation()
        try await waitUntil(false)
        model.resetTranslation()
        try await waitUntil(true)
        model.failTranslation("x")
        try await waitUntil(false)
    }
}
