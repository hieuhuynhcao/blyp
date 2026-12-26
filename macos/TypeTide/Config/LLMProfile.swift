import Combine
import Foundation

/// One way to translate: Apple Translation, an Ollama model or an OpenAI-compatible model.
/// The API key isn't part of it; it lives in the Keychain under `id`.
struct LLMProfile: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var kind: TranslationBackend
    var baseURL = ""
    var model = ""
    /// Nil leaves it to the server; some models refuse any value but their own.
    var temperature: Double? = 0.3
    /// USD per million tokens, entered by the user, to estimate the cost.
    var inputPrice: Double?
    var outputPrice: Double?

    /// Accepts "0.3" and "0,3".
    static func price(_ text: String) -> Double? {
        let number = Double(text.trimmingCharacters(in: .whitespaces).replacing(",", with: "."))
        return number.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }

    static let apple = LLMProfile(id: "apple", name: "Apple", kind: .apple)

    /// Whether the text stays on this Mac.
    var isOnDevice: Bool {
        switch kind {
        case .apple: true
        // Ollama also offers models that it runs in its own cloud, named like "x:cloud" or "x:120b-cloud".
        case .ollama: Endpoint.isLoopback(baseURL) && !model.lowercased().hasSuffix("cloud")
        case .openai: Endpoint.isLoopback(baseURL)
        }
    }

    var place: String { isOnDevice ? tr("On this Mac") : "Cloud" }
    var label: String { "\(name) · \(place)" }
}

/// Base URLs checked against each provider's documentation on 2026-12-25.
struct LLMPreset: Identifiable {
    let name: String
    var kind = TranslationBackend.openai
    let baseURL: String
    var pricingURL: String?
    var id: String { name }

    static let all = [
        LLMPreset(name: "Ollama", kind: .ollama, baseURL: OllamaConfig.baseURL),
        LLMPreset(name: "OpenAI", baseURL: "https://api.openai.com/v1", pricingURL: "https://platform.openai.com/docs/pricing"),
        LLMPreset(name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", pricingURL: "https://ai.google.dev/gemini-api/docs/pricing"),
        LLMPreset(name: "DeepSeek", baseURL: "https://api.deepseek.com", pricingURL: "https://api-docs.deepseek.com/quick_start/pricing"),
        LLMPreset(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", pricingURL: "https://openrouter.ai/models"),
        LLMPreset(name: "Z.ai", baseURL: "https://api.z.ai/api/paas/v4", pricingURL: "https://docs.z.ai/guides/overview/pricing"),
        LLMPreset(name: "", baseURL: "")
    ]

    var displayName: String { baseURL.isEmpty ? tr("Custom") : name }

    static func matching(_ url: String) -> LLMPreset? {
        let host = URL(string: url)?.host()
        return all.first { $0.kind == .openai && host != nil && URL(string: $0.baseURL)?.host() == host }
    }

    func newProfile() -> LLMProfile {
        LLMProfile(id: UUID().uuidString, name: name, kind: kind, baseURL: baseURL)
    }
}

enum Endpoint {
    static func isLoopback(_ url: String) -> Bool {
        guard let host = URL(string: url.trimmingCharacters(in: .whitespaces))?.host()?.lowercased() else { return false }
        return host == "localhost" || host == "::1" || host == "[::1]"
            || host.wholeMatch(of: /127\.\d{1,3}\.\d{1,3}\.\d{1,3}/) != nil
    }

    /// The request URL, or why it can't be used. Plain HTTP is only allowed to this Mac.
    static func url(_ base: String, path: String) throws -> URL {
        var base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { throw TranslationError.notConfigured(tr("Missing base URL. Add it in Settings → LLMs.")) }
        guard let url = URL(string: base + path), url.host() != nil, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else {
            throw TranslationError.notConfigured(tr("Invalid base URL. It should look like https://… or http://localhost:…"))
        }
        guard scheme == "https" || isLoopback(base) else {
            throw TranslationError.notConfigured(tr("Refusing to send your text over an insecure HTTP connection to another computer. Use https."))
        }
        return url
    }

    /// What went wrong, and what to do about it.
    static func message(status: Int, detail: String?) -> String {
        let hint = switch status {
        case 401, 403: tr("The API key was rejected. Check it in Settings → LLMs.")
        case 404: tr("The model or base URL wasn't found. Check them in Settings → LLMs.")
        case 429: tr("Rate limit or quota reached. Wait a moment, then try again.")
        case 500...599: tr("The server has a problem. Try again later.")
        default: ""
        }
        let summary = hint.isEmpty ? "HTTP \(status)" : "\(hint) (HTTP \(status))"
        return detail.map { "\(summary)\n\($0)" } ?? summary
    }

    static func message(for error: Error, url: URL) -> String {
        if let error = error as? TranslationError { return error.errorDescription ?? "" }
        switch (error as? URLError)?.code {
        case .cannotConnectToHost, .cannotFindHost:
            return tr("Can't reach %@. Check that it's running and the base URL is right.", (url.host() ?? "?") + (url.port.map { ":\($0)" } ?? ""))
        case .networkConnectionLost: return interrupted
        case .timedOut: return timedOut
        case .notConnectedToInternet: return offline
        default: return error.localizedDescription
        }
    }

    static var interrupted: String { tr("The connection ended before the translation was complete. Try again.") }
    static var timedOut: String { tr("The server took too long to answer. Try again.") }
    static var offline: String { tr("There is no internet connection.") }
}

@MainActor
final class LLMProfileStore: ObservableObject {
    static let shared = LLMProfileStore()

    private enum Keys {
        static let profiles = "llmProfiles"
        static let defaultProfile = "defaultLLMProfile"
    }

    /// The single cloud key of earlier versions stays where it is: the profile made from it uses this id.
    static let legacyCloudID = "cloud-api-key"

    private let defaults: UserDefaults
    private let keys: APIKeyStore
    /// Always contains Apple Translation, which needs no setup.
    @Published private(set) var profiles: [LLMProfile]
    @Published var defaultID: String { didSet { defaults.set(defaultID, forKey: Keys.defaultProfile) } }

    init(defaults: UserDefaults = .standard, keys: APIKeyStore? = nil) {
        let keys = keys ?? KeychainKeyStore()
        self.defaults = defaults
        self.keys = keys
        let stored = defaults.data(forKey: Keys.profiles).flatMap { try? JSONDecoder().decode([LLMProfile].self, from: $0) }
        let earlier = Self.fromEarlierSettings(defaults, keys: keys)
        var profiles = stored ?? earlier.profiles
        if !profiles.contains(where: { $0.id == LLMProfile.apple.id }) { profiles.insert(.apple, at: 0) }
        self.profiles = profiles
        defaultID = defaults.string(forKey: Keys.defaultProfile) ?? earlier.defaultID
    }

    /// Apple if the chosen one is gone: never a different cloud model.
    var defaultProfile: LLMProfile { profiles.first { $0.id == defaultID } ?? .apple }

    func key(for profile: LLMProfile) -> String {
        guard profile.kind == .openai else { return "" }
        return loadedKeys[profile.id] ?? keys.key(for: profile.id)
    }

    // MARK: Loading keys

    /// Kept until Blyp quits, so that macOS asks at most once, also after "Allow" instead of "Always Allow".
    private var loadedKeys: [String: String] = [:]
    private var loading: [String: Task<String, Never>] = [:]
    private var lastLoadEnded: TimeInterval = 0

    /// macOS may show its password dialog here; requests that arrive meanwhile share the answer.
    func loadKey(for profile: LLMProfile) async throws -> String {
        let id = profile.id
        if let key = loadedKeys[id] { return key }
        let task = loading[id] ?? Task {
            let key = await keys.loadKey(for: id)
            // Saving or deleting the profile meanwhile wins.
            if loading[id] != nil, !key.isEmpty { loadedKeys[id] = key }
            loading[id] = nil
            lastLoadEnded = ProcessInfo.processInfo.systemUptime
            return key
        }
        loading[id] = task
        let key = await task.value
        if key.isEmpty, keys.hasKey(for: id) {
            throw TranslationError.notConfigured(tr("macOS didn't let Blyp read the API key. Try again, enter your Mac password and choose Always Allow."))
        }
        return key
    }

    /// Whether a click (its event timestamp) may have been in the Keychain dialog, which belongs to another process.
    func mayBeInKeychainDialog(clickAt timestamp: TimeInterval) -> Bool { !loading.isEmpty || timestamp <= lastLoadEnded }

    /// The key is only read when a request is really sent.
    func provider(for profile: LLMProfile) -> TranslationProvider {
        Self.provider(for: profile, key: "") { [weak self] in try await self?.loadKey(for: profile) ?? "" }
    }

    static func provider(for profile: LLMProfile, key: String, loadKey: (() async throws -> String)? = nil) -> TranslationProvider {
        switch profile.kind {
        case .apple: AppleTranslationProvider()
        case .ollama: OllamaProvider(baseURL: profile.baseURL, model: profile.model, temperature: profile.temperature,
                                     onUsage: usageRecorder(for: profile))
        case .openai: OpenAIProvider(baseURL: profile.baseURL, apiKey: key, loadKey: loadKey, model: profile.model, temperature: profile.temperature,
                                     onUsage: usageRecorder(for: profile))
        }
    }

    private static func usageRecorder(for profile: LLMProfile) -> ((TokenUsage?) -> Void)? {
        profile.isOnDevice ? nil : { UsageStore.shared.record($0, for: profile) }
    }

    /// Adds or updates. Returns false, changing nothing, if the Keychain refused the key.
    func save(_ profile: LLMProfile, key: String) -> Bool {
        guard keys.setKey(profile.kind == .openai ? key : "", for: profile.id) else { return false }
        forgetKey(of: profile)
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile } else { profiles.append(profile) }
        persist()
        UsageStore.shared.updatePrices(from: profile)
        return true
    }

    /// Deletes the profile together with its key. Apple Translation stays.
    func delete(_ profile: LLMProfile) -> Bool {
        guard profile.id != LLMProfile.apple.id, keys.setKey("", for: profile.id) else { return false }
        forgetKey(of: profile)
        let wasDefault = defaultProfile.id == profile.id
        profiles.removeAll { $0.id == profile.id }
        if wasDefault { defaultID = LLMProfile.apple.id }
        persist()
        return true
    }

    private func forgetKey(of profile: LLMProfile) {
        loadedKeys[profile.id] = nil
        loading[profile.id] = nil
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(profiles), forKey: Keys.profiles)
        defaults.set(defaultID, forKey: Keys.defaultProfile)
    }

    /// Profiles for the one-backend settings of earlier versions. Only reads: the old values stay.
    private static func fromEarlierSettings(_ defaults: UserDefaults, keys: APIKeyStore) -> (profiles: [LLMProfile], defaultID: String) {
        let backend = TranslationBackend(rawValue: defaults.string(forKey: "translationBackend") ?? "") ?? .apple
        var profiles = [LLMProfile.apple], defaultID = LLMProfile.apple.id
        let ollamaModel = defaults.string(forKey: "selectedModel")
        if backend == .ollama || ollamaModel != nil {
            profiles.append(.init(id: "ollama", name: "Ollama", kind: .ollama, baseURL: OllamaConfig.baseURL,
                                  model: ollamaModel ?? "qwen2.5:3b"))
            if backend == .ollama { defaultID = "ollama" }
        }
        let baseURL = defaults.string(forKey: "openAIBaseURL"), model = defaults.string(forKey: "openAIModel")
        if backend == .openai || baseURL != nil || model != nil || keys.hasKey(for: legacyCloudID) {
            let url = baseURL ?? "https://api.openai.com/v1"
            profiles.append(.init(id: legacyCloudID, name: LLMPreset.matching(url)?.name ?? URL(string: url)?.host() ?? "Cloud", kind: .openai, baseURL: url,
                                  model: model ?? "gpt-4o-mini"))
            if backend == .openai { defaultID = legacyCloudID }
        }
        return (profiles, defaultID)
    }
}
