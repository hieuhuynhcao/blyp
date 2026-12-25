import Foundation

/// The language of Blyp's own interface, separate from the languages it translates between.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable {
    case vietnamese = "vi"
    case english = "en"

    static let key = "appLanguage"
    var id: String { rawValue }
    var name: String { self == .vietnamese ? "Tiếng Việt" : "English" }

#if DEBUG
    /// For tests, so they never touch the user's own setting.
    nonisolated(unsafe) static var override: AppLanguage?
#endif

    static var current: AppLanguage {
#if DEBUG
        if let override { return override }
#endif
        return AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .vietnamese
    }

    var locale: Locale { Locale(identifier: self == .vietnamese ? "vi_VN" : "en_US") }

    /// System parts such as the save panel follow this, from the next launch on.
    static func applyToSystemPanels() {
        UserDefaults.standard.set([current.rawValue], forKey: "AppleLanguages")
    }
}

/// Text for the interface. The English text is the key; "%@" marks the values, in order.
nonisolated func tr(_ english: String, _ values: String...) -> String {
    let format = AppLanguage.current == .vietnamese ? Vietnamese.strings[english] ?? english : english
    return values.isEmpty ? format : String(format: format, arguments: values)
}
