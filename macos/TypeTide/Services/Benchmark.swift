#if BENCHMARK
import AppKit
import SwiftUI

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

            // One second of settling, then 10 s of text arriving 50 times a second.
            let model = show()
            try? await Task.sleep(for: .seconds(1))
            let output = StreamCoalescer { model.appendTranslation($0) }
            let before = cpuSeconds()
            for index in 0..<500 {
                output.add(index % 12 == 11 ? "dịch.\n" : "chữ dịch ")
                try? await Task.sleep(for: .milliseconds(20))
            }
            output.finish()
            mark(String(format: "stream cpu=%.2fs per 10s", cpuSeconds() - before))
            model.finishTranslation()
            PopupController.shared.close()

            // The real Settings content, off screen so it doesn't take the focus.
            weak var last: NSWindow?
            for cycle in 1...10 {
                autoreleasepool {
                    let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 860, height: 640),
                                          styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.contentViewController = NSHostingController(rootView: SettingsView())
                    window.orderFrontRegardless()
                    last = window
                }
                try? await Task.sleep(for: .milliseconds(700))
                last?.close()
                try? await Task.sleep(for: .milliseconds(300))
                if cycle == 1 || cycle == 10 {
                    mark("settings\(cycle) released=\(last == nil)")
                    try? await Task.sleep(for: .seconds(4))
                }
            }
            mark("done")
            try? await Task.sleep(for: .seconds(600))   // stays for `leaks`
        }
    }

    /// Milliseconds from the request until the panel's first frame is committed.
    private static func open() -> Double {
        let start = ContinuousClock.now
        let model = show()
        model.appendTranslation(String(repeating: "Con cáo nâu nhanh nhẹn nhảy qua con chó lười. ", count: 6))
        model.finishTranslation()
        for window in NSApp.windows where window is NSPanel && window.isVisible { window.displayIfNeeded() }
        CATransaction.flush()
        let parts = start.duration(to: .now).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    private static func show() -> TranslationPopupModel {
        PopupController.shared.show(
            original: "The quick brown fox jumps over the lazy dog.", target: .vietnamese,
            anchor: NSRect(x: 600, y: 600, width: 200, height: 20), onReplace: {},
            dismissOnInteraction: false)
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
    }
}
#endif
