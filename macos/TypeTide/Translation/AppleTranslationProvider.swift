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

    static var translator: AppleTranslator {
        if #available(macOS 26, *), !Compatibility.forcesMacOS15 { return DirectTranslator() }
        return WindowTranslator()
    }

    static var timedOut: String { tr("Apple Translation didn't answer in time. Try again.") }

    /// Why a pair can't be translated right now; nil when it is ready.
    static func problem(_ status: LanguageAvailability.Status, from source: Language, to target: Language) -> String? {
        let pair = "\(tr(source.promptName)) → \(tr(target.promptName))"
        switch status {
        case .installed:
            return nil
        case .supported:
            return tr("The Apple language pack for %@ isn't downloaded yet. Download it in Settings → LLMs, then try again.", pair)
        case .unsupported:
            return tr("Apple Translation doesn't support %@. Choose another language, or use Ollama or an API backend.", pair)
        @unknown default:
            return tr("Apple Translation isn't available for %@.", pair)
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
            throw TranslationError.notConfigured(tr("Apple Translation supports the Faithful style only. Choose Faithful in Behavior settings, or use Ollama or an API backend for other styles."))
        }
        let text = requests.map(\.text).joined(separator: "\n")
        guard var source = first.source ?? Language.detect(in: text) else {
            throw TranslationError.notConfigured(tr("Couldn't detect the source language. Choose a fixed translation direction in Language settings."))
        }
        if source == first.target {
            // Mixed text is often detected as the target language because of a few words.
            guard let other = source.mainOtherLanguage(in: text) else {
                throw TranslationError.notConfigured(tr("The text is already in %@. Choose another target language.", tr(source.promptName)))
            }
            source = other
        }
        let status = await AppleTranslation.status(from: source, to: first.target)
        if let problem = AppleTranslation.problem(status, from: source, to: first.target) {
            throw TranslationError.notConfigured(problem)
        }
        do {
            var results = requests.map(\.text)
            // Pieces already in the target language stay word for word: Apple would rephrase them.
            var pending = results.indices.filter { source.share(of: results[$0], versus: first.target) > 0 }
            if pending.isEmpty { pending = Array(results.indices) }
            let translated = try await AppleTranslation.translator.translate(pending.map { results[$0] },
                                                                             from: AppleTranslation.locale(for: source),
                                                                             to: AppleTranslation.locale(for: first.target))
            try Task.checkCancellation()
            for (index, text) in zip(pending, translated) { results[index] = text }
            return results
        } catch let error as TranslationError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw TranslationError.network(error.localizedDescription)
        }
    }
}
