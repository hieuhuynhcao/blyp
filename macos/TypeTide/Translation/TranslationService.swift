//
//  TranslationService.swift
//  TypeTide
//
//  根据设置选择 provider，做缓存与流式输出。
//

import Foundation

@MainActor
final class TranslationService {
    static let shared = TranslationService()
    private init() {}

#if DEBUG
    /// XCTest seam used to keep network behavior deterministic.
    var providerOverride: TranslationProvider?
#endif

    private func currentProvider() -> TranslationProvider {
#if DEBUG
        if let providerOverride { return providerOverride }
#endif
        switch AppSettings.backend {
        case .apple: return AppleTranslationProvider()
        case .ollama: return OllamaProvider()
        case .openai: return OpenAIProvider()
        }
    }

    /// Whether the selected backend is an LLM that follows prompts.
    var usesPrompt: Bool { currentProvider().usesPrompt }

    /// 流式翻译。命中缓存时一次性 yield 全文；否则边流边累积，结束后写缓存。
    /// A reply that looks like an answer or is badly cut short is retried once, then flagged and not cached.
    func stream(text: String, from: Language?, to: Language, style: RewriteStyle = .faithful,
                prompt: PromptTemplate = .general, useCache: Bool = true) -> AsyncThrowingStream<TranslationEvent, Error> {
        let provider = currentProvider()
        let cacheKey = TranslationCache.shared.key(backend: provider.cacheIdentity,
                                                   prompt: provider.usesPrompt ? prompt : nil,
                                                   from: from, to: to, style: style, format: "plain", text: text)
        let characterCount = text.count

        return AsyncThrowingStream { continuation in
            let start = ContinuousClock.now
            if useCache, let cached = TranslationCache.shared.value(for: cacheKey) {
                continuation.yield(.delta(cached))
                continuation.finish()
                Self.recordTranslation(outcome: "cacheHit", provider: provider.id, start: start,
                                       firstToken: start, characterCount: characterCount)
                return
            }
            let task = Task {
                var firstToken: ContinuousClock.Instant?
                @MainActor func attempt(isRetry: Bool) async throws -> String {
                    let request = TranslationRequest(text: text, source: from, target: to, style: style,
                                                     prompt: prompt, isRetry: isRetry)
                    var full = ""
                    for try await delta in provider.stream(request) {
                        if firstToken == nil { firstToken = .now }
                        full += delta
                        continuation.yield(.delta(delta))
                    }
                    try Task.checkCancellation()
                    let trimmed = full.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleaned = TranslationPrompt.removingTags(trimmed, boundary: request.boundary)
                    guard !cleaned.isEmpty else { throw TranslationError.empty }
                    if cleaned != trimmed {
                        continuation.yield(.reset)
                        continuation.yield(.delta(cleaned))
                    }
                    return cleaned
                }
                @MainActor func isSuspicious(_ output: String) -> Bool {
                    provider.usesPrompt && OutputCheck.looksIncomplete(source: text, output: output)
                }
                do {
                    var result = try await attempt(isRetry: false)
                    if isSuspicious(result) {
                        continuation.yield(.reset)
                        result = try await attempt(isRetry: true)
                    }
                    let failed = isSuspicious(result)
                    if failed {
                        continuation.yield(.warning(TranslationError.incompleteMessage))
                    } else {
                        TranslationCache.shared.set(result, for: cacheKey)
                    }
                    continuation.finish()
                    Self.recordTranslation(outcome: failed ? "incomplete" : "success", provider: provider.id, start: start,
                                           firstToken: firstToken, characterCount: characterCount)
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                    Self.recordTranslation(outcome: "cancelled", provider: provider.id, start: start,
                                           firstToken: firstToken, characterCount: characterCount)
                } catch {
                    continuation.finish(throwing: error)
                    Self.recordTranslation(outcome: "failure", provider: provider.id, start: start,
                                           firstToken: firstToken, characterCount: characterCount,
                                           errorCategory: Self.errorCategory(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 一次性翻译（用于改写：需要完整结果再替换）。
    /// Throws `.incomplete` instead of returning a result that would silently replace the user's text.
    func translateFully(text: String, from: Language?, to: Language, style: RewriteStyle = .faithful,
                        prompt: PromptTemplate = .general) async throws -> String {
        var full = ""
        for try await event in stream(text: text, from: from, to: to, style: style, prompt: prompt) {
            switch event {
            case .delta(let delta): full += delta
            case .reset: full = ""
            case .warning: throw TranslationError.incomplete
            }
        }
        try Task.checkCancellation()
        let cleaned = full.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw TranslationError.empty }
        return cleaned
    }

    private static func recordTranslation(
        outcome: String,
        provider: String,
        start: ContinuousClock.Instant,
        firstToken: ContinuousClock.Instant?,
        characterCount: Int,
        errorCategory: String? = nil
    ) {
        let event = DiagnosticEvent(
            name: .translation,
            outcome: outcome,
            backend: provider,
            errorCategory: errorCategory,
            firstTokenMilliseconds: firstToken.map { start.duration(to: $0).milliseconds },
            totalMilliseconds: start.duration(to: .now).milliseconds,
            inputCharacterCount: characterCount
        )
        Task { await LocalDiagnostics.shared.record(event) }
    }

    private static func errorCategory(_ error: Error) -> String {
        if error is CancellationError { return "cancelled" }
        if let error = error as? TranslationError {
            return error.category
        }
        return "provider"
    }
}
