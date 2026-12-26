import Network
import XCTest
@testable import TypeTide

private final class FakeKeyStore: APIKeyStore {
    var entries: [String: String] = [:]
    var refuses = false
    private(set) var reads = 0
    func key(for account: String) -> String { reads += 1; return entries[account] ?? "" }
    func hasKey(for account: String) -> Bool { entries[account] != nil }
    func setKey(_ key: String, for account: String) -> Bool {
        guard !refuses else { return false }
        entries[account] = key.isEmpty ? nil : key
        return true
    }
}

/// Answers only when told to, like someone typing a password.
private final class SlowKeyStore: APIKeyStore {
    var entries: [String: String] = [:]
    private(set) var loads = 0
    private(set) var waiting: [CheckedContinuation<Bool, Never>] = []
    func key(for account: String) -> String { entries[account] ?? "" }
    func hasKey(for account: String) -> Bool { entries[account] != nil }
    func setKey(_ key: String, for account: String) -> Bool { entries[account] = key; return true }
    func loadKey(for account: String) async -> String {
        loads += 1
        let denied = await withCheckedContinuation { waiting.append($0) }
        return denied ? "" : entries[account] ?? ""
    }
    func answer(denied: Bool = false) {
        let all = waiting
        waiting = []
        all.forEach { $0.resume(returning: denied) }
    }
}

@MainActor
final class LLMProfileStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "LLMProfileStoreTests"
    private let keys = FakeKeyStore()

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func store() -> LLMProfileStore { LLMProfileStore(defaults: defaults, keys: keys) }
    private let deepSeek = LLMProfile(id: "d", name: "DeepSeek", kind: .openai, baseURL: "https://api.deepseek.com", model: "m")

    func testANewInstallHasOnlyAppleTranslation() {
        XCTAssertEqual(store().profiles, [.apple])
        XCTAssertEqual(store().defaultProfile, .apple)
    }

    func testProfilesPersistAndKeysStayOutOfUserDefaults() throws {
        let first = store()
        XCTAssertTrue(first.save(deepSeek, key: "sk-very-secret"))
        first.defaultID = "d"
        var edited = deepSeek
        edited.temperature = nil
        XCTAssertTrue(first.save(edited, key: "sk-very-secret"))

        let reloaded = store()
        XCTAssertEqual(reloaded.profiles, [.apple, edited])
        XCTAssertEqual(reloaded.defaultProfile, edited)
        XCTAssertEqual(reloaded.key(for: edited), "sk-very-secret")
        let saved = try PropertyListSerialization.data(fromPropertyList: defaults.persistentDomain(forName: suite)!, format: .xml, options: 0)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("secret"))
        XCTAssertNil(try XCTUnwrap(defaults.data(forKey: "llmProfiles")).range(of: Data("secret".utf8)))
    }

    /// macOS shows its password dialog while a key is being read.
    func testAKeyIsReadOnceAndTheDialogDoesNotCountAsClickingAway() async throws {
        let slow = SlowKeyStore()
        slow.entries["d"] = "k"
        let store = LLMProfileStore(defaults: defaults, keys: slow)
        let provider = store.provider(for: deepSeek)
        XCTAssertEqual(slow.loads, 0, "choosing a model alone asks for nothing")
        XCTAssertTrue(provider.usesPrompt)
        XCTAssertFalse(store.mayBeInKeychainDialog(clickAt: ProcessInfo.processInfo.systemUptime))

        async let first = store.loadKey(for: deepSeek)
        async let second = store.loadKey(for: deepSeek)
        while slow.waiting.isEmpty { await Task.yield() }
        let click = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(store.mayBeInKeychainDialog(clickAt: click))
        slow.answer()
        let keys = try await [first, second]
        XCTAssertEqual(keys, ["k", "k"])
        XCTAssertTrue(store.mayBeInKeychainDialog(clickAt: click), "a click that is delivered late")
        XCTAssertFalse(store.mayBeInKeychainDialog(clickAt: ProcessInfo.processInfo.systemUptime + 0.01))
        _ = try await store.loadKey(for: deepSeek)
        XCTAssertEqual(slow.loads, 1)

        XCTAssertTrue(store.save(deepSeek, key: "new"))
        async let changed = store.loadKey(for: deepSeek)
        while slow.waiting.isEmpty { await Task.yield() }
        slow.answer()
        let new = try await changed
        XCTAssertEqual(new, "new")
    }

    func testARefusedKeyIsExplainedAndAskedForAgain() async throws {
        let slow = SlowKeyStore()
        slow.entries["d"] = "k"
        let store = LLMProfileStore(defaults: defaults, keys: slow)
        for (denied, attempt) in [(true, 1), (false, 2)] {
            let result = Task { try await store.loadKey(for: deepSeek) }
            while slow.waiting.isEmpty { await Task.yield() }
            slow.answer(denied: denied)
            switch await result.result {
            case .success(let key): XCTAssertEqual(key, "k"); XCTAssertFalse(denied)
            case .failure(let error): XCTAssertEqual((error as? TranslationError)?.category, "configuration"); XCTAssertTrue(denied)
            }
            XCTAssertEqual(slow.loads, attempt)
        }
    }

    func testDeletingAProfileDeletesItsKeyAndFallsBackToAppleNotACloud() {
        let store = store()
        XCTAssertTrue(store.save(deepSeek, key: "a"))
        XCTAssertTrue(store.save(.init(id: "o", name: "Other", kind: .openai, baseURL: "https://x.example", model: "m"), key: "b"))
        store.defaultID = "d"
        XCTAssertTrue(store.delete(deepSeek))
        XCTAssertEqual(keys.entries, ["o": "b"])
        XCTAssertEqual(store.defaultProfile, .apple)
        XCTAssertFalse(store.delete(.apple))
        XCTAssertEqual(store.profiles.count, 2)
    }

    func testNothingChangesWhenTheKeychainRefuses() {
        let store = store()
        XCTAssertTrue(store.save(deepSeek, key: "a"))
        keys.refuses = true
        XCTAssertFalse(store.save(.init(id: "o", name: "Other", kind: .openai), key: "b"))
        XCTAssertFalse(store.delete(deepSeek))
        XCTAssertEqual(store.profiles, [.apple, deepSeek])
    }

    func testEarlierCloudSettingsBecomeAProfileWithoutTouchingTheKey() {
        defaults.set("openai", forKey: "translationBackend")
        defaults.set("https://generativelanguage.googleapis.com/v1beta/openai", forKey: "openAIBaseURL")
        defaults.set("gemini-x", forKey: "openAIModel")
        defaults.set("qwen3:8b", forKey: "selectedModel")
        keys.entries = ["cloud-api-key": "old-key"]

        let migrated = store()
        XCTAssertEqual(migrated.profiles.map(\.name), ["Apple", "Ollama", "Gemini"])
        XCTAssertEqual(migrated.defaultProfile.model, "gemini-x")
        XCTAssertEqual(migrated.profiles[1].model, "qwen3:8b")
        XCTAssertEqual(keys.reads, 0, "looking at old settings must not read the key")
        XCTAssertEqual(migrated.key(for: migrated.defaultProfile), "old-key")
        XCTAssertNil(defaults.data(forKey: "llmProfiles"), "nothing is written until the user changes something")
        XCTAssertEqual(defaults.string(forKey: "openAIModel"), "gemini-x")

        XCTAssertTrue(migrated.save(deepSeek, key: ""))
        XCTAssertEqual(store().profiles.map(\.name), ["Apple", "Ollama", "Gemini", "DeepSeek"])
        XCTAssertEqual(store().defaultProfile.name, "Gemini")
    }

    func testAKeySavedWithDefaultSettingsIsNotForgotten() {
        keys.entries = ["cloud-api-key": "k"]
        XCTAssertEqual(store().profiles.map(\.name), ["Apple", "OpenAI"])
        XCTAssertEqual(store().defaultProfile, .apple)
    }

    func testOnDeviceOrCloud() {
        func place(_ kind: TranslationBackend, _ url: String, _ model: String = "m") -> Bool {
            LLMProfile(id: "x", name: "x", kind: kind, baseURL: url, model: model).isOnDevice
        }
        XCTAssertTrue(place(.apple, ""))
        XCTAssertTrue(place(.ollama, OllamaConfig.baseURL))
        XCTAssertTrue(place(.openai, "http://localhost:1234/v1"))
        XCTAssertTrue(place(.openai, "http://[::1]:1234/v1"))
        XCTAssertFalse(place(.ollama, OllamaConfig.baseURL, "gpt-oss:120b-cloud"), "Ollama runs these in its cloud")
        XCTAssertFalse(place(.ollama, "https://ollama.example"))
        XCTAssertFalse(place(.openai, "https://localhost.example.com"))
        XCTAssertFalse(place(.openai, "http://localhost@example.com"))
        XCTAssertFalse(place(.openai, "https://127.0.0.1.example.com"))
    }

    func testPresetsAreHTTPSWithoutAModel() throws {
        for preset in LLMPreset.all where !preset.baseURL.isEmpty {
            XCTAssertNoThrow(try Endpoint.url(preset.baseURL, path: "/x"), preset.name)
            XCTAssertEqual(preset.newProfile().model, "")
        }
        XCTAssertThrowsError(try Endpoint.url("http://192.168.1.5:11434", path: "/x"))
        XCTAssertThrowsError(try Endpoint.url("localhost:1234", path: "/x"))
        XCTAssertEqual(try Endpoint.url("https://a.example/v1//", path: "/x").absoluteString, "https://a.example/v1/x")
    }
}

/// A one-reply HTTP server on 127.0.0.1.
nonisolated private final class LocalServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LocalServer")
    private let reply: [String]
    private let resets: Bool
    private var received: [String] = []
    var requests: [String] { queue.sync { received } }

    /// Sends the parts one after another, then closes the connection.
    init(status: String = "200 OK", length: Int? = nil, parts: [String], resets: Bool = false) throws {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/event-stream\r\n"
            + (length.map { "Content-Length: \($0)\r\n" } ?? "") + "Connection: close\r\n\r\n"
        reply = [header] + parts
        self.resets = resets
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async -> String {
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            receive(connection, "")
        }
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .ready = $0 { continuation.resume() } }
            listener.start(queue: queue)
        }
        return "http://127.0.0.1:\(listener.port!.rawValue)"
    }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ soFar: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            let text = soFar + String(decoding: data ?? Data(), as: UTF8.self)
            let parts = text.components(separatedBy: "\r\n\r\n")
            let length = text.firstMatch(of: /(?i)content-length: (\d+)/).flatMap { Int($0.1) } ?? 0
            guard parts.count > 1, parts.dropFirst().joined(separator: "\r\n\r\n").utf8.count >= length else {
                if data != nil { receive(connection, text) }
                return
            }
            received.append(text)
            send(connection, reply[...])
        }
    }

    private func send(_ connection: NWConnection, _ parts: ArraySlice<String>) {
        guard let part = parts.first else {
            if resets { connection.forceCancel() } else {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
            return
        }
        connection.send(content: Data(part.utf8), completion: .contentProcessed { [self] _ in
            queue.asyncAfter(deadline: .now() + 0.03) { self.send(connection, parts.dropFirst()) }
        })
    }
}

@MainActor
final class LocalServerTests: XCTestCase {
    override func invokeTest() {
        AppLanguage.override = .english   // these check English messages
        defer { AppLanguage.override = nil }
        super.invokeTest()
    }

    private var server: LocalServer?
    override func tearDown() async throws { server?.stop() }

    private func event(_ content: String, finish: String? = nil) -> String {
        "data: {\"choices\":[{\"delta\":{\"content\":\"\(content)\"},\"finish_reason\":\(finish.map { "\"\($0)\"" } ?? "null")}]}\n\n"
    }

    private func start(_ server: LocalServer) async -> String {
        self.server = server
        return await server.start()
    }

    private func run(_ provider: TranslationProvider) async -> (pieces: [String], error: String?) {
        var pieces: [String] = []
        do {
            for try await delta in provider.stream(.init(text: "Hello", source: .english, target: .vietnamese)) { pieces.append(delta) }
            return (pieces, nil)
        } catch { return (pieces, (error as? TranslationError)?.errorDescription ?? "\(error)") }
    }

    private func openAI(_ url: String, key: String = "", temperature: Double? = 0.3) -> OpenAIProvider {
        OpenAIProvider(baseURL: url + "/v1", apiKey: key, model: "m", temperature: temperature)
    }

    func testStreamingWithoutAKeyOnThisMac() async throws {
        let url = await start(try LocalServer(parts: [event("Xin "), event("chào"), "data: [DONE]\n\n"]))
        let result = await run(openAI(url, temperature: nil))
        XCTAssertNil(result.error)
        XCTAssertEqual(result.pieces, ["Xin ", "chào"])
        let request = try XCTUnwrap(server?.requests.first)
        XCTAssertTrue(request.hasPrefix("POST /v1/chat/completions"))
        XCTAssertFalse(request.lowercased().contains("authorization:"))
        XCTAssertFalse(request.contains("temperature"))
    }

    func testKeyAndTemperatureAreSentWhenSet() async throws {
        let url = await start(try LocalServer(parts: [event("Chào", finish: "stop")]))
        let result = await run(openAI(url, key: "k-1", temperature: 0.7))
        XCTAssertNil(result.error, "finish_reason is enough, [DONE] is optional")
        let request = try XCTUnwrap(server?.requests.first)
        XCTAssertTrue(request.contains("Bearer k-1"))
        let body = try XCTUnwrap(request.components(separatedBy: "\r\n\r\n").last)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(json["temperature"] as? Double), 0.7, accuracy: 1e-9)
    }

    func testHTTPErrorsAreExplained() async throws {
        for (status, body, expected) in [
            ("401 Unauthorized", "{\"error\":{\"message\":\"Bad key\"}}", ["HTTP 401", "API key was rejected", "Bad key"]),
            ("404 Not Found", "[{\"error\":{\"message\":\"no such model\"}}]", ["HTTP 404", "model or base URL", "no such model"]),
            ("429 Too Many Requests", "{\"error\":\"slow down\"}", ["HTTP 429", "Rate limit", "slow down"]),
            ("502 Bad Gateway", "<html>oops</html>", ["HTTP 502", "server has a problem"])
        ] {
            let url = await start(try LocalServer(status: status, parts: [body]))
            for provider in [openAI(url, key: "k") as TranslationProvider, OllamaProvider(baseURL: url, model: "m")] {
                let result = await run(provider)
                for text in expected { XCTAssertTrue(result.error?.contains(text) == true, "\(status): \(result.error ?? "none")") }
                XCTAssertFalse(result.error?.contains("<html>") == true)
            }
            server?.stop()
        }
    }

    func testAStreamCutInTheMiddleIsAnErrorAndIsNotCached() async throws {
        let text = "Cut \(UUID().uuidString)"
        for resets in [false, true] {
            let url = await start(try LocalServer(length: resets ? 10_000 : nil, parts: [event("Một nửa")], resets: resets))
            for _ in 1...2 {   // a cached half would succeed the second time
                do {
                    for try await _ in TranslationService.shared.stream(text: text, from: .english, to: .vietnamese, using: openAI(url)) {}
                    XCTFail("Expected an interruption")
                } catch { XCTAssertEqual((error as? TranslationError)?.errorDescription, Endpoint.interrupted) }
            }
            server?.stop()
        }
        let url = await start(try LocalServer(parts: ["{\"response\":\"Một\",\"done\":false}\n"]))
        let ollama = await run(OllamaProvider(baseURL: url, model: "m"))
        XCTAssertEqual(ollama.error, Endpoint.interrupted)
    }

    func testErrorsInsideAStreamAndLengthLimits() async throws {
        var url = await start(try LocalServer(parts: [event("A"), "data: {\"error\":{\"message\":\"Upstream died\"}}\n\n"]))
        var result = await run(openAI(url))
        XCTAssertEqual(result.error, "Upstream died")
        server?.stop()
        url = await start(try LocalServer(parts: [event("A", finish: "length"), "data: [DONE]\n\n"]))
        result = await run(openAI(url))
        XCTAssertTrue(result.error?.contains("length limit") == true)
    }

    func testUsageIsReportedAfterTheText() async throws {
        let url = await start(try LocalServer(parts: [
            event("Chào", finish: "stop"),
            "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":3,\"total_tokens\":15}}\n\n",
            "data: [DONE]\n\n"]))
        var reported: [TokenUsage?] = []
        let result = await run(OpenAIProvider(baseURL: url, apiKey: "", model: "m") { reported.append($0) })
        XCTAssertNil(result.error)
        XCTAssertEqual(reported, [.init(input: 12, output: 3)])
        XCTAssertTrue(server?.requests.first?.contains("include_usage") == true)
    }

    func testUsageWithoutNumbersAndRefusedRequests() async throws {
        var reported: [TokenUsage?] = []
        var url = await start(try LocalServer(parts: [event("Một nửa")]))
        _ = await run(OpenAIProvider(baseURL: url, apiKey: "", model: "m") { reported.append($0) })
        XCTAssertEqual(reported, [nil], "a cut request still counts")
        server?.stop()

        reported = []
        url = await start(try LocalServer(status: "400 Bad Request", parts: ["{\"error\":\"unknown field stream_options\"}"]))
        let result = await run(OpenAIProvider(baseURL: url, apiKey: "", model: "m") { reported.append($0) })
        XCTAssertTrue(result.error?.contains("HTTP 400") == true)
        XCTAssertEqual(server?.requests.map { $0.contains("stream_options") }, [true, false], "tried again without the option")
        XCTAssertTrue(reported.isEmpty)
    }

    func testOllamaStreams() async throws {
        let url = await start(try LocalServer(parts: ["{\"response\":\"Xin \"}\n", "{\"response\":\"chào\"}\n", "{\"response\":\"\",\"done\":true}\n"]))
        let result = await run(OllamaProvider(baseURL: url + "/", model: "m"))
        XCTAssertNil(result.error)
        XCTAssertEqual(result.pieces.joined(), "Xin chào")
    }

    func testAStoppedServerIsNamedInTheError() async throws {
        let url = await start(try LocalServer(parts: []))
        server?.stop()
        try await Task.sleep(for: .milliseconds(100))
        let result = await run(OllamaProvider(baseURL: url, model: "m"))
        XCTAssertTrue(result.error?.contains("Can't reach 127.0.0.1") == true, result.error ?? "none")
    }
}

final class SelectionSignalTests: XCTestCase {
    private func drag(_ change: (inout SelectionSignal) -> Void = { _ in }) -> SelectionSignal.Outcome {
        var signal = SelectionSignal(role: "AXWebArea", dragDistance: 80, allowsUnreported: true)
        change(&signal)
        return signal.outcome
    }

    func testReportedTextAlwaysShowsTheIcon() {
        XCTAssertEqual(SelectionSignal(selectedText: "Hi").outcome, .text("Hi"))
        XCTAssertEqual(SelectionSignal(selectedText: "  \n").outcome, .none)
        XCTAssertEqual(drag { $0.selectedText = "Hi" }, .text("Hi"))
    }

    func testGesturesCountOnlyWithTheSetting() {
        XCTAssertEqual(drag(), .unreported)
        XCTAssertEqual(drag { $0.role = nil }, .unreported)
        XCTAssertEqual(drag { $0.allowsUnreported = false }, .none)
        XCTAssertEqual(drag { $0.dragDistance = 3 }, .none, "a plain click")
        XCTAssertEqual(drag { $0.dragDistance = 0; $0.clickCount = 2 }, .unreported)
        XCTAssertEqual(drag { $0.dragDistance = 0; $0.clickCount = 3 }, .unreported)
    }

    func testNeverWhenNothingCanBeSelectedOrItIsPrivate() {
        XCTAssertEqual(drag { $0.isSelectionEmpty = true }, .none)
        XCTAssertEqual(drag { $0.isProtected = true }, .none)
        XCTAssertEqual(drag { $0.isProtected = true; $0.selectedText = "secret" }, .none)
        XCTAssertEqual(drag { $0.isSkippedApp = true; $0.selectedText = "Hi" }, .none)
        XCTAssertEqual(drag { $0.movedWindow = true }, .none)
        XCTAssertEqual(drag { $0.role = kAXOutlineRole }, .none, "Finder lists")
    }
}
