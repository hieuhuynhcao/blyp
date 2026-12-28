import AppKit
import XCTest
@testable import TypeTide

/// What stays on screen when a long original is replaced by a short translation.
@MainActor
final class TextRedrawTests: XCTestCase {
    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    /// `view` as the window server shows it: drawing it again would hide old text.
    private func picture(of view: NSView) throws -> NSBitmapImageRep? {
        // Swift no longer offers this call, but an app may still take a picture of its own window without permission.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let window = try XCTUnwrap(view.window)
        let boundsIgnoreFraming: UInt32 = 1, includingWindow: UInt32 = 8
        guard let image = unsafeBitCast(symbol, to: Capture.self)(.null, includingWindow, UInt32(window.windowNumber), boundsIgnoreFraming)?.takeRetainedValue(),
              image.width > 1 else { return nil }
        let scale = CGFloat(image.width) / window.frame.width, frame = view.convert(view.bounds, to: nil)
        let area = CGRect(x: frame.minX * scale, y: (window.frame.height - frame.maxY) * scale, width: 300 * scale, height: frame.height * scale)
        return NSBitmapImageRep(cgImage: try XCTUnwrap(image.cropping(to: area.integral)))
    }

    /// While the display is off or locked, the window server gives an empty picture: one color, usually transparent.
    private func isEmpty(_ picture: NSBitmapImageRep?) -> Bool {
        guard let picture else { return true }
        let first = picture.colorAt(x: 0, y: 0)
        return !(0..<picture.pixelsHigh).contains { y in
            stride(from: 0, to: picture.pixelsWide, by: 2).contains { picture.colorAt(x: $0, y: y) != first }
        }
    }

    /// The rows below `top` with dark pixels.
    private func inkedRows(below top: CGFloat, in bitmap: NSBitmapImageRep?, of view: NSView) -> Int {
        guard let bitmap else { return 0 }
        let first = Int(top * CGFloat(bitmap.pixelsHigh) / view.bounds.height)
        return (first..<bitmap.pixelsHigh).filter { row in
            (0..<bitmap.pixelsWide).contains {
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
        let scroll = try XCTUnwrap(NSApp.windows.lazy.filter(\.isVisible).compactMap { $0.contentView }
            .compactMap { self.find(NSTextView.self, in: $0)?.enclosingScrollView }.first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        // Without the original on screen first, the rest would prove nothing.
        var before: NSBitmapImageRep?, tries = 0
        repeat {
            try await Task.sleep(for: .milliseconds(400))
            before = try picture(of: scroll)
            tries += 1
        } while tries < 8 && (isEmpty(before) || inkedRows(below: scroll.bounds.height / 3, in: before, of: scroll) <= 20)
        if isEmpty(before) { throw XCTSkip("The picture of the window stayed empty for 3 seconds; is the display off or locked?") }
        XCTAssertGreaterThan(inkedRows(below: scroll.bounds.height / 3, in: before, of: scroll), 20, "the original is on screen", line: line)

        model.setTranslation(translation)
        model.finishTranslation()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(text.string.contains("original"), line: line)
        let after = try XCTUnwrap(picture(of: scroll))
        XCTAssertGreaterThan(inkedRows(below: 0, in: after, of: scroll), 5, "the translation is on screen", line: line)
        // Right under the last line of the translation, including the margin below it.
        let layout = try XCTUnwrap(text.layoutManager), container = try XCTUnwrap(text.textContainer)
        let end = layout.usedRect(for: container).maxY + text.textContainerInset.height
        XCTAssertEqual(inkedRows(below: end, in: after, of: scroll), 0, "nothing of the original is left", line: line)
    }

    func testAShortTranslationLeavesNothingOfTheOriginal() async throws {
        try await check("Bến cảng yên tĩnh khi những chiếc thuyền đầu tiên trở về.\nKhông ai nhớ nổi.")
    }

    func testAShortFormattedTranslationLeavesNothingOfTheOriginal() async throws {
        try await check("**Bến cảng yên tĩnh** khi những chiếc thuyền đầu tiên trở về.\n\nKhông ai nhớ nổi.", isMarkdown: true)
    }
}
