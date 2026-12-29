import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

/// The popup opens with its first line below the full top margin, and a resize never moves a reader who is there.
@MainActor
final class PopupTopTests: XCTestCase {
    private let popup = PopupController.shared
    private var arguments: [String: Any] = [:]
    private var savedStore: UserDefaults!
    private let storeName = "com.hansel.blyp.tests.top.\(UUID().uuidString)"

    override func setUp() async throws {
        savedStore = AppSettings.pinStore
        AppSettings.pinStore = try XCTUnwrap(UserDefaults(suiteName: storeName))
        arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    }
    override func tearDown() async throws {
        popup.close()
        AppSettings.pinStore.removePersistentDomain(forName: storeName)
        AppSettings.pinStore = savedStore
        NSApp.appearance = nil
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    private func saveSize(_ size: NSSize?) {
        var domain = arguments
        domain[AppSettings.Keys.popupSize] = size.map(NSStringFromSize)
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    private static let plain = String(repeating: "Mô hình tổng hợp gồm các bảng sau. Bộ lọc phải tải từ bộ nhớ đệm.\n", count: 20)
    private static let formula = String(repeating: "Gọi $Q_N$ là số truy vấn và $x^2$ là bình phương của $x$.\n", count: 20)
    private static let rich = "## Chế độ lưu trữ\n\nDùng **Dual** cho *Date*.\n\n1. Bước một\n2. Bước hai có dòng dài để kiểm tra phần thụt lề khi chữ phải xuống dòng trong bảng dịch\n\n> Trích dẫn\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nĐoạn cuối.\n\nĐoạn cuối nữa."

    private func textView(_ view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        return (view as? NSTextView) ?? view.subviews.lazy.compactMap { self.textView($0) }.first
    }
    private var text: NSTextView? {
        NSApp.windows.compactMap { $0 as? NSPanel }.filter { $0.isVisible && $0.level == .floating }.lazy.compactMap { self.textView($0.contentView) }.first
    }

    private func scrollView() throws -> NSScrollView { try XCTUnwrap(text?.enclosingScrollView) }

    private func assertAtTop(_ step: String, line: UInt = #line) async throws {
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(try scrollView().contentView.bounds.minY, 0, step, line: line)
    }

    /// With a mouse, macOS turns the overlay scroller into one that takes 17 pt from the text, often right after opening.
    private func changeWidth() throws {
        let scroll = try scrollView()
        scroll.scrollerStyle = scroll.scrollerStyle == .overlay ? .legacy : .overlay
        scroll.layoutSubtreeIfNeeded()
    }

    private func open(from icon: NSRect? = nil, original: String = "Let QN be the number of queries and x2 the square of x.") -> TranslationPopupModel {
        popup.show(original: original, target: .vietnamese, anchor: NSRect(x: 300, y: 600, width: 80, height: 18), onReplace: {}, expandingFrom: icon)
    }

    func testOpensAtTheTopThirtyTimes() async throws {
        saveSize(NSSize(width: 420, height: 260))
        var offsets: [CGFloat] = []
        for _ in 0..<30 {
            let model = open()
            model.isMarkdown = true
            model.appendTranslation(Self.rich)
            model.finishTranslation()
            try await Task.sleep(for: .milliseconds(100))
            try changeWidth()
            offsets.append(try scrollView().contentView.bounds.minY)
            popup.close()
        }
        XCTAssertEqual(offsets, Array(repeating: 0, count: 30))
    }

    private func checkEveryStep(_ content: String, isMarkdown: Bool = false, name: String) async throws {
        // 460 pt is the most the popup grows to by itself: longer text scrolls there too.
        for size in [NSSize(width: 420, height: 260), nil] {
            saveSize(size)
            let step = "\(name), \(size == nil ? "automatic" : "saved") size: "
            let model = open(original: String(repeating: "The original, shown until the translation starts. ", count: 60))
            try await assertAtTop(step + "original")
            try changeWidth()
            try await assertAtTop(step + "original, other width")
            model.isMarkdown = isMarkdown
            for part in 1...3 {
                model.appendTranslation(content + "\n")
                try await assertAtTop(step + "part \(part)")
                try changeWidth()
                try await assertAtTop(step + "part \(part), other width")
            }
            model.finishTranslation()
            try await assertAtTop(step + "finished")
            model.warning = "Bản dịch có thể thiếu"
            try await assertAtTop(step + "warning")
            try changeWidth()
            try await assertAtTop(step + "warning, other width")
            for look in [AppAppearance.dark, .light] { look.apply(); try await assertAtTop(step + look.rawValue) }
            model.warning = nil
            try await assertAtTop(step + "no warning")

            // Somebody who has read on stays there.
            let scroll = try scrollView()
            XCTAssertGreaterThan(try XCTUnwrap(text).frame.height, scroll.contentView.bounds.height + 160)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 150))
            for _ in 0..<2 {
                try changeWidth()
                try await Task.sleep(for: .milliseconds(50))
                XCTAssertGreaterThan(scroll.contentView.bounds.minY, 80, step + "reading further down")
                XCTAssertLessThan(scroll.contentView.bounds.minY, 260, step + "reading further down")
            }
            popup.close()
        }
    }

    func testPlainText() async throws { try await checkEveryStep(Self.plain, name: "plain") }
    func testMarkdown() async throws { try await checkEveryStep(Self.rich, isMarkdown: true, name: "Markdown") }
    func testFormulas() async throws { try await checkEveryStep(Self.formula, name: "formulas") }

    func testGrowingOutOfTheFloatingButton() async throws {
        saveSize(NSSize(width: 420, height: 260))
        for _ in 0..<5 {
            let model = open(from: NSRect(x: 386, y: 593, width: 32, height: 32))
            model.appendTranslation(Self.plain)
            model.finishTranslation()
            try await Task.sleep(for: .milliseconds(300))
            try await assertAtTop("expanded")
            try changeWidth()
            try await assertAtTop("expanded, other width")
            popup.close()
        }
    }

    func testPinnedPopupStartsEveryTextAtTheTop() async throws {
        saveSize(NSSize(width: 420, height: 260))
        open().appendTranslation(Self.plain)
        popup.togglePin()
        try await assertAtTop("pinned")
        for isMarkdown in [true, false, true] {
            let scroll = try scrollView()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
            let model = open()
            model.isMarkdown = isMarkdown
            model.appendTranslation(isMarkdown ? Self.rich : Self.plain)
            model.finishTranslation()
            try await assertAtTop("replaced")
            try changeWidth()
            try await assertAtTop("replaced, other width")
        }
    }

    func testDraggingTheEdgeAndChangingTheTextSize() async throws {
        func view(_ fontSize: Double) -> TranslationTextView {
            TranslationTextView(text: FormattedText(string: Self.plain), fontSize: fontSize, color: Theme.Popup.text, label: "")
        }
        let window = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: view(14))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(100))
        let text = try XCTUnwrap(textView(host)), clip = try XCTUnwrap(text.enclosingScrollView).contentView

        func drag() async throws {
            text.viewWillStartLiveResize()
            for width in [390, 350, 300, 330, 410] {
                window.setContentSize(NSSize(width: width, height: 600 - width))
                try await Task.sleep(for: .milliseconds(20))
            }
            text.viewDidEndLiveResize()
        }
        for size in [14.0, 18, 22, 12] {
            host.rootView = view(size)
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(clip.bounds.minY, 0, "\(size) pt")
            try await drag()
            XCTAssertEqual(clip.bounds.minY, 0, "dragged at \(size) pt")
        }
        clip.scroll(to: NSPoint(x: 0, y: 120))
        try await drag()
        XCTAssertGreaterThan(clip.bounds.minY, 40)
        host.rootView = view(16)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThan(clip.bounds.minY, 40)
    }
}
