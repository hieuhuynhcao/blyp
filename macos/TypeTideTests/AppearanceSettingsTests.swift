import AppKit
import SwiftUI
import XCTest
@testable import TypeTide

@MainActor
final class AppearanceSettingsTests: XCTestCase {
    private let suite = "com.hansel.blyp.tests.settings.\(UUID().uuidString)"
    private var store: UserDefaults!
    private var window: NSWindow?

    override func setUp() async throws {
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
        setAccessibility(true)
    }
    override func tearDown() async throws {
        window?.close()
        setAccessibility(false)
        store.removePersistentDomain(forName: suite)
        AppLanguage.override = nil
        NSApp.appearance = nil
    }

    /// SwiftUI builds its accessibility tree only once something asks for it. VoiceOver sets this attribute;
    /// on a CI machine nothing does, and the page would look empty. It only concerns this process.
    private func setAccessibility(_ isOn: Bool) {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: isOn), with: "AXEnhancedUserInterface")
    }

    private func open() async throws -> NSView {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 800), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AppearanceSettingsView().defaultAppStorage(store))
        window.orderFrontRegardless()
        self.window = window
        try await Task.sleep(for: .milliseconds(300))
        let page = try XCTUnwrap(window.contentView)
        let deadline = ContinuousClock.now + .seconds(5)
        while !elements(page).contains(where: { $0.accessibilityRole?() == .button }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(elements(page).contains { $0.accessibilityRole?() == .button }, "the page has no accessibility tree")
        return page
    }

    /// What VoiceOver gets. SwiftUI's elements answer these messages without declaring the protocol.
    private func elements(_ root: AnyObject) -> [AnyObject] {
        [root] + ((root.accessibilityChildren?() ?? nil) ?? []).flatMap { elements($0 as AnyObject) }
    }
    private func label(_ element: AnyObject) -> String { (element.accessibilityLabel?() ?? nil) ?? "" }
    private func selected(_ page: NSView) throws -> [String] {
        try styleButtons(page).filter { $0.isAccessibilitySelected?() == true }.map(label)
    }

    private func styleButtons(_ page: NSView) throws -> [AnyObject] {
        let names = FloatingButtonStyle.allCases.map(\.displayName)
        let all = elements(page).filter { $0.accessibilityRole?() == .button && names.contains(label($0)) }
        XCTAssertEqual(all.map(label), names)
        return all
    }

    func testPressingAStyleStoresIt() async throws {
        for language in [AppLanguage.vietnamese, .english] {
            AppLanguage.override = language
            let page = try await open()
            for (style, button) in zip(FloatingButtonStyle.allCases, try styleButtons(page)) {
                XCTAssertEqual(button.accessibilityPerformPress?(), true)
                XCTAssertEqual(store.string(forKey: AppSettings.Keys.floatingButtonStyle), style.rawValue)
                try await Task.sleep(for: .milliseconds(50))
                XCTAssertEqual(try selected(page), [style.displayName])
            }
            window?.close()
        }
    }

    func testUnknownStoredValuesShowTheDefaults() async throws {
        store.set("garbage", forKey: AppSettings.Keys.floatingButtonStyle)
        store.set("garbage", forKey: AppSettings.Keys.appAppearance)
        let page = try await open()
        XCTAssertEqual(try selected(page), [FloatingButtonStyle.blyp.displayName])
        XCTAssertEqual(store.string(forKey: AppSettings.Keys.floatingButtonStyle), "garbage", "looking changes nothing")
    }

    func testOpeningThePageAfterAnUpdateStoresNothing() async throws {
        store.set("minimal", forKey: AppSettings.Keys.popupStyle)
        store.set(18.0, forKey: AppSettings.Keys.popupFontSize)
        let before = store.persistentDomain(forName: suite) as NSDictionary?
        _ = try await open()
        XCTAssertEqual(store.persistentDomain(forName: suite) as NSDictionary?, before)
    }

    func testTheNoteTellsHowToTurnTheButtonOn() async throws {
        AppLanguage.override = .english
        func hasNote(_ page: NSView) -> Bool {
            elements(page).filter { $0.accessibilityRole?() == .staticText }
                .contains { "\(($0.accessibilityValue?() ?? nil) ?? "")".contains("The floating button is off") }
        }
        let off = try await open()
        XCTAssertTrue(hasNote(off))
        window?.close()
        store.set("icon", forKey: AppSettings.Keys.selectionTrigger)
        let on = try await open()
        // An empty tree has no note either.
        XCTAssertEqual(try styleButtons(on).count, FloatingButtonStyle.allCases.count)
        XCTAssertFalse(hasNote(on))
    }

    func testArrowKeysStopAtTheEnds() {
        XCTAssertEqual(FloatingButtonStyle.blyp.next(1), .coral)
        XCTAssertEqual(FloatingButtonStyle.blyp.next(-1), .blyp)
        XCTAssertEqual(FloatingButtonStyle.citrus.next(1), .citrus)
        XCTAssertEqual(FloatingButtonStyle.citrus.next(-1), .mint)
    }
}
