import Combine

/// What opens by itself when the app starts.
enum LaunchScreen {
    case none
    /// The full introduction, which includes the permission.
    case guide
    /// Only the permission: it can disappear after an update.
    case permission

    static func atLaunch(hasSeenGuide: Bool, hasPermission: Bool) -> LaunchScreen {
        guard hasSeenGuide else { return .guide }
        return hasPermission ? .none : .permission
    }
}

/// Where the Settings window is. Shared, so a shortcut or the menu can lead an open window to the permission screen.
@MainActor
final class SettingsRoute: ObservableObject {
    static let shared = SettingsRoute()

    @Published var selection = PreferencesSection.general
    /// The guide, opened again from General.
    @Published var showsGuide = false
    @Published var guidePage = 0
    @Published var showsPermission = false

    /// Someone still in the guide goes to its own permission step.
    func goToPermission() {
        selection = .general
        showsGuide = false
        guidePage = 1
        showsPermission = true
    }

    func reset() {
        selection = .general
        showsGuide = false
        guidePage = 0
        showsPermission = false
    }
}
