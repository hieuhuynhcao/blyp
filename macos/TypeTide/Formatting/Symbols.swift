import Foundation

/// Letters, signs, subscripts and superscripts that were written in LaTeX.
nonisolated struct SymbolFormula: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        var text: String
        /// -1 for a subscript, 1 for a superscript.
        var script = 0
    }

    var runs: [Run] = []
    /// The formula in plain text: as the source wrote it, or without "$" and braces.
    var plain = ""

    var hasScripts: Bool { runs.contains { $0.script != 0 } }

    /// "Q_N". Brackets stay only where leaving them out would change the meaning: "x^(n+1)".
    var withoutMarkup: String {
        runs.map { run in
            guard run.script != 0 else { return run.text }
            let isSimple = run.text.count == 1 || run.text.allSatisfy { $0.isLetter || $0.isNumber }
            return (run.script < 0 ? "_" : "^") + (isSimple ? run.text : "(\(run.text))")
        }.joined()
    }
}

/// The text a model translated. Nil when it has LaTeX of its own: that stays as it is.
final class SymbolSource {
    private let text: String
    let hasDollar: Bool
    private var forms: [String: String] = [:]
    private var sequences: [String: Bool] = [:]
    /// By `isPartial`.
    fileprivate var lastScan: [Bool: (text: String, pieces: [SymbolScanner.Piece], length: Int)] = [:]
    private lazy var words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    private lazy var folded = Self.folding(text)

    init?(_ text: String) {
        self.text = text
        hasDollar = text.contains("$")
        guard text.contains(where: { "$\\{".contains($0) }) else { return }
        if text.contains(/\$\$|\\[(\[]|[_^]\{|\\[A-Za-z]+\{/) { return nil }
        for match in text.matches(of: /\\([A-Za-z]+)/) where SymbolScanner.isCommand(String(match.1)) { return nil }
        let own = SymbolScanner.scan(text, source: self)
        if own.contains(where: { if case .formula = $0 { true } else { false } }) { return nil }
    }

    /// A longer word is only believed to be part of a formula when the source has it, and no "$" that could be money.
    func has(word: String) -> Bool { !hasDollar && words.contains(word) }

    func plainForm(of formula: SymbolFormula) -> String {
        let fallback = formula.withoutMarkup
        guard formula.runs.first?.script == 0 else { return fallback }
        if let known = forms[fallback] { return known }
        let form = find(formula) ?? fallback
        forms[fallback] = form
        return form
    }

    /// The formula without exponents that are really numbers in a sequence: "x^2" when the source also has "x1".
    /// `before` is the character in front of the formula.
    func withoutFalsePowers(_ runs: [SymbolFormula.Run], before: Character?) -> [SymbolFormula.Run] {
        var result: [SymbolFormula.Run] = []
        for run in runs {
            var run = run
            let base = result.isEmpty ? before : result.last?.script == 0 ? result.last?.text.last : nil
            if run.script > 0, let base, base.isLetter, run.text.allSatisfy(\.isNumber), isInSequence(base, number: run.text) { run.script = 0 }
            if run.script == 0, result.last?.script == 0 { result[result.count - 1].text += run.text } else { result.append(run) }
        }
        return result
    }

    private func isInSequence(_ base: Character, number: String) -> Bool {
        let key = "\(base)\(number)"
        if let known = sequences[key] { return known }
        let letter = NSRegularExpression.escapedPattern(for: Self.folding(String(base)).text)
        // "max1" has no "x" of its own.
        let start = "(?<![\\p{Latin}\\p{Greek}])\(letter)"
        func has(_ pattern: String) -> Bool { folded.text.range(of: pattern, options: .regularExpression) != nil }
        let isWrittenAsPower = has("\(start)\\^\\{?\(number)(?!\\d)")
        let result = !isWrittenAsPower && (has("\(start)_?\\{?(?!\(number)(?!\\d))\\d")
            || has("(?:\\.\\.\\.|…|⋯)[\\s,]*\(letter)_?\\p{Latin}(?!\\p{Latin})"))
        sequences[key] = result
        return result
    }

    private func find(_ formula: SymbolFormula) -> String? {
        var pattern = "", last: Character?
        func isWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        for run in formula.runs {
            let characters = Self.folding(run.text).text.filter { $0 != "^" && $0 != "_" || run.script == 0 }
            if run.script != 0 {
                // "106" isn't another way to write 10^6.
                pattern += (last?.isNumber == true && characters.first?.isNumber == true ? "[_^]" : "[_^]?") + "[{(]?"
            }
            for (index, character) in characters.enumerated() {
                let literal = NSRegularExpression.escapedPattern(for: String(character))
                if character.isWhitespace { pattern += "\\s*" }
                else if isWord(character) { pattern += (run.script != 0 && index > 0 ? "[_^]?" : "") + literal }
                else { pattern += "\\s*\(literal)\\s*" }
                last = character
            }
            if run.script != 0 { pattern += "[})]?" }
        }
        let word = "[\\p{Latin}\\p{Greek}\\p{Nd}]"
        if isWord(formula.runs.first?.text.first) { pattern = "(?<!\(word))" + pattern }
        if isWord(last) { pattern += "(?!\(word))" }
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: folded.text, range: NSRange(location: 0, length: folded.origins.count)),
              match.range.length > 0 else { return nil }
        let start = folded.origins[match.range.location], end = folded.origins[match.range.upperBound - 1]
        return String(text[start...end]).trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\s+/, with: " ")
    }

    /// Makes "𝑄𝑁" and "QN", or "x²" and "x^2", the same. `origins` has the source index of each UTF-16 unit.
    private static func folding(_ text: String) -> (text: String, origins: [String.Index]) {
        var out = "", origins: [String.Index] = []
        for index in text.indices {
            let character = text[index]
            var piece = String(character)
            if !character.isASCII {
                piece = character == "−" ? "-" : piece.precomposedStringWithCompatibilityMapping
                if "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ".contains(character) { piece = "^" + piece }
                if "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₒₓₕₖₗₘₙₚₛₜᵢᵣᵤᵥ".contains(character) { piece = "_" + piece }
            }
            out += piece
            origins += Array(repeating: index, count: piece.utf16.count)
        }
        return (out, origins)
    }
}

/// Finds "$…$" and "\(…\)" with nothing but simple symbols inside. Anything else stays text.
enum SymbolScanner {
    enum Piece: Equatable { case text(String), formula(SymbolFormula) }

    /// `isPartial` is for text that is still arriving: an end that may become a formula is left out.
    static func scan(_ text: String, source: SymbolSource, isPartial: Bool = false) -> [Piece] {
        read(text, source: source, isPartial: isPartial).pieces
    }

    /// The part of an unfinished text that can be shown, still in LaTeX.
    static func settled(_ text: String, source: SymbolSource) -> String {
        guard text.contains("$") || text.contains("\\") else { return text }
        return String(text.prefix(read(text, source: source, isPartial: true).length))
    }

    /// `length` is how many characters of the text the pieces stand for.
    private static func read(_ text: String, source: SymbolSource, isPartial: Bool) -> (pieces: [Piece], length: Int) {
        guard text.contains("$") || text.contains("\\") else { return (text.isEmpty ? [] : [.text(text)], text.count) }
        // Showing and measuring one update asks for the same text several times.
        if let last = source.lastScan[isPartial], last.text == text { return (last.pieces, last.length) }
        let characters = Array(text), protected = protected(text, count: characters.count)
        var pieces: [Piece] = [], buffer = "", index = 0
        scanning: while index < characters.count {
            let character = characters[index]
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            guard !protected[index], character == "$" || character == "\\" else {
                buffer.append(character)
                index += 1
                continue
            }
            if next == nil, isPartial { break }
            var literal = 1
            if character == "$" ? next != nil && next != "$" : next == "(" {
                var parser = FormulaParser(characters: characters, start: index, source: source, isPartial: isPartial)
                switch parser.parse() {
                case .formula(let formula) where !protected[index..<parser.position].contains(true):
                    if !buffer.isEmpty { pieces.append(.text(buffer)) }
                    buffer = ""
                    pieces.append(.formula(formula))
                    index = parser.position
                    continue
                case .incomplete where isPartial: break scanning
                default: break
                }
            } else if character == "$" {
                literal = characters[index...].prefix { $0 == "$" }.count   // "$$…$$" isn't simple
            } else if next != nil {
                literal = 2   // "\$" is a written dollar
            }
            buffer += String(characters[index..<(index + literal)])
            index += literal
        }
        if !buffer.isEmpty { pieces.append(.text(buffer)) }
        source.lastScan[isPartial] = (text, pieces, index)
        return (pieces, index)
    }

    static func isCommand(_ name: String) -> Bool {
        words.contains(name) || functions.contains(name) || signs[name] != nil || letters[name] != nil
    }

    /// Code and URLs.
    private static func protected(_ text: String, count: Int) -> [Bool] {
        var result = Array(repeating: false, count: count)
        let patterns: [Regex<Substring>] = [/(?m)^[ \t]*```[\s\S]*?(?:\n[ \t]*```|\z)/, /`[^`\n]+`/, /https?:\/\/[^\s<>"'“”‘’]+/]
        for pattern in patterns {
            for match in text.matches(of: pattern) {
                let start = text.distance(from: text.startIndex, to: match.range.lowerBound)
                for index in start..<(start + match.output.count) { result[index] = true }
            }
        }
        return result
    }

    /// Commands around ordinary words.
    static let words: Set = ["text", "mathrm", "mathit"]
    static let functions: Set = ["log", "ln", "exp", "sin", "cos", "tan", "max", "min", "lim", "arg", "det", "dim", "gcd"]
    /// Signs with a space on both sides.
    static let signs: [String: String] = [
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "lt": "<", "gt": ">", "approx": "≈", "equiv": "≡",
        "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "Leftrightarrow": "⇔", "implies": "⇒", "iff": "⇔", "mapsto": "↦", "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇", "cup": "∪", "cap": "∩", "setminus": "∖",
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨", "oplus": "⊕", "otimes": "⊗", "perp": "⊥", "parallel": "∥", "mid": "∣"
    ]
    static let letters: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο",
        "pi": "π", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ", "phi": "φ", "varphi": "φ",
        "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "infty": "∞", "partial": "∂", "nabla": "∇", "sum": "∑", "prod": "∏", "int": "∫", "forall": "∀", "exists": "∃",
        "neg": "¬", "lnot": "¬", "emptyset": "∅", "varnothing": "∅", "ldots": "…", "dots": "…", "cdots": "⋯", "degree": "°",
        "circ": "∘", "bullet": "•", "star": "⋆", "ast": "∗", "prime": "′", "angle": "∠", "ell": "ℓ", "hbar": "ℏ",
        "uparrow": "↑", "downarrow": "↓", "langle": "⟨", "rangle": "⟩"
    ]
}

/// Reads one formula. Every character has to be understood.
private struct FormulaParser {
    enum Result { case formula(SymbolFormula), incomplete, invalid }
    private enum Stop: Error { case incomplete, invalid }

    let characters: [Character]
    let start: Int
    let source: SymbolSource
    let isPartial: Bool
    /// After parsing, where the text goes on.
    private(set) var position: Int
    private var runs: [SymbolFormula.Run] = []

    init(characters: [Character], start: Int, source: SymbolSource, isPartial: Bool) {
        (self.characters, self.start, self.source, self.isPartial) = (characters, start, source, isPartial)
        position = start
    }

    private static let longest = 200

    mutating func parse() -> Result {
        do {
            var formula = SymbolFormula(runs: source.withoutFalsePowers(try read(), before: start > 0 ? characters[start - 1] : nil))
            formula.plain = source.plainForm(of: formula)
            return .formula(formula)
        } catch { return error as? Stop == .incomplete ? .incomplete : .invalid }
    }

    private func peek() throws -> Character {
        guard position < characters.count else { throw Stop.incomplete }
        guard position - start < Self.longest, !characters[position].isNewline else { throw Stop.invalid }
        return characters[position]
    }

    private mutating func read() throws -> [SymbolFormula.Run] {
        let isDollar = characters[start] == "$"
        position = start + (isDollar ? 1 : 2)
        let content = position
        let first = try peek()
        let isAfterWord = start > 0 && characters[start - 1].isASCII && (characters[start - 1].isLetter || characters[start - 1].isNumber)
        if isDollar {
            // "US$20" and "5$" are money; "m$^2$" isn't.
            guard !first.isWhitespace, !isAfterWord || "^_".contains(first) else { throw Stop.invalid }
        }

        var scripts: Set<Int> = [], hasMarkup = false
        reading: while true {
            let character = try peek()
            switch character {
            case "$":
                guard isDollar else { throw Stop.invalid }
                break reading
            case "\\":
                if !isDollar, position + 1 < characters.count, characters[position + 1] == ")" { break reading }
                try command(script: 0)
                hasMarkup = true
                scripts = []
            case "_", "^":
                let script = character == "_" ? -1 : 1
                guard scripts.insert(script).inserted, script > 0 || position > content || isAfterWord else { throw Stop.invalid }
                position += 1
                try self.script(script)
                hasMarkup = true
            case _ where character.isLetter:
                let word = try word()
                let next = try peek()
                guard word.count == 1 || "_^".contains(next) || source.has(word: word) else { throw Stop.invalid }
                append(word)
                scripts = []
            default:
                try sign(character)
                if !character.isWhitespace { scripts = [] }
            }
        }

        let written = characters[content..<position]
        guard !written.isEmpty else { throw Stop.invalid }
        if !hasMarkup {
            let hasLetter = written.contains(where: \.isLetter), isCalculation = written.contains { "=+<>".contains($0) }
            guard hasLetter || written.contains(where: \.isNumber) else { throw Stop.invalid }
            // "$5 - 10$" can be two prices.
            if written.contains(where: \.isWhitespace), !isCalculation, !hasLetter || written.first!.isNumber { throw Stop.invalid }
        }
        position += isDollar ? 1 : 2
        if isDollar {
            guard !written.last!.isWhitespace else { throw Stop.invalid }
            if position < characters.count {
                let next = characters[position]
                if next.isASCII, next.isNumber || (next.isLetter && source.hasDollar) { throw Stop.invalid }
            } else if isPartial { throw Stop.incomplete }
        }

        while runs.first?.script == 0, runs[0].text.first == " " { runs[0].text.removeFirst() }
        while let last = runs.last, last.script == 0, last.text.last == " " { runs[runs.count - 1].text.removeLast() }
        runs.removeAll { $0.text.isEmpty }
        guard !runs.isEmpty else { throw Stop.invalid }
        return runs
    }

    /// Letters up to something else.
    private mutating func word() throws -> String {
        var word = ""
        while try peek().isLetter {
            word.append(characters[position])
            position += 1
        }
        return word
    }

    private mutating func sign(_ character: Character, script: Int = 0) throws {
        let isMath = character.unicodeScalars.first?.properties.generalCategory == .mathSymbol
        guard character.isWhitespace || character.isNumber || isMath || "+-−=<>/,.:;!?()[]|'*%·…°′".contains(character) else { throw Stop.invalid }
        append(character.isWhitespace ? " " : String(character), script: script)
        position += 1
    }

    /// The part after "_" or "^": one character, one command, or braces without another level inside.
    private mutating func script(_ script: Int) throws {
        while try peek() == " " { position += 1 }
        let character = try peek()
        if character == "{" {
            position += 1
            let before = runs
            while try peek() != "}" {
                let character = characters[position]
                if character == "\\" { try command(script: script) }
                else if character.isLetter { append(String(character), script: script); position += 1 }
                else { try sign(character, script: script) }
            }
            position += 1
            guard runs != before else { throw Stop.invalid }
        } else if character == "\\" {
            try command(script: script)
        } else {
            guard character.isLetter || character.isNumber || "*+-".contains(character) else { throw Stop.invalid }
            position += 1
            // "snake_case" and "x^10" don't say what belongs to the script.
            let next = try peek()
            if character.isLetter ? next.isLetter || next.isNumber : character.isNumber && next.isNumber { throw Stop.invalid }
            append(String(character), script: script)
        }
        // A degree sign is already raised.
        if script > 0, runs.last == .init(text: "∘", script: script) {
            runs.removeLast()
            append("°")
        }
    }

    private mutating func command(script: Int) throws {
        position += 1
        let character = try peek()
        guard character.isASCII, character.isLetter else {
            guard "%_&#{},;: !".contains(character) else { throw Stop.invalid }
            if character != "!" { append(",;: ".contains(character) ? " " : String(character), script: script) }
            position += 1
            return
        }
        let name = try word()
        if SymbolScanner.words.contains(name) {
            while try peek() == " " { position += 1 }
            guard try peek() == "{" else { throw Stop.invalid }
            position += 1
            var text = ""
            while try peek() != "}" {
                var character = characters[position]
                if character == "\\" {
                    position += 1
                    character = try peek()
                    guard "%_&# ".contains(character) else { throw Stop.invalid }
                } else if "$_^{".contains(character) || character == "⟦" { throw Stop.invalid }
                text.append(character)
                position += 1
            }
            position += 1
            guard !text.allSatisfy(\.isWhitespace) else { throw Stop.invalid }
            append(text, script: script)
            return
        }
        while try peek() == " " { position += 1 }   // LaTeX ignores spaces after a command
        let next = try peek()
        if let sign = SymbolScanner.signs[name] {
            append(script == 0 ? " \(sign) " : sign, script: script)
        } else if let letter = SymbolScanner.letters[name] {
            append(letter, script: script)
        } else if SymbolScanner.functions.contains(name) {
            let isAfterWord = runs.last?.text.last.map { $0.isLetter || $0.isNumber } ?? false
            let isBeforeWord = next.isLetter || next.isNumber || (next == "\\" && position + 1 < characters.count && characters[position + 1] != ")")
            append((script == 0 && isAfterWord ? " " : "") + name + (isBeforeWord ? " " : ""), script: script)
        } else {
            throw Stop.invalid
        }
    }

    /// Never two spaces in a row.
    private mutating func append(_ text: String, script: Int = 0) {
        var text = text
        if text.first == " ", runs.last?.text.last == " " { text.removeFirst() }
        guard !text.isEmpty else { return }
        if runs.last?.script == script { runs[runs.count - 1].text += text } else { runs.append(.init(text: text, script: script)) }
    }
}
