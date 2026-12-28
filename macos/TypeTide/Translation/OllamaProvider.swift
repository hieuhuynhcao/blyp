//
//  OllamaProvider.swift
//  TypeTide
//
//  本地 Ollama 后端。
//

import Foundation

struct OllamaProvider: TranslationProvider {
    let id = "ollama"
    let baseURL: String
    let model: String
    let temperature: Double?
    let onUsage: ((TokenUsage?) -> Void)?
    var cacheIdentity: String {
        [id, baseURL.trimmingTrailingSlash, model, temperature.map { "\($0)" } ?? "default"].joined(separator: "\u{1F}")
    }

    init(baseURL: String = OllamaConfig.baseURL, model: String, temperature: Double? = 0.3,
         onUsage: ((TokenUsage?) -> Void)? = nil) {
        self.baseURL = baseURL
        self.model = model
        self.temperature = temperature
        self.onUsage = onUsage
    }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        let model = self.model
        let temperature = self.temperature
        return AsyncThrowingStream { continuation in
            let task = Task {
                guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continuation.finish(throwing: TranslationError.notConfigured(tr("Missing Ollama model. Choose one in Settings → LLMs.")))
                    return
                }
                let url: URL
                do { url = try Endpoint.url(baseURL, path: "/api/generate") } catch {
                    continuation.finish(throwing: error)
                    return
                }
                let prompt = TranslationPrompt.plain(request.text, target: request.target, source: request.source, style: request.style,
                                                     prompt: request.prompt, boundary: request.boundary, isRetry: request.isRetry, symbolRule: request.symbolRule, formatRules: request.formatRules)
                do {
                    do {
                        try await performOllamaRequest(
                            url: url, model: model, prompt: prompt, temperature: temperature, disableThinking: true,
                            continuation: continuation, onUsage: onUsage)
                    } catch let error as OllamaHTTPError where error.statusCode == 400 && !Task.isCancelled {
                        // 老版本 Ollama 不认识 think 字段；与 Windows 一致，去掉后兼容重试。
                        try await performOllamaRequest(
                            url: url, model: model, prompt: prompt, temperature: temperature, disableThinking: false,
                            continuation: continuation, onUsage: onUsage)
                    }
                    continuation.finish()
                } catch {
                    let message: String
                    if let httpError = error as? OllamaHTTPError {
                        message = Endpoint.message(status: httpError.statusCode, detail: providerError(from: httpError.body))
                    } else {
                        message = Endpoint.message(for: error, url: url)
                    }
                    continuation.finish(throwing: TranslationError.network(message))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private struct OllamaHTTPError: Error {
    let statusCode: Int
    let body: String
}

private func performOllamaRequest(
    url: URL,
    model: String,
    prompt: String,
    temperature: Double?,
    disableThinking: Bool,
    continuation: AsyncThrowingStream<String, Error>.Continuation,
    onUsage: ((TokenUsage?) -> Void)?
) async throws {
    var options: [String: Any] = ["top_p": OllamaConfig.topP, "top_k": OllamaConfig.topK]
    if let temperature { options["temperature"] = temperature }
    var body: [String: Any] = [
        "model": model,
        "prompt": prompt,
        "stream": true,
        "keep_alive": "10m",
        "options": options
    ]
    if disableThinking { body["think"] = false }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (bytes, response) = try await URLSession.shared.bytes(for: request)
    guard let http = response as? HTTPURLResponse else {
        throw TranslationError.network(tr("Invalid response from Ollama"))
    }
    guard (200...299).contains(http.statusCode) else {
        var responseBody = ""
        for try await line in bytes.lines {
            responseBody += line
            if responseBody.count >= 16_384 { break }
        }
        throw OllamaHTTPError(statusCode: http.statusCode, body: responseBody)
    }

    var usage: TokenUsage?
    defer { onUsage?(usage) }
    for try await line in bytes.lines {
        if Task.isCancelled { return }
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        if let error = json["error"] as? String { throw TranslationError.network(error) }
        if let delta = json["response"] as? String, !delta.isEmpty {
            continuation.yield(delta)
        }
        if json["done"] as? Bool == true {
            if let input = json["prompt_eval_count"] as? Int { usage = .init(input: input, output: json["eval_count"] as? Int ?? 0) }
            return
        }
    }
    if !Task.isCancelled { throw TranslationError.network(Endpoint.interrupted) }
}
