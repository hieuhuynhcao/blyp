import Foundation
import NaturalLanguage

/// Footnote numbers a PDF leaves right behind a word ("technique9") or before a web address ("11https://").
/// Meanwhile they are codes like those for URLs, but a sentence is never split or given up because of one.
nonisolated enum FootnoteMarks {
    /// Invisible around a number that is shown raised; if it ever leaks, the text just reads "technique9".
    private static let fence = "\u{2063}"

    static func mark(_ number: String) -> String { fence + number + fence }

    /// The text cut at its marks, without the fences.
    static func pieces(of text: String) -> [(text: String, isMark: Bool)] {
        guard text.contains(fence) else { return [(text, false)] }
        var result: [(String, Bool)] = [], start = text.startIndex
        for match in text.matches(of: /\u{2063}(\d{1,2})\u{2063}/) {
            if start < match.range.lowerBound { result.append((String(text[start..<match.range.lowerBound]), false)) }
            result.append((String(match.1), true))
            start = match.range.upperBound
        }
        if start < text.endIndex { result.append((String(text[start...]), false)) }
        return result
    }

    static func removing(from text: String) -> String {
        text.contains(fence) ? text.replacing(/\u{2063}\d{1,2}\u{2063}/, with: "") : text
    }

    // MARK: Finding

    /// Words that are often followed by a number of their own. "models,12" is a note, "model12" may not be.
    private static let labels: Set<String> = Set("""
        version table figure step type level phase section chapter model group file page part test stage class node layer task item line grade \
        room area unit case block question example equation column user image week month year day hour quarter season round rank team player \
        channel port slide sheet track button input output option sample point value variable field number series volume article appendix \
        exercise problem theorem lemma algorithm experiment condition cluster component factor process thread server client device disk drive \
        core cell zone gate exit route highway flight terminal platform track agent worker student patient subject participant person \
        color colour style theme theta alpha beta gamma delta epsilon zeta sigma lambda kappa omega omicron upsilon \
        base word python windows covid java swift perl ruby rust apache node react angular fedora ubuntu android vitamin \
        latin graphite gnome solaris salsa stream tutor patch build gray grey pattern \
        libxml http https json uint dict centos anaconda roman region prefix unroll cast strip universal
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Replaces each number that is surely a footnote. Code must already be masked.
    static func separate(_ text: String, isWord: (String) -> Bool, token: (String) -> String) -> String {
        guard text.contains(where: \.isNumber) else { return text }
        let source = text as NSString, all = NSRange(location: 0, length: source.length)
        var found: [NSRange] = []
        for match in address.matches(in: text, range: all) { found.append(match.range(at: 1)) }
        if text.split(whereSeparator: \.isWhitespace).count >= 4 {
            for match in behindWord.matches(in: text, range: all) where isNote(match, in: source, isWord) { found.append(match.range(at: 3)) }
        }
        var result = "", end = 0
        for range in found.sorted(by: { $0.location < $1.location }) {
            result += source.substring(with: NSRange(location: end, length: range.location - end)) + token(source.substring(with: range))
            end = range.upperBound
        }
        return result + source.substring(from: end)
    }

    private static let address = try! NSRegularExpression(pattern: #"^[ \t]*([1-9]\d?)(?=https?://)"#, options: .anchorsMatchLines)
    /// A lowercase word, perhaps punctuation, one or two digits, and then nothing that belongs to them.
    private static let behindWord = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_./@#$\\'’=-])(?:\p{Ll}{2,}-)*(\p{Ll}{4,})([.,;!?]?["”’)\]]?)([1-9]\d?)(?=\s|$|[.,;:!?](?:\s|$))"#)

    private static func isNote(_ match: NSTextCheckingResult, in text: NSString, _ isWord: (String) -> Bool) -> Bool {
        let word = text.substring(with: match.range(at: 1)), between = text.substring(with: match.range(at: 2))
        let after = text.substring(from: match.range.upperBound)
        let line = text.substring(with: text.lineRange(for: match.range(at: 3)))
        // An assignment, a list of values.
        if after.firstMatch(of: /^\s*[=<>+*\/%]/) != nil { return false }
        if let punctuation = between.first(where: { ".,;!?".contains($0) }) {
            if ",;".contains(punctuation), line.split(whereSeparator: \.isWhitespace).count < 4 { return false }
            // A sentence that ends goes on with a capital: "config.9 file" isn't one.
            if ".!?".contains(punctuation), after.first(where: { !$0.isWhitespace })?.isLowercase == true { return false }
        } else {
            // "powerpc64", "avr32"
            if labels.contains(word) || ["32", "64"].contains(text.substring(with: match.range(at: 3))) { return false }
            // "sample9 and sample12", or "sample9" again: a name.
            let same = "(?<!\\p{L})\(word)_?\\d"
            if (try? NSRegularExpression(pattern: same))?.numberOfMatches(in: text as String, range: NSRange(location: 0, length: text.length)) != 1 { return false }
        }
        return isWord(word)
    }

    // MARK: Putting back

    /// `text` with every one of `tokens` exactly once. What isn't where it should be goes to the place it has in `guide`,
    /// another translation of the same unit, or else to the end of its sentence.
    static func attach(_ tokens: [String], to text: String, of unit: String, guide: String? = nil) -> String {
        var text = text
        for token in tokens {
            let parts = text.components(separatedBy: token)
            if parts.count > 2 { text = parts[0] + token + strip(token + parts.dropFirst().joined(separator: token), [token]) }
        }
        text = tidy(text, tokens)
        let guide = guide.map { tidy($0, tokens) }
        for (index, token) in tokens.enumerated() where !text.contains(token) {
            let others = tokens.filter { $0 != token }
            let place = guide.flatMap { self.place(of: token, in: $0, others: others, for: text) }
                ?? sentenceEnd(of: token, others: tokens, in: unit, for: text)
            // Two notes at one place keep their order.
            var insertion = place
            while let next = tokens[..<index].first(where: { text[insertion...].hasPrefix($0) }) { insertion = text.index(insertion, offsetBy: next.count) }
            text.insert(contentsOf: token, at: insertion)
        }
        return text
    }

    /// A number belongs right behind its word.
    private static func tidy(_ text: String, _ tokens: [String]) -> String {
        tokens.reduce(text) { text, token in
            guard let range = text.range(of: token) else { return text }
            let before = String(text[..<range.lowerBound].reversed().drop(while: \.isWhitespace).reversed())
            guard !before.isEmpty else { return text }
            let after = text[range.upperBound...]
            // Between two words the space may be missing on the other side.
            let needsSpace = before.count < text.distance(from: text.startIndex, to: range.lowerBound) && after.first.map { $0.isLetter || $0.isNumber } == true
            return before + token + (needsSpace ? " " : "") + after
        }
    }

    /// Without the tokens, and without a second space where one stood alone.
    static func strip(_ text: String, _ tokens: [String]) -> String {
        tokens.reduce(text) { $0.replacingOccurrences(of: " \($1) ", with: " ").replacingOccurrences(of: $1, with: "") }
    }

    /// Where the token of `guide` belongs in `text`: between the same words, or else right before the words behind it.
    private static func place(of token: String, in guide: String, others: [String], for text: String) -> String.Index? {
        let parts = guide.components(separatedBy: token)
        guard parts.count == 2 else { return nil }
        func words(_ text: String) -> [String] { strip(text, others).split(separator: " ").map(String.init) }
        /// What comes right behind a place: a word, or a sign such as a period, or nothing.
        func next(_ text: Substring) -> String {
            guard let first = text.first(where: { !$0.isWhitespace }) else { return "" }
            guard first.isLetter || first.isNumber else { return String(first) }
            return text.drop(while: \.isWhitespace).prefix { $0.isLetter || $0.isNumber }.lowercased()
        }
        let before = words(parts[0]), after = words(parts[1])
        // "web.⟦1⟧": the sign itself says where the clause ends.
        let isBehindSign = before.last?.last.map { !$0.isLetter && !$0.isNumber } == true
        for count in [4, 3, 2] {
            if before.count >= count, let range = only(before.suffix(count).joined(separator: " "), in: text),
               isBehindSign || next(text[range.upperBound...]) == next(strip(parts[1], others)[...]) { return range.upperBound }
        }
        for count in [4, 3, 2] where !isBehindSign {
            if after.count >= count, next(parts[1][...]).first?.isLetter == true,
               let range = only(after.prefix(count).joined(separator: " "), in: text) {
                return text[..<range.lowerBound].lastIndex { !$0.isWhitespace }.map { text.index(after: $0) }
            }
        }
        return nil
    }

    /// The one place where `text` has these whole words.
    private static func only(_ words: String, in text: String) -> Range<String.Index>? {
        var found: Range<String.Index>?, start = text.startIndex
        while let range = text.range(of: words, options: .caseInsensitive, range: start..<text.endIndex) {
            start = range.upperBound
            let isWhole = (range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter)
                && (range.upperBound == text.endIndex || !(text[range.upperBound].isLetter || text[range.upperBound].isNumber))
            guard isWhole else { continue }
            if found != nil { return nil }
            found = range
        }
        return found
    }

    private static func sentenceEnds(_ text: String) -> [String.Index] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { range in
            text[range].lastIndex { !$0.isWhitespace }.map { text.index(after: $0) } ?? range.upperBound
        }
    }

    private static func sentenceEnd(of token: String, others: [String], in unit: String, for text: String) -> String.Index {
        let ends = sentenceEnds(text)
        guard let range = unit.range(of: token) else { return text.endIndex }
        let before = strip(String(unit[..<range.lowerBound]), others), whole = sentenceEnds(strip(unit, others))
        // Only comparable when both have the same number of sentences.
        if whole.count == ends.count {
            let source = strip(unit, others)
            let position = before.count
            if let index = whole.firstIndex(where: { source.distance(from: source.startIndex, to: $0) >= position }) { return ends[index] }
        }
        return ends.last ?? text.endIndex
    }
}
