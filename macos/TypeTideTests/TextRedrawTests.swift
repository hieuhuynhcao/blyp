import AppKit
import XCTest
@testable import TypeTide

/// What stays on screen when a long original is replaced by a short translation.
@MainActor
final class TextRedrawTests: XCTestCase {
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    /// The rows of `view` below `top` with dark pixels, as the window server shows them: drawing again would hide old text.
    private func inkedRows(below top: CGFloat, in view: NSView) throws -> Int {
        // Swift no longer offers this call, but an app may still take a picture of its own window without permission.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let window = try XCTUnwrap(view.window)
        let boundsIgnoreFraming: UInt32 = 1, includingWindow: UInt32 = 8
        guard let image = unsafeBitCast(symbol, to: Capture.self)(.null, includingWindow, UInt32(window.windowNumber), boundsIgnoreFraming)?.takeRetainedValue(),
              image.width > 1 else { throw XCTSkip("No picture of the window") }
        let bitmap = NSBitmapImageRep(cgImage: image), scale = CGFloat(image.width) / window.frame.width
        let frame = view.convert(view.bounds, to: nil)
        let first = Int((window.frame.height - frame.maxY + top) * scale), last = Int((window.frame.height - frame.minY) * scale)
        return (first..<last).filter { row in
            stride(from: Int(frame.minX * scale), to: Int((frame.minX + 300) * scale), by: 1).contains {
                (bitmap.colorAt(x: $0, y: row)?.usingColorSpace(.deviceGray)?.whiteComponent ?? 1) < 0.5
            }
        }.count
    }

    private func check(_ translation: String, isMarkdown: Bool = false, line: UInt = #line) async throws {
        let original = (1...5).map { "Line \($0) of the original text, which is as long as a line in a report and waits here." }.joined(separator: "\n")
        // Only for this process: other test classes change the real settings at the same time.
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging([AppSettings.Keys.popupSize: "{620, 320}", AppSettings.Keys.popupFontSize: 14]) { $1 },
                                                forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        NSApp.appearance = NSAppearance(named: .aqua)
        defer { NSApp.appearance = nil }
        let model = PopupController.shared.show(original: original, target: .vietnamese, anchor: NSRect(x: 300, y: 500, width: 100, height: 20),
                                                onReplace: nil, dismissOnInteraction: false)
        model.isMarkdown = isMarkdown
        defer { PopupController.shared.close() }
        try await Task.sleep(for: .milliseconds(400))
        let scroll = try XCTUnwrap(NSApp.windows.lazy.filter(\.isVisible).compactMap { $0.contentView }
            .compactMap { self.find(NSTextView.self, in: $0)?.enclosingScrollView }.first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        XCTAssertGreaterThan(try inkedRows(below: scroll.bounds.height / 3, in: scroll), 20, "the original is on screen", line: line)

        model.setTranslation(translation)
        model.finishTranslation()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(text.string.contains("original"), line: line)
        XCTAssertGreaterThan(try inkedRows(below: 0, in: scroll), 5, "the translation is on screen", line: line)
        // Right under the last line of the translation, including the margin below it.
        let layout = try XCTUnwrap(text.layoutManager), container = try XCTUnwrap(text.textContainer)
        let end = layout.usedRect(for: container).maxY + text.textContainerInset.height
        XCTAssertEqual(try inkedRows(below: end, in: scroll), 0, "nothing of the original is left", line: line)
    }

    func testAShortTranslationLeavesNothingOfTheOriginal() async throws {
        try await check("Bến cảng yên tĩnh khi những chiếc thuyền đầu tiên trở về.\nKhông ai nhớ nổi.")
    }

    func testAShortFormattedTranslationLeavesNothingOfTheOriginal() async throws {
        try await check("**Bến cảng yên tĩnh** khi những chiếc thuyền đầu tiên trở về.\n\nKhông ai nhớ nổi.", isMarkdown: true)
    }
}
