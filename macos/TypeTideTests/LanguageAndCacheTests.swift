import XCTest
@testable import TypeTide

final class LanguageAndCacheTests: XCTestCase {
    override func invokeTest() {
        AppLanguage.override = .english   // these check English messages
        defer { AppLanguage.override = nil }
        super.invokeTest()
    }

    func testVietnameseCanBeSelectedAndDetected() throws {
        let vietnamese = try XCTUnwrap(Language(rawValue: "vi"))
        XCTAssertTrue(Language.allCases.contains(vietnamese))
        XCTAssertEqual(vietnamese.displayName, "Tiếng Việt (Vietnamese)")
        XCTAssertEqual(vietnamese.promptName, "Vietnamese")
        let text = "Xin chào, tôi muốn đọc tài liệu kỹ thuật bằng tiếng Việt."
        XCTAssertEqual(Language.detect(in: text), vietnamese)
        XCTAssertEqual(Language.detect(in: text.decomposedStringWithCanonicalMapping), vietnamese)
        let route = TranslationRouting.resolve(text: "The quick brown fox jumps over the lazy dog.",
            mode: .auto, isWrite: false, native: vietnamese, foreign: .english)
        XCTAssertEqual(route, TranslationRoute(source: .english, target: vietnamese))
    }

    @MainActor
    func testPopupStateTracksStreamingLifecycle() {
        let model = TranslationPopupModel(original: "你好", target: .english)
        XCTAssertEqual(model.phase, .waiting)

        model.appendTranslation("Hel")
        XCTAssertEqual(model.translation, "Hel")
        XCTAssertEqual(model.phase, .flowing)

        model.appendTranslation("lo")
        model.finishTranslation()
        XCTAssertEqual(model.phase, .complete)

        model.resetTranslation()
        XCTAssertEqual(model.phase, .waiting)
        XCTAssertTrue(model.translation.isEmpty)

        model.failTranslation("offline")
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.errorText, "offline")
    }

    func testLanguageDetectionAndUnknownInput() {
        XCTAssertEqual(Language.detect(in: "今天天气很好，我们出去散步吧。"), .chinese)
        XCTAssertEqual(Language.detect(in: "The quick brown fox jumps over the lazy dog."), .english)
        XCTAssertNil(Language.detect(in: "   \n"))
    }

    func testShortTextFallsBackToTheUsersTwoLanguages() {
        func route(_ text: String, isWrite: Bool) -> TranslationRoute {
            TranslationRouting.resolve(text: text, mode: .auto, isWrite: isWrite, native: .vietnamese, foreign: .english)
        }
        for isWrite in [true, false] {
            XCTAssertEqual(route("hi my name is Hieu", isWrite: isWrite), .init(source: .english, target: .vietnamese))
            for text in ["toi dang hoc", "mai gap nhe"] {
                XCTAssertEqual(route(text, isWrite: isWrite), .init(source: .vietnamese, target: .english), text)
            }
        }
        // Clearly another language: supported ones are kept, others are still reported as unknown.
        XCTAssertEqual(route("Je suis étudiant à Paris", isWrite: true).source, .french)
        XCTAssertNil(route("Guten Morgen, wie geht es dir", isWrite: true).source)
        XCTAssertNil(Language.detect(in: " \n", native: .vietnamese, foreign: .english))
    }

    func testDirectionLabels() {
        XCTAssertEqual(TranslationDirection.nativeToForeign.label(native: .chinese, foreign: .english), "中文 → English")
        XCTAssertEqual(TranslationDirection.foreignToNative.label(native: .chinese, foreign: .english), "English → 中文")
    }

    func testCacheKeyIncludesBackendDirectionAndText() {
        let cache = TranslationCache(capacity: 2)
        func key(_ provider: TranslationProvider, prompt: PromptTemplate? = .general, from: Language? = .chinese,
                 to: Language = .english, style: RewriteStyle = .faithful, format: String = "plain",
                 text: String = "你好") -> String {
            cache.key(backend: provider.cacheIdentity, prompt: prompt, from: from, to: to, style: style, format: format, text: text)
        }
        func cloud(_ url: String = "https://a.example/v1", _ model: String = "m1", key: String = "secret-1") -> OpenAIProvider {
            OpenAIProvider(baseURL: url, apiKey: key, model: model)
        }
        let a = key(cloud())
        let others = [
            key(cloud("https://b.example/v1")), key(cloud("https://a.example/v1", "m2")),
            key(OllamaProvider(model: "m1")), key(OllamaProvider(model: "m2")),
            key(cloud(), prompt: .learning), key(cloud(), prompt: nil),
            key(cloud(), from: nil), key(cloud(), to: .french), key(cloud(), style: .formal),
            key(cloud(), format: "markdown"), key(cloud(), text: "再见")
        ]
        XCTAssertEqual(Set(others + [a]).count, others.count + 1)
        // Same instructions under another name are the same prompt; the API key plays no part.
        XCTAssertEqual(a, key(cloud(), prompt: .init(id: "copy", name: "Copy", instructions: PromptTemplate.general.instructions)))
        XCTAssertEqual(a, key(cloud(key: "secret-2")))
        XCTAssertFalse(a.contains("secret"))
        cache.set("hello", for: a)
        XCTAssertEqual(cache.value(for: a), "hello")
    }

    func testCacheEvictsLeastRecentlyUsedEntry() {
        let cache = TranslationCache(capacity: 2)
        cache.set("A", for: "a")
        cache.set("B", for: "b")
        XCTAssertEqual(cache.value(for: "a"), "A") // a is now most recent
        cache.set("C", for: "c")

        XCTAssertNil(cache.value(for: "b"))
        XCTAssertEqual(cache.value(for: "a"), "A")
        XCTAssertEqual(cache.value(for: "c"), "C")
    }
}
