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

    /// The engine for a profile. There is no fallback to another one: an error is shown instead,
    /// so text meant for this Mac never goes to a cloud.
    func provider(for profile: LLMProfile? = nil) -> TranslationProvider {
#if DEBUG
        if let providerOverride { return providerOverride }
#endif
        let store = LLMProfileStore.shared
        return store.provider(for: profile ?? store.defaultProfile)
    }

    /// 流式翻译。命中缓存时一次性 yield 全文；否则边流边累积，结束后写缓存。
    /// A reply that looks like an answer or is badly cut short is retried once, then flagged and not cached.
    /// With a `document` the events carry Markdown (see `FormattedText`), otherwise plain text.
    /// If a reply loses the source's structure, the text is translated piece by piece and code keeps the structure.
    /// `joinsLines` is for reading only (see `PreparedText`): a text that gets replaced keeps every line.
    func stream(text: String, document: RichDocument? = nil, from: Language?, to: Language, style: RewriteStyle = .faithful,
                prompt: PromptTemplate = .general, joinsLines: Bool = false, useCache: Bool = true,
                using chosenProvider: TranslationProvider? = nil) -> AsyncThrowingStream<TranslationEvent, Error> {
        let provider = chosenProvider ?? provider()
        // Mixed text can be detected as the target language; "from Vietnamese into Vietnamese" would confuse a model.
        let from = from == to ? nil : from
        let language = joinsLines ? from ?? Language.detect(in: text) : nil
        // Prose in a code box is translated only where nothing gets replaced.
        let prepared = document.map { PreparedText(document: joinsLines ? CodeProse.opening($0) : $0) }
            ?? (AppSettings.keepsFormatting ? PreparedText(text: text, joinsLines: joinsLines, isWord: { word in
                language.map { Hyphenation.isInDictionary(word, language: $0) } ?? false
            }) : nil)
        // Only for text that is read, never for text that may be replaced.
        let mayRestoreScripts = joinsLines && provider.restoresScripts && SymbolSource(text) != nil
        let cacheKey = TranslationCache.shared.key(backend: provider.cacheIdentity,
                                                   prompt: provider.usesPrompt ? prompt : nil,
                                                   from: from, to: to, style: style, format: (prepared?.format ?? "plain") + (mayRestoreScripts ? ", scripts" : ""),
                                                   text: prepared?.identity ?? text)
        let characterCount = text.count
        let source = prepared?.request ?? text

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
                var request = TranslationRequest(text: source, source: from, target: to, style: style, prompt: prompt)
                if mayRestoreScripts { request.symbolRule = TranslationPrompt.lostScriptsRule }
                if let prepared {
                    request.formatRules = TranslationPrompt.formatRules(isMarkdown: prepared.isMarkdown,
                                                                        hasPlaceholders: !prepared.placeholders.values.isEmpty,
                                                                        noteTokens: prepared.noteTokens)
                }
                /// The raw reply; what is shown meanwhile has code and links back in place.
                @MainActor func attempt(isRetry: Bool) async throws -> String {
                    var request = request
                    request.isRetry = isRetry
                    request.boundary = TranslationPrompt.makeBoundary()
                    var full = "", restorer = prepared.map { StreamRestorer($0.placeholders) }
                    for try await delta in provider.stream(request) {
                        if firstToken == nil { firstToken = .now }
                        full += delta
                        let shown = restorer?.add(delta) ?? delta
                        if !shown.isEmpty { continuation.yield(.delta(shown)) }
                    }
                    if let rest = restorer?.finish(), !rest.isEmpty { continuation.yield(.delta(rest)) }
                    try Task.checkCancellation()
                    let trimmed = full.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleaned = TranslationPrompt.removingTags(trimmed, boundary: request.boundary)
                    guard !cleaned.isEmpty else { throw TranslationError.empty }
                    if cleaned != trimmed { continuation.yield(.replace(prepared?.placeholders.restore(cleaned) ?? cleaned)) }
                    return cleaned
                }
                @MainActor func isSuspicious(_ output: String) -> Bool {
                    provider.usesPrompt && OutputCheck.looksIncomplete(source: source, output: output)
                }
                do {
                    var result = "", isIncomplete = false
                    if let prepared, prepared.hasLayout, !provider.usesPrompt {
                        result = try await Self.translatePieces(of: prepared, like: request, with: provider) {
                            if firstToken == nil { firstToken = .now }
                            continuation.yield(.replace($0))
                        }.text
                    } else {
                        result = try await attempt(isRetry: false)
                        if isSuspicious(result) {
                            continuation.yield(.reset)
                            result = try await attempt(isRetry: true)
                        }
                        isIncomplete = isSuspicious(result)
                        if let prepared {
                            let shown = prepared.placeholders.restore(result)
                            if isIncomplete {
                                result = shown
                            } else if let accepted = prepared.accept(result, allowsNotes: prompt.addsNotes) {
                                result = accepted
                                if accepted != shown { continuation.yield(.replace(accepted)) }
                            } else {
                                let notes = prompt.addsNotes ? prepared.notes(in: result) : nil
                                // A prompt that adds notes would add them to every piece.
                                if prompt.addsNotes { request.prompt = .general }
                                let pieces = try await Self.translatePieces(of: prepared, like: request, with: provider) {
                                    continuation.yield(.replace($0))
                                }
                                result = pieces.text + (notes.map { "\n\n" + $0 } ?? "")
                                isIncomplete = pieces.isIncomplete
                                if notes != nil { continuation.yield(.replace(result)) }
                            }
                        }
                    }
                    if isIncomplete {
                        continuation.yield(.warning(TranslationError.incompleteMessage))
                    } else {
                        TranslationCache.shared.set(result, for: cacheKey)
                    }
                    continuation.finish()
                    Self.recordTranslation(outcome: isIncomplete ? "incomplete" : "success", provider: provider.id, start: start,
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

    /// Translate every line, block or cell on its own and put the results into the source's layout.
    private static func translatePieces(of prepared: PreparedText, like base: TranslationRequest,
                                        with provider: TranslationProvider,
                                        progress: (String) -> Void) async throws -> (text: String, isIncomplete: Bool) {
        // Without footnote numbers, which must not change a sentence or split it.
        let marked = prepared.units, units = marked.map(prepared.withoutNotes)
        var results = marked, isIncomplete = false
        func translate(_ texts: [String], isRetry: Bool = false) async throws -> [String] {
            try await provider.translate(texts.map { text in
                var request = base
                request.text = text
                request.isRetry = isRetry
                request.boundary = TranslationPrompt.makeBoundary()
                return request
            })
        }
        /// A usable translation of one unit, or nil.
        func check(_ reply: String, for unit: String) -> String? {
            guard let text = prepared.cleaned(reply, for: unit), !text.isEmpty,
                  !provider.usesPrompt || !OutputCheck.looksIncomplete(source: unit, output: text) else { return nil }
            return text
        }

        let pending = units.indices.filter { PreparedText.needsTranslation(units[$0]) }
        // Models get a few pieces at a time so that progress shows; Apple takes them all at once.
        let size = provider.usesPrompt ? 4 : max(pending.count, 1)
        for start in stride(from: 0, to: pending.count, by: size) {
            let batch = Array(pending[start..<min(start + size, pending.count)])
            let replies = try await translate(batch.map { units[$0] })
            for (index, reply) in zip(batch, replies) {
                if let text = check(reply, for: units[index]) { results[index] = text; continue }
                if provider.usesPrompt, let text = check(try await translate([units[index]], isRetry: true)[0], for: units[index]) {
                    results[index] = text
                    continue
                }
                // Translate around the placeholders, so that code and URLs survive whatever the engine does.
                let segments = prepared.segments(units[index])
                let words = segments.indices.filter { !segments[$0].isPlaceholder && PreparedText.needsTranslation(segments[$0].text) }
                var texts = segments.map(\.text)
                for (segment, reply) in zip(words, try await translate(words.map { segments[$0].text })) {
                    let original = segments[segment].text
                    let lead = original.prefix(while: \.isWhitespace), trail = original.reversed().prefix(while: \.isWhitespace)
                    let core = reply.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\s*\n\s*/, with: " ")
                    if !core.isEmpty { texts[segment] = lead + core + String(trail.reversed()) }
                }
                results[index] = texts.joined()
                if provider.usesPrompt, OutputCheck.looksIncomplete(source: units[index], output: results[index]) { isIncomplete = true }
            }
            let noted = batch.filter { marked[$0] != units[$0] }
            if !noted.isEmpty {
                for (index, guide) in zip(noted, try await translate(noted.map { marked[$0] })) {
                    results[index] = prepared.attachingNotes(to: results[index], of: marked[index], guide: guide)
                }
            }
            let done = start + size < pending.count ? pending[start + size] : units.count
            progress(prepared.compose(Array(results.prefix(done))))
        }
        return (prepared.compose(results), isIncomplete)
    }

    /// 一次性翻译（用于改写：需要完整结果再替换）。
    /// Throws `.incomplete` instead of returning a result that would silently replace the user's text.
    func translateFully(text: String, document: RichDocument? = nil, from: Language?, to: Language,
                        style: RewriteStyle = .faithful, prompt: PromptTemplate = .general,
                        joinsLines: Bool = false) async throws -> String {
        var full = ""
        for try await event in stream(text: text, document: document, from: from, to: to, style: style, prompt: prompt,
                                      joinsLines: joinsLines) {
            switch event {
            case .delta(let delta): full += delta
            case .reset: full = ""
            case .replace(let text): full = text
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
