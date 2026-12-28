import AppKit

/// Puts words back together that a page broke at the end of a line.
nonisolated struct Hyphenation {
    static let softHyphen: Character = "\u{AD}"

    /// The dictionary accepts these as words, but at a line break they are parts of one.
    private static let affixes: Set<String> = ["al", "com", "con", "de", "dis", "en", "ex", "im", "inter", "mis", "per", "pro", "sub", "trans", "un",
                                               "dom", "er", "ers", "ing", "ings", "ment", "ments"]

    private let words: Set<String>
    private let isWord: (String) -> Bool

    /// `source` is the whole selection: a word it writes elsewhere settles how it is spelled.
    init(source: [TextLine], isWord: @escaping (String) -> Bool) {
        words = Set(source.flatMap { $0.text.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init) })
        self.isWord = isWord
    }

    /// `line` ends with "-". The hyphen only goes when the word without it surely exists; "well-" + "known" keeps it.
    func join(_ line: String, _ next: String) -> String {
        let kept = line + next
        let start = line.dropLast().split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        let first = String(start.reversed().prefix { $0.isLetter || $0 == "-" }.reversed())
        let second = String(next.prefix(while: \.isLetter))
        guard first.count > 1, second.count > 1, !first.contains("-"), second.first?.isLowercase == true else { return kept }
        let whole = first + second
        if words.contains("\(first)-\(second)".lowercased()) { return kept }
        // "long" + "term": both halves are words, so the hyphen may well be real even though "longterm" exists.
        guard words.contains(whole.lowercased()) || (isWord(whole) && !(standsAlone(first) && standsAlone(second))) else { return kept }
        return line.dropLast() + next
    }

    private func standsAlone(_ part: String) -> Bool { !Self.affixes.contains(part.lowercased()) && isWord(part) }

    /// The spelling dictionary of macOS; false for a language it doesn't have.
    @MainActor
    static func isInDictionary(_ word: String, language: Language) -> Bool {
        let checker = NSSpellChecker.shared
        guard let code = checker.availableLanguages.first(where: { $0 == language.rawValue || $0.hasPrefix(language.rawValue + "_") }) else { return false }
        return checker.checkSpelling(of: word, startingAt: 0, language: code, wrap: false,
                                     inSpellDocumentWithTag: 0, wordCount: nil).length == 0
    }
}
