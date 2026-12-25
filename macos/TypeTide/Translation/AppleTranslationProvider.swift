//
//  AppleTranslationProvider.swift
//  TypeTide
//
//  On-device translation through Apple's Translation framework.
//  It is not an LLM: it takes no prompt and only supports faithful translation.
//

import Foundation
import Translation

enum AppleTranslation {
    static func locale(for language: Language) -> Locale.Language {
        // The app has one Chinese entry; its prompts and UI mean Simplified.
        Locale.Language(identifier: language == .chinese ? "zh-Hans" : language.rawValue)
    }

    static func status(from source: Language, to target: Language) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: locale(for: source), to: locale(for: target))
    }

    /// Why a pair can't be translated right now; nil when it is ready.
    static func problem(_ status: LanguageAvailability.Status, from source: Language, to target: Language) -> String? {
        let pair = "\(source.promptName) → \(target.promptName)"
        switch status {
        case .installed:
            return nil
        case .supported:
            return "The Apple language pack for \(pair) isn't downloaded yet. Download it in Settings → Backend, then try again."
        case .unsupported:
            return "Apple Translation doesn't support \(pair). Choose another language, or use Ollama or an API backend."
        @unknown default:
            return "Apple Translation isn't available for \(pair)."
        }
    }
}

struct AppleTranslationProvider: TranslationProvider {
    let id = "apple"
    var usesPrompt: Bool { false }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await translate([request])[0])
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Each request is one sentence, paragraph or cell: Apple adds blank lines of its own to longer text.
    func translate(_ requests: [TranslationRequest]) async throws -> [String] {
        guard let first = requests.first else { return [] }
        guard first.style == .faithful else {
            throw TranslationError.notConfigured("Apple Translation supports the Faithful style only. Choose Faithful in Behavior settings, or use Ollama or an API backend for other styles.")
        }
        guard let source = first.source ?? Language.detect(in: requests.map(\.text).joined(separator: "\n")) else {
            throw TranslationError.notConfigured("Couldn't detect the source language. Choose a fixed translation direction in Language settings.")
        }
        guard source != first.target else {
            throw TranslationError.notConfigured("The text is already in \(source.promptName). Choose another target language.")
        }
        let status = await AppleTranslation.status(from: source, to: first.target)
        if let problem = AppleTranslation.problem(status, from: source, to: first.target) {
            throw TranslationError.notConfigured(problem)
        }
        let session = TranslationSession(installedSource: AppleTranslation.locale(for: source),
                                         target: AppleTranslation.locale(for: first.target))
        do {
            let responses = try await session.translations(from: requests.enumerated().map {
                .init(sourceText: $1.text, clientIdentifier: String($0))
            })
            try Task.checkCancellation()
            var results = requests.map(\.text)
            for response in responses {
                if let index = response.clientIdentifier.flatMap({ Int($0) }) { results[index] = response.targetText }
            }
            return results
        } catch {
            try Task.checkCancellation()
            throw TranslationError.network(error.localizedDescription)
        }
    }
}
