import AppKit

/// Light or dark for everything Blyp shows.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, system

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light: tr("Light")
        case .dark: tr("Dark")
        case .system: tr("Match System")
        }
    }

    static func applyChoice() { AppSettings.appAppearance.apply() }

    /// The only place that sets an appearance. Windows and dialogs inherit it, and the menu bar icon follows the bar.
    func apply() {
        NSApp.appearance = switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .system: nil
        }
        // Below the menu bar a menu follows the bar, not the app. Too late once it opens.
        (NSApp.delegate as? AppDelegate)?.statusMenu.appearance = NSApp.appearance
    }
}
