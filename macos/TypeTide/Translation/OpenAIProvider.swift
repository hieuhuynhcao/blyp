//
//  OpenAIProvider.swift
//  TypeTide
//
//  OpenAI 兼容后端（chat/completions，SSE 流式）。
//  base URL 可指向官方或任意兼容端点。
//

import Foundation

struct OpenAIProvider: TranslationProvider {
    let id = "openai"
    let baseURL: String
    let apiKey: String
    /// Replaces `apiKey`, for a key that is still in the Keychain.
    let loadKey: (() async throws -> String)?
    let model: String
    let temperature: Double?
    /// Called once per request that the service accepted; nil if it gave no numbers.
    let onUsage: ((TokenUsage?) -> Void)?
    var cacheIdentity: String {
        [id, baseURL.trimmingTrailingSlash, model, temperature.map { "\($0)" } ?? "default"].joined(separator: "\u{1F}")
    }

    /// Only measured with a cloud model; the small ones on this Mac keep the strict rule.
    var restoresScripts: Bool { !Endpoint.isLoopback(baseURL) }

    init(baseURL: String, apiKey: String, loadKey: (() async throws -> String)? = nil, model: String, temperature: Double? = 0.3,
         onUsage: ((TokenUsage?) -> Void)? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.loadKey = loadKey
        self.model = model
        self.temperature = temperature
        self.onUsage = onUsage
    }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        let baseURL = self.baseURL
        let model = self.model
        return AsyncThrowingStream { continuation in
            let task = Task {
                let url: URL
                let apiKey: String
                do {
                    url = try Endpoint.url(baseURL, path: "/chat/completions")
                    apiKey = try await loadKey?() ?? self.apiKey
                    try Task.checkCancellation()   // the popup may have been closed while macOS asked
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
                // Servers on this Mac (LM Studio, llama.cpp…) usually have no key.
                guard !apiKey.isEmpty || Endpoint.isLoopback(baseURL) else {
                    continuation.finish(throwing: TranslationError.notConfigured(tr("Missing API key. Add it in Settings → LLMs.")))
                    return
                }
                guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continuation.finish(throwing: TranslationError.notConfigured(tr("Missing model name. Add it in Settings → LLMs.")))
                    return
                }

                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

                var body: [String: Any] = [
                    "model": model,
                    "stream": true,
                    "messages": [
                        ["role": "system", "content": TranslationPrompt.system(target: request.target, source: request.source, style: request.style,
                                                                                    prompt: request.prompt, boundary: request.boundary,
                                                                                    isRetry: request.isRetry, symbolRule: request.symbolRule, formatRules: request.formatRules)],
                        ["role": "user", "content": TranslationPrompt.user(request.text, target: request.target, boundary: request.boundary)]
                    ]
                ]
                if let temperature = self.temperature { body["temperature"] = temperature }

                do {
                    if onUsage != nil { body["stream_options"] = ["include_usage": true] }
                    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
                    var (bytes, response) = try await URLSession.shared.bytes(for: req)
                    if let status = (response as? HTTPURLResponse)?.statusCode, [400, 422].contains(status), onUsage != nil {
                        // A server that doesn't know this option still has to translate.
                        body["stream_options"] = nil
                        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
                        (bytes, response) = try await URLSession.shared.bytes(for: req)
                    }
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        var responseBody = ""
                        for try await line in bytes.lines {
                            responseBody += line
                            if responseBody.count >= 16_384 { break }
                        }
                        let message = Endpoint.message(status: http.statusCode, detail: providerError(from: responseBody))
                        continuation.finish(throwing: TranslationError.network(message))
                        return
                    }
                    var isComplete = false, isCut = false
                    var usage: TokenUsage?
                    defer { onUsage?(usage) }   // stopped requests are billed too
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let chunk = OpenAISSEDecoder.chunk(from: line) else { continue }
                        usage = chunk.usage ?? usage
                        if let error = chunk.error { throw TranslationError.network(error) }
                        if let content = chunk.content { continuation.yield(content) }
                        if chunk.finishReason == "length" { isCut = true }
                        if chunk.finishReason != nil || chunk.isDone { isComplete = true }
                        if chunk.isDone { break }
                    }
                    if isCut {
                        throw TranslationError.network(tr("The model reached its length limit before finishing. Select less text or use another model."))
                    }
                    // Without an end marker the text may stop in the middle.
                    guard isComplete || Task.isCancelled else { throw TranslationError.network(Endpoint.interrupted) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: TranslationError.network(Endpoint.message(for: error, url: url)))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The message inside an error reply, whichever shape the server uses.
func providerError(from body: String) -> String? {
    guard let data = body.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("<") ? nil : String(trimmed.prefix(500))
    }
    // Gemini wraps its error in an array.
    guard let object = json as? [String: Any] ?? (json as? [[String: Any]])?.first else { return nil }
    return (object["error"] as? [String: Any])?["message"] as? String ?? object["error"] as? String ?? object["message"] as? String
}

extension String {
    var trimmingTrailingSlash: String {
        var s = self
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
