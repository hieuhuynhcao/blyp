import AppKit
import XCTest
@testable import TypeTide

final class CompatibilityTests: XCTestCase {
    private var savedStyle: Any?

    override func setUp() {
        savedStyle = UserDefaults.standard.object(forKey: AppSettings.Keys.popupStyle)
        UserDefaults.standard.removeObject(forKey: AppSettings.Keys.popupStyle)
    }

    override func tearDown() {
        Compatibility.forcesMacOS15 = false
        AppLanguage.override = nil
        UserDefaults.standard.set(savedStyle, forKey: AppSettings.Keys.popupStyle)
    }

    /// Every symbol name in the source, including ones reached through `icon`, `symbol` and the button helpers.
    private func symbolNames() throws -> Set<String> {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "TypeTide")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let patterns = try [
            #"\b(?:systemName|systemSymbolName|systemImage|symbol|icon):([^,)\n]*)"#,
            #"\b(?:iconButton|point)\(([^,\n]*)"#,
            #"\browButton\(tr\("[^"]*"\), ([^,\n]*)"#,
            #"\bvar (?:icon|symbol|statusIcon): String \{([\s\S]*?)\n    \}"#
        ].map { try NSRegularExpression(pattern: $0) }
        var names = Set<String>()
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            for pattern in patterns {
                for match in pattern.matches(in: text, range: range) {
                    let place = String(text[Range(match.range(at: 1), in: text)!])
                    names.formUnion(place.matches(of: /"([a-z0-9.]+)"/).map { String($0.1) })
                }
            }
        }
        return names
    }

    func testEverySymbolExistsOnMacOS15() throws {
        let names = try symbolNames()
        XCTAssertGreaterThanOrEqual(names.count, 65)
        for name in names { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }

        // A newer macOS draws newer symbols too, so also look up when each one appeared.
        let table = URL(filePath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: table), format: nil) as? [String: Any])
        let years = try XCTUnwrap(plist["symbols"] as? [String: String])
        let releases = try XCTUnwrap(plist["year_to_release"] as? [String: [String: String]])
        for name in names {
            let version = try XCTUnwrap(years[name].flatMap { releases[$0]?["macOS"] }, name)
            XCTAssertNotEqual(version.compare("15.0", options: .numeric), .orderedDescending, "\(name) needs macOS \(version)")
        }
    }

    func testMacOS15GetsABlurredBackground() throws {
        Compatibility.forcesMacOS15 = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let surface = try XCTUnwrap(PopupSurface.wrap(content, cornerRadius: 22) as? BlurSurface)
        XCTAssertEqual(surface.blur.blendingMode, .behindWindow)
        XCTAssertEqual(surface.blur.state, .active)
        XCTAssertTrue(content.superview === surface)
        XCTAssertEqual(surface.layer?.cornerRadius, 22)
        XCTAssertEqual(surface.layer?.masksToBounds, true, "the overlay must not show square corners")
        surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(surface.blur.maskImage?.size, NSSize(width: 300, height: 200))
        surface.setFrameSize(NSSize(width: 400, height: 250))
        surface.layoutSubtreeIfNeeded()
        XCTAssertEqual(surface.blur.maskImage?.size, NSSize(width: 400, height: 250), "corners keep their shape when resized")
        XCTAssertEqual(content.frame.size, NSSize(width: 400, height: 250))

        UserDefaults.standard.set("minimal", forKey: AppSettings.Keys.popupStyle)
        XCTAssertTrue(PopupSurface.wrap(content, cornerRadius: 22) === content)
    }

    func testMacOS26KeepsGlass() throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Needs macOS 26") }
        let surface = PopupSurface.wrap(NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200)), cornerRadius: 22)
        XCTAssertTrue(surface.subviews.first is NSGlassEffectView)
    }

    func testStyleNameFollowsTheSystemButTheStoredValueDoesNot() {
        AppLanguage.override = .vietnamese
        XCTAssertEqual(PopupStyle.glass.rawValue, "glass")
        Compatibility.forcesMacOS15 = true
        XCTAssertEqual(PopupStyle.glass.displayName, "Nền mờ")
        Compatibility.forcesMacOS15 = false
        if #available(macOS 26, *) { XCTAssertEqual(PopupStyle.glass.displayName, "Liquid Glass") }
    }
}
