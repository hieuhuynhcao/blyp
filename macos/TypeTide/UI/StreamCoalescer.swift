import Foundation

/// Merges streamed deltas so the UI updates at most about 25 times a second.
/// The first delta is delivered immediately; nothing runs once the stream is quiet.
@MainActor
final class StreamCoalescer {
    private let interval: Duration
    private let emit: (String) -> Void
    private var pending = ""
    private var task: Task<Void, Never>?

    init(interval: Duration = .milliseconds(40), emit: @escaping (String) -> Void) {
        self.interval = interval
        self.emit = emit
    }

    func add(_ delta: String) {
        pending += delta
        if task == nil { flush() }
    }

    /// Deliver whatever is left, synchronously.
    func finish() {
        task?.cancel()
        task = nil
        if !pending.isEmpty { emit(pending) }
        pending = ""
    }

    func cancel() {
        task?.cancel()
        task = nil
        pending = ""
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        emit(pending)
        pending = ""
        task = Task { [weak self, interval] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.flush()
        }
    }
}
