#if DEBUG
import AppKit

/// Development only: `--probe-session [alpha]` opens the hidden window (English → Vietnamese) and prints whether
/// macOS hands out a session within 10 seconds. It never translates or downloads. Exits with 0 if it does, 3 if not.
enum SessionProbe {
    static func runIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--probe-session") else { return }
        let alpha = arguments.dropFirst(index + 1).first.flatMap(Double.init) ?? 0
        Task {
            let pack = await AppleTranslation.status(from: .english, to: .vietnamese)
            let system = ProcessInfo.processInfo.operatingSystemVersionString
            func finish(_ result: String, _ code: Int32) {
                print("PROBE \(system), alpha \(alpha), language pack \(pack): \(result)")
                exit(code)
            }
            let start = ContinuousClock.now
            _ = HiddenTranslationWindow.open(from: AppleTranslation.locale(for: .english), to: AppleTranslation.locale(for: .vietnamese),
                                             alpha: alpha) { _ in
                finish("session received after \(ContinuousClock.now - start)", 0)
            }
            try? await Task.sleep(for: .seconds(10))
            finish("NO session in 10 seconds", 3)
        }
    }
}
#endif
