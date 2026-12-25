import XCTest
@testable import TypeTide

/// The page from the bug report: a Vietnamese heading made the whole text count as Vietnamese.
private let mixed = """
    Câu 1/10 Chọn trong từng danh sách
    You are choosing a storage mode for three separate semantic models.
    Which storage mode should you use for each model?
    5 million rows from CSV files, updated once each night. Visuals must respond as fast as possible.
    """

@MainActor
final class MixedLanguageTests: XCTestCase {
    override func invokeTest() {
        AppLanguage.override = .english   // these check English messages
        defer { AppLanguage.override = nil }
        super.invokeTest()
    }

    override func tearDown() async throws { TranslationService.shared.providerOverride = nil }

    private func requireApplePacks() async throws {
        for (source, target) in [(Language.english, Language.vietnamese), (.vietnamese, .english)] {
            guard await AppleTranslation.status(from: source, to: target) == .installed else {
                throw XCTSkip("Apple language pack \(source.rawValue)→\(target.rawValue) isn't installed")
            }
        }
    }

    private func route(_ text: String, isWrite: Bool = false) -> TranslationRoute {
        TranslationRouting.resolve(text: text, mode: .auto, isWrite: isWrite, native: .vietnamese, foreign: .english)
    }

    func testReadingMixedTextGoesToTheNativeLanguage() {
        XCTAssertEqual(Language.detect(in: mixed), .vietnamese, "the cause of the bug")
        XCTAssertEqual(route(mixed), .init(source: .english, target: .vietnamese))
        XCTAssertEqual(route("Tôi đang học về storage mode và composite model."), .init(source: .vietnamese, target: .english))
        XCTAssertEqual(route(mixed, isWrite: true).target, .english)
    }

    func testAppleTranslatesMixedTextIntoTheChosenLanguage() async throws {
        try await requireApplePacks()
        TranslationService.shared.providerOverride = AppleTranslationProvider()
        for source in [Language.vietnamese, .english, nil] {
            let result = try await TranslationService.shared.translateFully(text: mixed, from: source, to: .vietnamese)
            let lines = result.components(separatedBy: "\n")
            XCTAssertEqual(lines.count, 4)
            XCTAssertEqual(lines[0], "Câu 1/10 Chọn trong từng danh sách", "already Vietnamese, so kept word for word")
            for line in lines { XCTAssertEqual(Language.detect(in: line), .vietnamese, line) }
        }
        let english = try await TranslationService.shared.translateFully(text: mixed, from: .vietnamese, to: .english)
        let lines = english.components(separatedBy: "\n")
        XCTAssertEqual(Language.detect(in: lines[0]), .english, lines[0])
        XCTAssertEqual(lines[1], "You are choosing a storage mode for three separate semantic models.")
    }

    func testMixedSentencesInOneParagraph() async throws {
        try await requireApplePacks()
        TranslationService.shared.providerOverride = AppleTranslationProvider()
        let result = try await TranslationService.shared.translateFully(
            text: "Chọn Dual cho bảng Date. You should use Import for the others.", from: .vietnamese, to: .vietnamese)
        XCTAssertFalse(result.contains("You should"), result)
    }

    func testTextFullyInTheTargetLanguageIsStillExplained() async throws {
        TranslationService.shared.providerOverride = AppleTranslationProvider()
        do {
            let text = "Hôm nay trời đẹp, chúng ta đi dạo nhé."
            _ = try await TranslationService.shared.translateFully(text: text, from: .vietnamese, to: .vietnamese)
            XCTFail("Expected an explanation")
        } catch let error as TranslationError {
            XCTAssertTrue(error.errorDescription?.contains("already in Vietnamese") == true)
        }
    }

    func testModelsAreAskedForOneLanguage() {
        let prompt = TranslationPrompt.system(target: .vietnamese, source: nil)
        XCTAssertTrue(prompt.contains("If the text mixes languages, the whole result must be in the target language"))
        XCTAssertTrue(prompt.contains("from the detected language into Vietnamese"))
    }
}
