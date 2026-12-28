//
//  TranslationProvider.swift
//  TypeTide
//
//  翻译后端抽象：所有 provider 输出流式增量文本。
//

import Foundation

enum TranslationError: LocalizedError {
    case notConfigured(String)
    case network(String)
    case empty
    case incomplete

    static var incompleteMessage: String { tr("This may be an answer or only part of the text, not a full translation. Try again, or use another prompt or model.") }

    var errorDescription: String? {
        switch self {
        case .notConfigured(let m): return m
        case .network(let m): return m
        case .empty: return tr("Empty translation")
        case .incomplete: return Self.incompleteMessage
        }
    }

    var category: String {
        switch self {
        case .notConfigured: return "configuration"
        case .empty: return "emptyResponse"
        case .incomplete: return "incomplete"
        case .network(let message):
            // Blyp's own messages follow the interface language.
            if message == Endpoint.timedOut { return "timeout" }
            if [Endpoint.offline, Endpoint.interrupted].contains(message) { return "connectivity" }
            let lower = message.lowercased()
            if lower.contains("timed out") || lower.contains("timeout") { return "timeout" }
            if lower.contains("http 401") || lower.contains("http 403") || lower.contains("unauthorized") {
                return "authentication"
            }
            if lower.contains("could not connect") || lower.contains("cannot connect") ||
                lower.contains("network connection") || lower.contains("not connected") {
                return "connectivity"
            }
            return "provider"
        }
    }
}

/// 一次翻译请求
struct TranslationRequest {
    var text: String
    /// 源语言；nil 表示让模型自动判断
    let source: Language?
    let target: Language
    /// 风格（仅改写用；读翻译为 faithful）
    var style: RewriteStyle = .faithful
    var prompt: PromptTemplate = .general
    /// Tag name around the source text, new for every call.
    var boundary = TranslationPrompt.makeBoundary()
    /// The previous reply looked like an answer or was cut short.
    var isRetry = false
    var symbolRule = TranslationPrompt.strictSymbolRule
    /// Extra fixed rules when the text carries Markdown or placeholders.
    var formatRules: String?
}

/// What a translation stream reports.
enum TranslationEvent: Equatable {
    case delta(String)
    /// Discard everything received so far; a new attempt or a cleaned result follows.
    case reset
    /// The complete text so far, replacing everything received before.
    case replace(String)
    /// The result still looks wrong after a retry. It is shown, never used silently.
    case warning(String)
}

protocol TranslationProvider {
    var id: String { get }
    /// Everything about the backend that can change its output (URL, model), without credentials.
    var cacheIdentity: String { get }
    /// False for engines that aren't LLMs: prompts and answer checks don't apply.
    var usesPrompt: Bool { get }
    /// Whether the model may guess lost subscripts and superscripts (`TranslationPrompt.lostScriptsRule`).
    var restoresScripts: Bool { get }
    /// Translate separate pieces of one text, in order.
    func translate(_ requests: [TranslationRequest]) async throws -> [String]
    /// 返回译文增量（流式）。调用方负责拼接。
    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error>
}

extension TranslationProvider {
    var cacheIdentity: String { id }
    var usesPrompt: Bool { true }
    var restoresScripts: Bool { false }

    func translate(_ requests: [TranslationRequest]) async throws -> [String] {
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, request) in requests.enumerated() {
                group.addTask { @MainActor in
                    var full = ""
                    for try await delta in stream(request) { full += delta }
                    return (index, TranslationPrompt.removingTags(full, boundary: request.boundary))
                }
            }
            var results = Array(repeating: "", count: requests.count)
            for try await (index, text) in group { results[index] = text }
            return results
        }
    }
}
