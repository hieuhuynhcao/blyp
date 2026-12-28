import XCTest
@testable import TypeTide

@MainActor
final class UpdateCheckerTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "UpdateCheckerTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func checker(_ current: String, _ answer: String, status: Int = 200) -> UpdateChecker {
        UpdateChecker(defaults: defaults, current: current) { _ in (Data(answer.utf8), status) }
    }

    func testComparingVersions() {
        XCTAssertTrue(UpdateChecker.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0.0", than: "0.1.22"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.0", than: "1.0.1"))
    }

    func testNewVersionIsShownAndRememberedUntilInstalled() async {
        let first = checker("1.0.0", #"{"tag_name":"v1.1.0","html_url":"https://evil.example"}"#)
        let succeeded = await first.check()
        XCTAssertTrue(succeeded)
        XCTAssertEqual(first.newVersion, "1.1.0")
        XCTAssertEqual(checker("1.0.0", "").newVersion, "1.1.0", "still shown after a restart")
        XCTAssertNil(checker("1.1.0", "").newVersion, "gone once installed")
        XCTAssertEqual(UpdateChecker.downloadPage.host(), "github.com")
    }

    func testNothingNewAndNothingReleased() async {
        for (answer, status) in [(#"{"tag_name":"v1.0.0"}"#, 200), ("{}", 404)] {
            let checker = checker("1.0.0", answer, status: status)
            await checker.check()
            XCTAssertNil(checker.newVersion)
            XCTAssertEqual(checker.status, .upToDate)
        }
    }

    func testBadAnswersFailWithoutCountingAsACheck() async {
        for (answer, status) in [("", 200), (#"{"tag_name":"latest"}"#, 200), (#"{"tag_name":"v9.0.0"}"#, 403)] {
            let checker = checker("1.0.0", answer, status: status)
            let succeeded = await checker.check()
            XCTAssertFalse(succeeded)
            XCTAssertNil(checker.newVersion)
            XCTAssertEqual(checker.timeUntilDue(), 0)
        }
    }

    func testEachNewVersionIsAnnouncedOnce() async {
        var announced: [String] = []
        func run(_ latest: String, isManual: Bool = false) async {
            let checker = checker("1.0.0", #"{"tag_name":"v\#(latest)"}"#)
            checker.announce = { announced.append($0) }
            if isManual { await checker.checkNow() } else { await checker.checkInBackground() }
        }
        await run("1.0.0")
        XCTAssertEqual(announced, [])
        await run("1.1.0")
        await run("1.1.0")
        XCTAssertEqual(announced, ["1.1.0"], "once, also after a restart")
        await run("1.2.0", isManual: true)
        await run("1.2.0")
        XCTAssertEqual(announced, ["1.1.0"], "whoever clicked Check Now has already read it in Settings")
        await run("1.3.0")
        XCTAssertEqual(announced, ["1.1.0", "1.3.0"])
    }

    func testNoticeDoesNotTakeTheFocus() throws {
        let active = NSApp.isActive, key = NSApp.keyWindow
        var updated = 0
        UpdateNotice.show(version: "9.9.9") { updated += 1 }
        let panel = try XCTUnwrap(UpdateNotice.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(NSApp.isActive, active)
        XCTAssertTrue(NSApp.keyWindow === key)
        let screen = try XCTUnwrap(panel.screen ?? NSScreen.main)
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        UpdateNotice.close()
        XCTAssertNil(UpdateNotice.panel)
        XCTAssertEqual(updated, 0, "nothing starts without a click")
    }

    func testAtMostOncePerDay() async {
        let checker = checker("1.0.0", #"{"tag_name":"v1.0.0"}"#)
        XCTAssertTrue(checker.isAutomatic)
        XCTAssertEqual(checker.timeUntilDue(), 0)
        await checker.check()
        XCTAssertGreaterThan(checker.timeUntilDue(), 23 * 3600)
        XCTAssertLessThanOrEqual(checker.timeUntilDue(now: .now.addingTimeInterval(25 * 3600)), 0)
        defaults.set(false, forKey: UpdateChecker.Key.automatic)
        XCTAssertFalse(checker.isAutomatic)
    }
}
