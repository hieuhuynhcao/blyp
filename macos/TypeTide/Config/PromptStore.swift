import Combine
import Foundation

/// How to translate, written by the user. It never replaces the fixed rules in `TranslationPrompt`.
nonisolated struct PromptTemplate: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var instructions: String
    /// The reply has something after the translation, such as a word list. Without this, extra
    /// text counts as a structure error when formatting is kept.
    var addsNotes = false

    init(id: String, name: String, instructions: String, addsNotes: Bool = false) {
        (self.id, self.name, self.instructions, self.addsNotes) = (id, name, instructions, addsNotes)
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        instructions = try values.decode(String.self, forKey: .instructions)
        // Prompts saved before this setting existed.
        addsNotes = try values.decodeIfPresent(Bool.self, forKey: .addsNotes) ?? (id == "learning")
    }

    var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }

    static let general = PromptTemplate(id: "general", name: "Dịch thông thường", instructions: """
        Write natural, fluent {{target_lang}} that a native speaker would write. Keep names, numbers and units accurate.
        """)
    static let technical = PromptTemplate(id: "technical", name: "Kỹ thuật/BI", instructions: """
        This is technical text about software, data or business intelligence. Translate it into clear {{target_lang}}.
        Keep these in the original language, exactly as written: technical terms (such as DirectQuery, Import, Dual, composite model, storage mode, slicer, measure, cache, join), product names, table names, column names, file names, and code.
        """)
    static let learning = PromptTemplate(id: "learning", name: "Học tiếng Anh", instructions: """
        First write the complete translation in {{target_lang}}.
        Then leave one empty line and add a short list of up to 8 difficult English words or phrases from the English side, one per line, as: - word: short meaning in the other language of the pair {{source_lang}} / {{target_lang}}.
        """, addsNotes: true)
    static let builtIns = [general, technical, learning]
}

@MainActor
final class PromptStore: ObservableObject {
    static let shared = PromptStore()

    private enum Keys {
        static let templates = "promptTemplates"
        static let popupPrompt = "popupPromptID"
        static let rewritePrompt = "rewritePromptID"
    }

    private let defaults: UserDefaults
    @Published private(set) var templates: [PromptTemplate]
    /// Preselected when the popup opens.
    @Published var popupPromptID: String { didSet { defaults.set(popupPromptID, forKey: Keys.popupPrompt) } }
    /// Used for text that is pasted back, so a prompt that adds notes isn't pasted by accident.
    @Published var rewritePromptID: String { didSet { defaults.set(rewritePromptID, forKey: Keys.rewritePrompt) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Keys.templates)
            .flatMap { try? JSONDecoder().decode([PromptTemplate].self, from: $0) } ?? []
        templates = stored.isEmpty ? PromptTemplate.builtIns : stored
        popupPromptID = defaults.string(forKey: Keys.popupPrompt) ?? PromptTemplate.general.id
        rewritePromptID = defaults.string(forKey: Keys.rewritePrompt) ?? PromptTemplate.general.id
    }

    var popupPrompt: PromptTemplate { template(popupPromptID) }
    var rewritePrompt: PromptTemplate { template(rewritePromptID) }

    private func template(_ id: String) -> PromptTemplate {
        templates.first { $0.id == id } ?? templates[0]
    }

    /// Adds the template, or replaces the one with the same id.
    func save(_ template: PromptTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        persist()
    }

    func duplicate(_ template: PromptTemplate) {
        guard let index = templates.firstIndex(where: { $0.id == template.id }) else { return }
        templates.insert(.init(id: UUID().uuidString, name: "\(template.name) (copy)",
                               instructions: template.instructions, addsNotes: template.addsNotes), at: index + 1)
        persist()
    }

    func delete(_ template: PromptTemplate) {
        guard templates.count > 1 else { return }
        templates.removeAll { $0.id == template.id }
        if popupPromptID == template.id { popupPromptID = templates[0].id }
        if rewritePromptID == template.id { rewritePromptID = templates[0].id }
        persist()
    }

    /// Bring back the three originals with their original text; the user's own prompts stay.
    func restoreBuiltIns() {
        templates = PromptTemplate.builtIns + templates.filter { !$0.isBuiltIn }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(templates), forKey: Keys.templates)
    }
}
