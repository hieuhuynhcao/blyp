import SwiftUI
import XCTest
@testable import TypeTide

@MainActor
final class LaunchScreenTests: XCTestCase {
    override func tearDown() async throws { SettingsRoute.shared.reset() }

    func testNewMacShowsTheWholeGuide() {
        XCTAssertEqual(LaunchScreen.atLaunch(hasSeenGuide: false, hasPermission: false), .guide)
        XCTAssertEqual(LaunchScreen.atLaunch(hasSeenGuide: false, hasPermission: true), .guide)
    }

    func testNothingOpensWhenThePermissionIsThere() {
        XCTAssertEqual(LaunchScreen.atLaunch(hasSeenGuide: true, hasPermission: true), .none)
    }

    func testLostPermissionOpensThePermissionScreen() {
        XCTAssertEqual(LaunchScreen.atLaunch(hasSeenGuide: true, hasPermission: false), .permission)
    }

    /// A shortcut can ask while the window is open on another section.
    func testGoingToThePermissionFromAnotherSection() {
        let route = SettingsRoute.shared
        route.selection = .usage
        route.showsGuide = true
        route.goToPermission()
        XCTAssertEqual(route.selection, .general)
        XCTAssertTrue(route.showsPermission)
        XCTAssertFalse(route.showsGuide)
        XCTAssertEqual(route.guidePage, 1, "the guide's own permission step")
        route.reset()
        XCTAssertFalse(route.showsPermission)
        XCTAssertEqual(route.guidePage, 0)
    }
}
