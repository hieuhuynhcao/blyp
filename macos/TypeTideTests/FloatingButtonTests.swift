import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

@MainActor
final class FloatingButtonTests: XCTestCase {
    private var arguments: [String: Any] = [:]

    override func setUp() async throws { arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain) }
    override func tearDown() async throws {
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        SelectionIconWindow.shared.hide()
    }

    /// Only for this process: the user's own choice stays.
    private func store(_ value: Any?) {
        var domain = arguments
        domain[AppSettings.Keys.floatingButtonStyle] = value
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    func testStoredStylesHaveFixedNames() {
        XCTAssertEqual(FloatingButtonStyle.allCases.map(\.rawValue), ["blyp", "coral", "ultraviolet", "sunset", "lagoon", "mint", "citrus"])
        for style in FloatingButtonStyle.allCases {
            store(style.rawValue)
            XCTAssertEqual(AppSettings.floatingButtonStyle, style)
        }
        for value in ["garbage", "", 7] as [Any] {
            store(value)
            XCTAssertEqual(AppSettings.floatingButtonStyle, .blyp)
        }
    }

    func testNames() {
        defer { AppLanguage.override = nil }
        AppLanguage.override = .vietnamese
        XCTAssertEqual(FloatingButtonStyle.allCases.map(\.displayName), ["Tím Blyp", "San hô", "Cực tím", "Hoàng hôn", "Vịnh xanh", "Bạc hà", "Chanh vàng"])
        AppLanguage.override = .english
        XCTAssertEqual(FloatingButtonStyle.allCases.map(\.displayName), ["Blyp Purple", "Coral", "Ultraviolet", "Sunset", "Lagoon", "Mint", "Citrus"])
    }

    private func picture(_ style: FloatingButtonStyle, isHovering: Bool, showsMark: Bool = true, dark: Bool = false) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: FloatingButtonFace(style: style, isHovering: isHovering, showsMark: showsMark)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 4
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }

    private func color(_ picture: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Double] {
        // As stored, which is sRGB: `usingColorSpace` would treat it as an older color space and lighten it.
        guard let color = picture.colorAt(x: x, y: y) else { return [0, 0, 0, 0] }
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
    }

    /// The white letter against the pixels right below it.
    func testTheLetterIsReadableInEveryStyle() throws {
        func luminance(_ color: [Double]) -> Double {
            let linear = color.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        for style in FloatingButtonStyle.allCases {
            for isHovering in [false, true] {
                let whole = try picture(style, isHovering: isHovering), below = try picture(style, isHovering: isHovering, showsMark: false)
                XCTAssertEqual(whole.pixelsWide, 128)
                var worst = 99.0, letters = 0
                for x in 0..<128 {
                    for y in 0..<128 where hypot(Double(x) - 63.5, Double(y) - 63.5) < 52 {
                        let white = color(whole, x, y).prefix(3).min()!, back = color(below, x, y)
                        guard white > 0.98 else { continue }
                        letters += 1
                        worst = min(worst, 1.05 / (luminance(back) + 0.05))
                    }
                }
                XCTAssertGreaterThan(letters, 300, "the letter was found")
                XCTAssertGreaterThanOrEqual(worst, 3, "\(style) hovering \(isHovering)")
            }
        }
    }

    func testColorsRunFromTheTopLeftCornerAndIgnoreDarkMode() throws {
        for style in FloatingButtonStyle.allCases {
            let light = try picture(style, isHovering: false), dark = try picture(style, isHovering: false, dark: true)
            for (x, y) in [(64, 12), (28, 32), (98, 98), (64, 64)] {
                for (a, b) in zip(color(light, x, y), color(dark, x, y)) { XCTAssertEqual(a, b, accuracy: 0.005, "\(style)") }
            }
            // Outside the darkened middle, near the end of the diagonal.
            let end = color(light, 98, 98), start = color(light, 30, 30)
            if style == .blyp { XCTAssertEqual(end[0], start[0], accuracy: 0.01) } else {
                XCTAssertGreaterThan(end[0] + end[1] + end[2], start[0] + start[1] + start[2] + 0.3, "\(style)")
            }
        }
    }

    func testTheFloatingButtonUsesTheChoice() async throws {
        store("sunset")
        SelectionIconWindow.shared.show(near: NSRect(x: 400, y: 400, width: 100, height: 20), fallback: .zero) { _ in }
        try await Task.sleep(for: .milliseconds(250))
        let view = try XCTUnwrap(NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.isVisible && $0.level == .floating }?.contentView)
        let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        // Between the letter and the border, on the bright side: more orange than the purple of Blyp.
        let place = Int(Double(picture.pixelsWide) * 0.72)
        let found = color(picture, place, place)
        XCTAssertGreaterThan(found[0], found[2] + 0.2)
    }
}
