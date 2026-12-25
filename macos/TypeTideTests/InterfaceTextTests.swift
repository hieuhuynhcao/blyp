import AppKit
import XCTest
@testable import TypeTide

final class InterfaceTextTests: XCTestCase {
    override func tearDown() { AppLanguage.override = nil }

    private func sources() throws -> [(name: String, text: String)] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "TypeTide")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testEveryTextHasAVietnameseVersion() throws {
        var used = Set(Language.allCases.map(\.promptName))
        for (name, text) in try sources() {
            for match in text.matches(of: /\btr\("((?:[^"\\]|\\.)*)"/) {
                let key = String(match.1).replacing("\\n", with: "\n")
                used.insert(key)
                XCTAssertNotNil(Vietnamese.strings[key], "\(name): \(key)")
            }
        }
        XCTAssertGreaterThan(used.count, 300)
        for (key, value) in Vietnamese.strings {
            XCTAssertTrue(used.contains(key), "no longer used: \(key)")
            XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
        }
    }

    /// Text passed straight to a control would stay English in the Vietnamese interface.
    func testNoViewShowsUntranslatedText() throws {
        let literal = /(?:\b(?:Text|Button|Label|Toggle|Picker|TextField|SecureField|Link|Menu|Section|LabeledContent|DisclosureGroup|Stepper|help|accessibilityLabel|accessibilityHint|settingsPage)\(|\b(?:title|subtitle|text|message|label|help|detail):)\s*"([^"\\\n]*[A-Za-z]{3}[^"\\\n]*)"/
        let names: Set = ["Blyp", "LLM", "Base URL"]
        for (name, text) in try sources() where !["PopupDemo.swift", "Benchmark.swift", "BackendHealthChecker.swift"].contains(name) {
            for match in text.matches(of: literal) where !names.contains(String(match.1)) {
                XCTFail("\(name): \(match.1)")
            }
        }
    }

    func testSwitchingLanguage() {
        AppLanguage.override = .vietnamese
        XCTAssertEqual(PreferencesSection.general.title, "Chung")
        XCTAssertEqual(LLMProfile.apple.label, "Apple · Trên máy")
        XCTAssertEqual(Language.english.displayName, "English (tiếng Anh)")
        XCTAssertEqual(Language.vietnamese.displayName, "Tiếng Việt")
        XCTAssertEqual(PromptTemplate.learning.displayName, "Học tiếng Anh")
        XCTAssertEqual(tr("Step %@ of 3", "2"), "Bước 2/3")
        AppLanguage.override = .english
        XCTAssertEqual(PreferencesSection.general.title, "General")
        XCTAssertEqual(LLMProfile.apple.label, "Apple · On this Mac")
        XCTAssertEqual(Language.vietnamese.displayName, "Tiếng Việt (Vietnamese)")
        XCTAssertEqual(PromptTemplate.learning.displayName, "Learn English")
        XCTAssertEqual(PromptTemplate(id: "general", name: "Của tôi", instructions: "x").displayName, "Của tôi", "a renamed prompt keeps its name")
    }

    /// What the model receives must not depend on the interface language.
    func testPromptsStayTheSameInBothLanguages() {
        func prompt(_ language: AppLanguage) -> String {
            AppLanguage.override = language
            return TranslationPrompt.system(target: .vietnamese, source: .english, style: .formal, boundary: "b")
        }
        XCTAssertEqual(prompt(.vietnamese), prompt(.english))
    }

    @MainActor
    func testMenuFollowsTheLanguage() {
        AppLanguage.override = .vietnamese
        let menu = MainMenu.make()
        XCTAssertEqual(menu.items.map(\.title), ["Blyp", "Sửa", "Cửa sổ"])
        XCTAssertEqual(menu.items[0].submenu?.items.filter { $0.keyEquivalent == "," }.map(\.title), ["Cài đặt…"])
    }
}

@MainActor
final class UsageTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "UsageTests"
    private var profile = LLMProfile(id: "p", name: "Gemini", kind: .openai, baseURL: "https://x.example", model: "m")

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testReadingUsage() {
        XCTAssertEqual(TokenUsage(openAI: ["prompt_tokens": 100, "completion_tokens": 20, "total_tokens": 120]), .init(input: 100, output: 20))
        XCTAssertEqual(TokenUsage(openAI: ["prompt_tokens": 100, "completion_tokens": 20, "total_tokens": 170]), .init(input: 100, output: 70),
                       "thinking tokens are billed as output")
        XCTAssertEqual(TokenUsage(openAI: ["prompt_tokens": 5, "completion_tokens": 1, "cost": 0.002] as [String: Any])?.cost, 0.002)
        XCTAssertNil(TokenUsage(openAI: NSNull()))
        XCTAssertNil(TokenUsage(openAI: nil))
    }

    func testCountsPerMonthAndModelAndSurvivesARestart() throws {
        let store = UsageStore(defaults: defaults)
        store.record(.init(input: 100, output: 50), for: profile, month: "2026-11")
        store.record(.init(input: 10, output: 5), for: profile, month: "2026-12")
        store.record(.init(input: 10, output: 5), for: profile, month: "2026-12")
        store.record(nil, for: profile, month: "2026-12")
        profile.model = "other"
        store.record(.init(input: 1, output: 1), for: profile, month: "2026-12")

        let rows = UsageStore(defaults: defaults).rows
        XCTAssertEqual(rows.count, 3)
        let december = try XCTUnwrap(rows.first { $0.month == "2026-12" && $0.model == "m" })
        XCTAssertEqual([december.input, december.output, december.requests, december.unmeasured], [20, 10, 3, 1])
    }

    func testCostUsesThePriceEvenWhenEnteredLater() throws {
        let store = UsageStore(defaults: defaults)
        store.record(.init(input: 1_000_000, output: 500_000), for: profile)
        XCTAssertTrue(store.rows[0].needsPrice)
        XCTAssertEqual(store.rows[0].cost, 0)
        profile.inputPrice = 0.3
        profile.outputPrice = 2
        store.updatePrices(from: profile)
        XCTAssertFalse(store.rows[0].needsPrice)
        XCTAssertEqual(store.rows[0].cost, 1.3, accuracy: 1e-9)
        store.removeAll()
        XCTAssertTrue(UsageStore(defaults: defaults).rows.isEmpty)
    }

    func testReportedCostIsNotCountedTwice() {
        let store = UsageStore(defaults: defaults)
        profile.inputPrice = 100
        profile.outputPrice = 100
        store.record(.init(input: 1_000, output: 1_000, cost: 0.01), for: profile)
        XCTAssertEqual(store.rows[0].cost, 0.01, accuracy: 1e-9)
        XCTAssertFalse(store.rows[0].needsPrice)
    }

    func testMonths() {
        XCTAssertEqual(UsageStore.month(of: Date(timeIntervalSince1970: 1_767_000_000)), "2025-12")
        AppLanguage.override = .vietnamese
        defer { AppLanguage.override = nil }
        XCTAssertTrue(UsageSettingsView.title("2026-12").contains("12"), UsageSettingsView.title("2026-12"))
    }

    func testPriceText() {
        XCTAssertEqual(["0.3", "0,3", " 12 ", "", "-1", "abc", "1.000,5"].map(LLMProfile.price), [0.3, 0.3, 12, nil, nil, nil, nil])
    }

    /// Profiles saved by the previous version have no prices.
    func testOlderProfilesStillLoad() throws {
        let old = #"{"id":"a","name":"A","kind":"openai","baseURL":"https://a.example","model":"m","temperature":0.3}"#
        XCTAssertNil(try JSONDecoder().decode(LLMProfile.self, from: Data(old.utf8)).inputPrice)
    }
}
