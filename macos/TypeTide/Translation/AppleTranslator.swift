import AppKit
import SwiftUI
import Translation

/// Translates texts with Apple's framework, one result for each, in order.
protocol AppleTranslator {
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String]
}

/// macOS 26 can create a session directly.
@available(macOS 26, *)
struct DirectTranslator: AppleTranslator {
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        try await TranslationSession(installedSource: source, target: target).results(for: texts)
    }
}

/// macOS 15 only hands out a session inside a view's `translationTask`, so each request gets a hidden window of its own.
/// A new view always runs its task, also for the same pair of languages twice in a row.
struct WindowTranslator: AppleTranslator {
    typealias Work = (_ translate: ([String]) async throws -> [String]) async -> Void
    /// Shows a view that calls `work` with a session; returns what removes it.
    typealias Host = (_ source: Locale.Language, _ target: Locale.Language, _ work: @escaping Work) -> () -> Void

    var host: Host = { HiddenTranslationWindow.open(from: $0, to: $1, work: $2) }
    /// Until macOS hands out the session, then until it answers: 5,000 characters take 25 s on a fast Mac.
    var startTimeout = Duration.seconds(10)
    var answerTimeout = Duration.seconds(180)

    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        let run = Run()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                run.continuation = continuation
                run.limit(to: startTimeout)
                run.close = host(source, target) { translate in
                    guard run.continuation != nil, !run.usesSession else { return }
                    run.usesSession = true
                    run.limit(to: answerTimeout)
                    let result: Result<[String], Error>
                    do { result = .success(try await translate(texts)) } catch { result = .failure(error) }
                    run.usesSession = false
                    run.finish(result)
                }
            }
        } onCancel: {
            Task { @MainActor in run.finish(.failure(CancellationError())) }
        }
    }

    /// Answers the request once. The window outlives that while Apple is still working:
    /// a session must not be used after its view is gone.
    private final class Run {
        var continuation: CheckedContinuation<[String], Error>?
        var close: (() -> Void)?
        var usesSession = false
        private var timer: Task<Void, Never>?

        func limit(to timeout: Duration) {
            timer?.cancel()
            timer = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(TranslationError.network(AppleTranslation.timedOut)))
            }
        }

        func finish(_ result: Result<[String], Error>) {
            timer?.cancel()
            continuation?.resume(with: result)
            continuation = nil
            guard !usesSession else { return }
            close?()
            close = nil
        }
    }
}

/// An empty, transparent panel that can't be clicked, never takes the focus and stays out of
/// the Dock, Mission Control and the Window menu.
final class HiddenTranslationWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func open(from source: Locale.Language, to target: Locale.Language, alpha: CGFloat = 0,
                     work: @escaping WindowTranslator.Work) -> () -> Void {
        let corner = NSScreen.main?.visibleFrame.origin ?? .zero
        let window = HiddenTranslationWindow(contentRect: NSRect(origin: corner, size: NSSize(width: 1, height: 1)),
                                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = alpha
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.canHide = false   // ⌥D still works after ⌘H
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.setAccessibilityElement(false)
        window.contentView = NSHostingView(rootView: Color.clear.translationTask(.init(source: source, target: target)) { session in
            await work { try await session.results(for: $0) }
        })
        window.orderFrontRegardless()
        return {
            window.orderOut(nil)
            window.contentView = nil
        }
    }
}

private extension TranslationSession {
    func results(for texts: [String]) async throws -> [String] {
        var results = texts
        let requests = texts.enumerated().map { Request(sourceText: $1, clientIdentifier: String($0)) }
        for response in try await translations(from: requests) {
            if let index = response.clientIdentifier.flatMap({ Int($0) }) { results[index] = response.targetText }
        }
        return results
    }
}
