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
    let model: String
    let temperature: Double?
    var cacheIdentity: String {
        [id, baseURL.trimmingTrailingSlash, model, temperature.map { "\($0)" } ?? "default"].joined(separator: "\u{1F}")
    }

    init(baseURL: String, apiKey: String, model: String, temperature: Double? = 0.3) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.temperature = temperature
    }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        let baseURL = self.baseURL
        let apiKey = self.apiKey
        let model = self.model
        return AsyncThrowingStream { continuation in
            let task = Task {
                let url: URL
                do { url = try Endpoint.url(baseURL, path: "/chat/completions") } catch {
                    continuation.finish(throwing: error)
                    return
                }
                // Servers on this Mac (LM Studio, llama.cpp…) usually have no key.
                guard !apiKey.isEmpty || Endpoint.isLoopback(baseURL) else {
                    continuation.finish(throwing: TranslationError.notConfigured("Missing API key. Add it in Settings → LLMs."))
                    return
                }
                guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continuation.finish(throwing: TranslationError.notConfigured("Missing model name. Add it in Settings → LLMs."))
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
                                                                                    isRetry: request.isRetry, formatRules: request.formatRules)],
                        ["role": "user", "content": TranslationPrompt.user(request.text, target: request.target, boundary: request.boundary)]
                    ]
                ]
                if let temperature = self.temperature { body["temperature"] = temperature }
                req.httpBody = try? JSONSerialization.data(withJSONObject: body)

                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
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
                    var isComplete = false
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let chunk = OpenAISSEDecoder.chunk(from: line) else { continue }
                        if let error = chunk.error { throw TranslationError.network(error) }
                        if let content = chunk.content { continuation.yield(content) }
                        if chunk.finishReason == "length" {
                            throw TranslationError.network("The model reached its length limit before finishing. Select less text or use another model.")
                        }
                        if chunk.finishReason != nil || chunk.isDone { isComplete = true }
                        if chunk.isDone { break }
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
