import XCTest
@testable import TypeTide

final class AppleTranslationTests: XCTestCase {
    @MainActor
    func testDefaultIsAppleAndExplicitChoicePersists() {
        let key = AppSettings.Keys.backend
        let old = UserDefaults.standard.object(forKey: key)
        defer {
            if let old { UserDefaults.standard.set(old, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(AppSettings.backend, .apple)
        AppSettings.backend = .ollama
        XCTAssertEqual(AppSettings.backend, .ollama)
        AppSettings.backend = .openai
        XCTAssertEqual(AppSettings.backend, .openai)
    }

    func testMissingPackAndUnsupportedPairAreExplained() throws {
        XCTAssertNil(AppleTranslation.problem(.installed, from: .english, to: .vietnamese))
        let missing = try XCTUnwrap(AppleTranslation.problem(.supported, from: .english, to: .vietnamese))
        XCTAssertTrue(missing.contains("Download it in Settings"))
        let unsupported = try XCTUnwrap(AppleTranslation.problem(.unsupported, from: .english, to: .bengali))
        XCTAssertTrue(unsupported.contains("doesn't support English → Bengali"))
    }

    func testStylesCannotSilentlyBecomePlainTranslations() async {
        for style in [RewriteStyle.formal, .casual, .polished] {
            await assertNotConfigured(.init(text: "Hello", source: .english, target: .vietnamese, style: style))
        }
    }

    func testSameLanguageIsRejected() async {
        await assertNotConfigured(.init(text: "Hello", source: .english, target: .english))
    }

    func testLiveEnglishVietnameseTranslationWhenInstalled() async throws {
        for (source, target) in [(Language.english, Language.vietnamese), (.vietnamese, .english)] {
            guard await AppleTranslation.status(from: source, to: target) == .installed else {
                throw XCTSkip("Apple language pack \(source.rawValue)→\(target.rawValue) isn't installed; tests never download it.")
            }
        }
        let vi = try await translate(.init(text: "Please save the document before closing the window.",
                                           source: .english, target: .vietnamese))
        XCTAssertEqual(Language.detect(in: vi), .vietnamese)
        XCTAssertTrue(vi.lowercased().contains("lưu"), vi)
        let en = try await translate(.init(text: "Vui lòng lưu tài liệu trước khi đóng cửa sổ.",
                                           source: nil, target: .english))
        XCTAssertTrue(en.lowercased().contains("save"), en)
    }

    private func translate(_ request: TranslationRequest) async throws -> String {
        var result = ""
        for try await delta in AppleTranslationProvider().stream(request) { result += delta }
        return result
    }

    private func assertNotConfigured(_ request: TranslationRequest, line: UInt = #line) async {
        do {
            _ = try await translate(request)
            XCTFail("Expected a configuration error", line: line)
        } catch let error as TranslationError {
            XCTAssertEqual(error.category, "configuration", line: line)
        } catch { XCTFail("Unexpected error: \(error)", line: line) }
    }
}
