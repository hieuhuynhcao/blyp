import Foundation

/// Blyp runs on macOS 15. What needs macOS 26 is used only there: `if #available(macOS 26, *), !Compatibility.forcesMacOS15`.
enum Compatibility {
#if DEBUG
    /// `Blyp --macos15` takes the macOS 15 paths on a newer macOS.
    static var forcesMacOS15 = ProcessInfo.processInfo.arguments.contains("--macos15")
#else
    static let forcesMacOS15 = false
#endif

    static var hasLiquidGlass: Bool {
        if #available(macOS 26, *) { return !forcesMacOS15 }
        return false
    }
}
