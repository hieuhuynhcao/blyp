//
//  BackendHealthChecker.swift
//  TypeTide
//

import Foundation

struct BackendHealthResult: Equatable {
    enum Status: Equatable {
        case success
        case failure
    }

    let status: Status
    let message: String
    let firstTokenMilliseconds: Int?
    let totalMilliseconds: Int

    var isSuccess: Bool { status == .success }
}

@MainActor
enum BackendHealthChecker {
    /// Tests the default LLM, or the given one.
    static func check(_ provider: TranslationProvider? = nil) async -> BackendHealthResult {
        let provider = provider ?? TranslationService.shared.provider()
        let start = ContinuousClock.now
        var firstToken: ContinuousClock.Instant?
        do {
            // Fixed synthetic text: health checks never use clipboard or selected content.
            for try await event in TranslationService.shared.stream(
                text: "This is a connection test.",
                from: .english,
                to: LanguageConfig.sourceLanguage == .english
                    ? LanguageConfig.targetLanguage : LanguageConfig.sourceLanguage,
                style: .faithful,
                useCache: false,
                using: provider   // no cache: a saved result would hide a wrong key or a stopped server
            ) {
                if case .delta(let delta) = event, !delta.isEmpty, firstToken == nil { firstToken = .now }
            }
            let total = start.duration(to: .now).milliseconds
            let first = firstToken.map { start.duration(to: $0).milliseconds }
            let result = BackendHealthResult(
                status: .success,
                message: tr("Connected and translated successfully."),
                firstTokenMilliseconds: first,
                totalMilliseconds: total
            )
            record(result, provider)
            return result
        } catch {
            let result = BackendHealthResult(
                status: .failure,
                message: (error as? TranslationError)?.errorDescription ?? error.localizedDescription,
                firstTokenMilliseconds: firstToken.map { start.duration(to: $0).milliseconds },
                totalMilliseconds: start.duration(to: .now).milliseconds
            )
            record(result, provider)
            return result
        }
    }

    private static func record(_ result: BackendHealthResult, _ provider: TranslationProvider) {
        let event = DiagnosticEvent(
            name: .backendHealthCheck,
            outcome: result.isSuccess ? "success" : "failure",
            backend: provider.id,
            errorCategory: result.isSuccess ? nil : "backend",
            firstTokenMilliseconds: result.firstTokenMilliseconds,
            totalMilliseconds: result.totalMilliseconds
        )
        Task { await LocalDiagnostics.shared.record(event) }
    }
}
