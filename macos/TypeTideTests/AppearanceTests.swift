import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

@MainActor
final class AppearanceTests: XCTestCase {
    private var arguments: [String: Any] = [:]
    private var savedStore: UserDefaults!

    override func setUp() async throws {
        arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        savedStore = AppSettings.pinStore
        AppSettings.pinStore = try XCTUnwrap(UserDefaults(suiteName: storeName))
    }

    override func tearDown() async throws {
        PopupController.shared.close()
        AppSettings.pinStore.removePersistentDomain(forName: storeName)
        AppSettings.pinStore = savedStore
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        NSApp.appearance = nil
    }

    private let storeName = "com.hansel.blyp.tests.appearance.\(UUID().uuidString)"

    /// Only for this process: the user's own choice stays.
    private func choose(_ value: Any?) {
        var domain = arguments
        domain[AppSettings.Keys.appAppearance] = value
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
        AppAppearance.applyChoice()
    }

    func testTheChoiceSetsTheAppearanceOfTheWholeApp() throws {
        XCTAssertEqual(AppAppearance.allCases.map(\.rawValue), ["light", "dark", "system"])
        choose("light")
        XCTAssertEqual(NSApp.appearance?.name, .aqua)
        let menu = try XCTUnwrap(NSApp.delegate as? AppDelegate).statusMenu
        XCTAssertEqual(menu.appearance?.name, .aqua)
        choose("dark")
        XCTAssertEqual(NSApp.appearance?.name, .darkAqua)
        XCTAssertEqual(NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
        for value in ["system", "garbage", "", 7] as [Any] {
            choose("dark")
            choose(value)
            XCTAssertNil(NSApp.appearance, "\(value) follows the system")
            XCTAssertNil(menu.appearance)
        }
    }

    func testTheAppearanceIsSetInOnePlace() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "TypeTide")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("preferredColorScheme"), file.lastPathComponent)
            XCTAssertEqual(text.contains(".appearance = "), file.lastPathComponent == "AppAppearance.swift", file.lastPathComponent)
        }
    }

    // MARK: An open popup

    private func textView(_ view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        return (view as? NSTextView) ?? view.subviews.lazy.compactMap { self.textView($0) }.first
    }

    private var openText: NSTextView? {
        NSApp.windows.compactMap { $0 as? NSPanel }.filter { $0.isVisible && $0.level == .floating }.lazy.compactMap { self.textView($0.contentView) }.first
    }

    /// How bright the most different pixel of the text is, from 0 to 1.
    private func inkBrightness(_ view: NSTextView) throws -> Double {
        let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.visibleRect))
        view.cacheDisplay(in: view.visibleRect, to: picture)
        var darkest = 1.0, brightest = 0.0
        for x in stride(from: 0, to: picture.pixelsWide, by: 1) {
            for y in stride(from: 0, to: min(picture.pixelsHigh, 120), by: 1) {
                guard let color = picture.colorAt(x: x, y: y), color.alphaComponent > 0.95 else { continue }
                darkest = min(darkest, color.greenComponent)
                brightest = max(brightest, color.greenComponent)
            }
        }
        return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? brightest : darkest
    }

    private func checkSwitching(markdown: Bool, isFinished: Bool, isPinned: Bool) async throws {
        choose("light")
        var replaced = 0, requests = 0
        let anchor = NSRect(x: 300, y: 500, width: 80, height: 18)
        let model = PopupController.shared.show(original: "Let QN be the number of queries and x2 the square of x.", target: .vietnamese,
                                                anchor: anchor, onReplace: { replaced += 1 })
        model.onRetry = { requests += 1 }
        model.onRetarget = { _ in requests += 1 }
        model.onPromptChange = { _ in requests += 1 }
        model.onDismiss = { requests += 1 }
        if isPinned { PopupController.shared.togglePin() }
        model.isMarkdown = markdown
        let line = "**Gọi** $Q_N$ là số truy vấn, $x^2$ là bình phương" + FootnoteMarks.mark("9") + ". Dòng này dài để phải cuộn.\n\n"
        model.appendTranslation(String(repeating: line, count: 40))
        if isFinished { model.finishTranslation() }
        try await Task.sleep(for: .milliseconds(400))

        let view = try XCTUnwrap(openText), scroll = try XCTUnwrap(view.enclosingScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 150))
        let text = NSAttributedString(attributedString: try XCTUnwrap(view.textStorage))
        let frame = PopupController.shared.frame, place = scroll.contentView.bounds
        XCTAssertLessThan(try inkBrightness(view), 0.4, "dark text")

        for (choice, isDark) in [("dark", true), ("light", false), ("dark", true)] {
            choose(choice)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(openText === view, "the same view")
            let ink = try inkBrightness(view)
            if isDark { XCTAssertGreaterThan(ink, 0.7, "light text") } else { XCTAssertLessThan(ink, 0.4, "dark text") }
            XCTAssertEqual(view.textStorage, text, "formats, scripts and footnotes")
            XCTAssertEqual(scroll.contentView.bounds, place)
            XCTAssertEqual(PopupController.shared.frame, frame)
            XCTAssertEqual(PopupController.shared.isPinned, isPinned)
            XCTAssertTrue(PopupController.shared.currentModel === model)
            XCTAssertEqual(model.isTranslating, !isFinished)
        }
        XCTAssertEqual(requests, 0, "nothing is translated again")
        model.onReplace?()
        XCTAssertEqual(replaced, 1)
        if !isFinished {
            model.appendTranslation("Hết.")
            model.finishTranslation()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(view.string.hasSuffix("Hết."))
        }
        PopupController.shared.close()
    }

    func testAnOpenPopupChangesOnlyItsColors() async throws { try await checkSwitching(markdown: true, isFinished: true, isPinned: false) }
    func testAPinnedPopupChangesOnlyItsColors() async throws { try await checkSwitching(markdown: false, isFinished: true, isPinned: true) }
    func testAPopupStillTranslatingChangesOnlyItsColors() async throws { try await checkSwitching(markdown: true, isFinished: false, isPinned: false) }

    // MARK: Contrast

    func testPopupTextIsReadableInAllFourCases() throws {
        func luminance(_ white: Double) -> Double { white <= 0.04045 ? white / 12.92 : pow((white + 0.055) / 1.055, 2.4) }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            var colors: [Double] = []
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                colors = [Theme.Popup.sheet, Theme.Popup.text, Theme.Popup.secondaryText].map { Double($0.usingColorSpace(.sRGB)!.redComponent) }
            }
            for backdrop in [0.0, 1.0] {
                // A stored opacity below the range counts as its lower end.
                let opacity = Theme.Popup.sheetOpacity(0, isSolid: false)
                let sheet = luminance(colors[0] * opacity + backdrop * (1 - opacity))
                for text in colors.dropFirst().map(luminance) {
                    XCTAssertGreaterThanOrEqual((max(sheet, text) + 0.05) / (min(sheet, text) + 0.05), 4.5, "\(name.rawValue) over \(backdrop)")
                }
            }
        }
    }

    func testAccessibilitySettingsMakeTheSheetSolid() {
        XCTAssertEqual(Theme.Popup.sheetOpacity(0.72, isSolid: true), 1)
        XCTAssertEqual(Theme.Popup.sheetOpacity(0.8, isSolid: false), 0.8)
        XCTAssertEqual(Theme.Popup.sheetOpacity(3, isSolid: false), 1)
    }

    // MARK: Copying

    func testCopiedTextIsTheSameInLightAndDark() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let samples = [FormattedText(string: "## Số $Q_N$\n\n**Đậm** và [link](https://example.com)\n\n| A | B |\n| --- | --- |\n| 1 | 2 |", isMarkdown: true,
                                     source: SymbolSource("QN")),
                       FormattedText(string: "Gọi $x^2$ là bình phương", source: SymbolSource("x2"))]
        func copies() -> [Data?] {
            samples.flatMap { sample -> [Data?] in
                sample.write(to: board)
                let whole = [NSPasteboard.PasteboardType.rtf, .html, .string].map { board.data(forType: $0) }
                let shown = sample.attributed(fontSize: 14, color: Theme.Popup.text)
                FormattedText.write(NSRange(location: 0, length: shown.length), of: shown, to: board, keepsFormatting: true)
                return whole + [NSPasteboard.PasteboardType.rtf, .string].map { board.data(forType: $0) }
            }
        }
        choose("light")
        var light: [Data?] = [], dark: [Data?] = []
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { light = copies() }
        choose("dark")
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { dark = copies() }
        XCTAssertEqual(light, dark)
        for data in dark.compactMap({ $0 }) {
            guard let text = NSAttributedString(rtf: data, documentAttributes: nil) else { continue }
            text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { color, _, _ in
                guard let color = (color as? NSColor)?.usingColorSpace(.sRGB) else { return }
                XCTAssertLessThan(color.greenComponent, 0.6, "not white")
            }
        }
    }
}
