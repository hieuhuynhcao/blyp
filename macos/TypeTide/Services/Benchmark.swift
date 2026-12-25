#if BENCHMARK
import AppKit

/// Measurement build only (SWIFT_ACTIVE_COMPILATION_CONDITIONS=BENCHMARK); never in the shipped app.
/// Writes one marker per phase so scripts/measure.sh knows when to sample the process.
@MainActor
enum Benchmark {
    static func run() {
        guard let path = ProcessInfo.processInfo.environment["BENCHMARK_LOG"] else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        let log = FileHandle(forWritingAtPath: path)!
        func mark(_ line: String) { log.write(Data((line + "\n").utf8)) }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            mark("idle")
            try? await Task.sleep(for: .seconds(5))

            var times = [open()]
            mark("popup")
            try? await Task.sleep(for: .seconds(5))
            PopupController.shared.close()

            for cycle in 2...51 {
                times.append(open())
                try? await Task.sleep(for: .milliseconds(100))
                PopupController.shared.close()
                try? await Task.sleep(for: .milliseconds(50))
                if cycle == 11 || cycle == 51 {
                    try? await Task.sleep(for: .seconds(2))
                    mark("cycles\(cycle - 1)")
                    try? await Task.sleep(for: .seconds(4))
                }
            }
            let sorted = times.dropFirst().sorted()
            mark(String(format: "open first=%.1fms median=%.1fms max=%.1fms",
                        times[0], sorted[sorted.count / 2], sorted.last!))
            mark("done")
        }
    }

    /// Milliseconds from the request until the panel's first frame is committed.
    private static func open() -> Double {
        let start = ContinuousClock.now
        let model = PopupController.shared.show(
            original: "The quick brown fox jumps over the lazy dog.", target: .vietnamese,
            anchor: NSRect(x: 600, y: 600, width: 200, height: 20), onReplace: {},
            dismissOnInteraction: false)
        model.appendTranslation(String(repeating: "Con cáo nâu nhanh nhẹn nhảy qua con chó lười. ", count: 6))
        model.finishTranslation()
        model.finishTide()
        for window in NSApp.windows where window is NSPanel && window.isVisible { window.displayIfNeeded() }
        CATransaction.flush()
        let parts = start.duration(to: .now).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}
#endif
