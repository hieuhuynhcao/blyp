import Foundation

/// Tells prose that only sits in a code frame, such as a prompt in an AI chat, from real code.
/// Prose is translated; code never is, so whatever is in doubt counts as code.
nonisolated enum CodeProse {
    /// `language` is the name behind "```", when there is one.
    static func isProse(_ code: String, language: String = "") -> Bool {
        guard ["", "text", "txt", "plain", "plaintext", "markdown", "md", "prompt"].contains(language.lowercased()) else { return false }
        let lines = code.replacing("\r", with: "").components(separatedBy: "\n").filter { !$0.allSatisfy(\.isWhitespace) }
        guard !lines.isEmpty, lines.count <= 2_000, !lines.contains(where: isCode), !hasCodeLayout(lines) else { return false }

        var reads = 0, others = 0, ended = 0, size = 0, isEnglish = true
        for index in lines.indices {
            let line = Line(lines[index])
            // A wrapped sentence goes on in a line that starts in the middle of it.
            let goesOn = index + 1 < lines.count && line.text.count >= 45
            let isContinuation = index > 0 && lines[index - 1].count >= 45
            switch line.kind(isContinuation: isContinuation) {
            case .reads:
                reads += 1
                size += line.size
                isEnglish = isEnglish && line.isEnglish
                if line.isItem || line.isEnded || goesOn { ended += 1 }
            case .short: break
            case .other: others += 1
            }
        }
        // Messages of a program have no list and no punctuation.
        // A letter has a few short lines, such as the greeting and the name.
        let isMostlyRead = reads * 2 >= lines.count || others == 0 && reads * 3 >= lines.count && size >= 20
        // Tools say things like "You have 6 outdated packages." in one short English sentence.
        let isLongEnough = size >= (isEnglish && lines.count <= 2 ? 15 : 8)
        return isMostlyRead && others * 10 <= lines.count && ended * 2 >= reads && isLongEnough
    }

    // MARK: Opening the frame

    /// `document` with the frames around prose taken away. Their text becomes paragraphs and list items.
    static func opening(_ document: RichDocument) -> RichDocument {
        RichDocument(blocks: document.blocks.flatMap { block in
            if case .code(let code) = block.kind, isProse(code) { blocks(code, quote: block.quote) } else { [block] }
        })
    }

    private static func blocks(_ text: String, quote outerQuote: Int) -> [RichDocument.Block] {
        var result: [RichDocument.Block] = [], indents: [Int] = [], isAfterBlank = false
        for var line in text.replacing("\r", with: "").components(separatedBy: "\n") {
            var quote = outerQuote
            if let marks = line.prefixMatch(of: /\s*(?:>\s?)+/) {
                quote += marks.0.count { $0 == ">" }
                line.removeSubrange(marks.range)
            }
            guard !line.allSatisfy(\.isWhitespace) else { isAfterBlank = true; continue }
            defer { isAfterBlank = false }
            let indent = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let last = result.last.flatMap { $0.quote == quote ? $0 : nil }
            if last?.isItem != true { indents = [] }

            let parsed = TextLine(parsing: withDash(line))
            if let marker = parsed.listMarker {
                while let deepest = indents.last, deepest > indent { indents.removeLast() }
                if indents.last != indent { indents.append(indent) }
                result.append(.init(kind: .item(level: indents.count - 1, number: marker.number), spans: [.init(text: parsed.text)],
                                    quote: quote, isLiteral: true))
            } else {
                let words = line.trimmingCharacters(in: .whitespaces)
                let goesOn = last?.isItem == true ? indent > indents.last ?? 0 : last != nil && !isAfterBlank
                if goesOn { result[result.count - 1].spans[0].text += "\n" + words }
                else { result.append(.init(kind: .paragraph, spans: [.init(text: words)], quote: quote, isLiteral: true)) }
            }
        }
        return RichDocument(blocks: result).normalized().blocks
    }

    /// "+" is a bullet too, mostly below "-".
    static func withDash(_ line: String) -> String { line.replacing(/^\s*\+\s/) { $0.0.replacing("+", with: "-") } }

    // MARK: One line

    private enum Reading { case reads, short, other }

    private struct Line {
        let text: String
        let isItem: Bool
        private let words: [String]
        private let isAsian: Bool
        private let asianCount: Int

        init(_ line: String) {
            let parsed = TextLine(parsing: CodeProse.withDash(line.replacing(/^\s*(?:>\s?)+/, with: "")))
            isItem = parsed.hasMarker
            text = parsed.text.replacing(/^(?:#{1,6} |\[[ xX]\] )/, with: "")
            // Names of files, commands and addresses may stand in a sentence.
            let plain = text.replacing(/`[^`]+`|https?:\/\/\S+|\{\{\s*\w+\s*\}\}/, with: "").replacing(/\*+/, with: "")
            words = plain.split(whereSeparator: \.isWhitespace).map(String.init)
            let letters = plain.unicodeScalars.filter(\.properties.isAlphabetic)
            asianCount = letters.count { CodeProse.isAsian($0) }
            isAsian = asianCount * 2 > letters.count
        }

        /// In words, or their rough equal where there are no spaces.
        var size: Int { isAsian ? asianCount / 2 : words.count }

        var isEnglish: Bool { !isAsian && !words.contains(where: CodeProse.isVietnamese) }

        var isEnded: Bool {
            guard !text.hasSuffix("..."), !text.hasSuffix("…") else { return false }
            return text.last { !"\"'”’»」』）)*`".contains($0) }.map { ".!?:;。！？：；、，,".contains($0) } ?? false
        }

        func kind(isContinuation: Bool) -> Reading {
            if isAsian { return asianCount >= 6 ? .reads : .short }
            let core = words.map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }.filter { !$0.isEmpty }
            let named = core.filter { $0.contains(where: \.isLetter) }
            guard !named.isEmpty else { return core.count <= 1 ? .short : .other }
            let odd = words.count(where: CodeProse.isName)
            guard odd * 5 <= words.count * 2, (core.count - named.count) * 3 <= core.count else { return .other }

            let vietnamese = named.count(where: CodeProse.isVietnamese)
            if vietnamese * 10 >= named.count * 3 {
                if named.count >= 4 || (isItem && named.count >= 2) { return .reads }
            } else {
                let small = named.count { CodeProse.smallWords.contains($0.lowercased()) }
                // A sentence starts with a capital, unless it is a list item or goes on from the line before.
                let startsWell = isItem || isContinuation || text.first(where: \.isLetter)?.isUppercase == true
                if startsWell, named.count >= 4, small >= (named.count >= 8 ? 2 : 1), small * 7 >= named.count { return .reads }
            }
            let startsLow = text.first?.isLowercase == true && vietnamese == 0
            return named.count <= 6 && odd == 0 && !startsLow ? .short : .other
        }
    }

    /// The words that hold an English sentence together.
    private static let smallWords: Set<String> = [
        "a", "an", "the", "of", "to", "in", "on", "at", "for", "with", "from", "by", "about", "into", "and", "or", "but", "if", "when", "that",
        "which", "who", "is", "are", "was", "were", "be", "been", "has", "have", "had", "will", "would", "can", "could", "should", "must",
        "may", "do", "does", "not", "you", "your", "i", "we", "our", "it", "its", "they", "their", "he", "she", "his", "her", "this", "these",
        "those", "than", "as", "so", "there", "me", "my", "us", "don't", "it's", "don’t", "it’s"
    ]

    private static let vietnameseLetters = Set("ăâđêôơưàáảãạằắẳẵặầấẩẫậèéẻẽẹềếểễệìíỉĩịòóỏõọồốổỗộờớởỡợùúủũụừứửữựỳýỷỹỵ")

    private static func isVietnamese(_ word: String) -> Bool {
        word.lowercased().precomposedStringWithCanonicalMapping.contains { vietnameseLetters.contains($0) }
    }

    /// Chinese and Japanese, written without spaces.
    private static func isAsian(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
    }

    private static let name = pattern([#"[_={}<>$\\|~^@\[\]]|\w\.\w|\p{Ll}\p{Lu}|\(\)|::|^\.?/|/.*/|^--?\w"#])

    /// A path, a file or something else with a name that isn't a word.
    private static func isName(_ word: String) -> Bool { matches(word, name) }

    // MARK: Code

    private static func pattern(_ parts: [String]) -> NSRegularExpression {
        try! NSRegularExpression(pattern: parts.map { "(?:\($0))" }.joined(separator: "|"))
    }

    private static func matches(_ text: String, _ pattern: NSRegularExpression) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// One such line makes the whole block code, whatever stands around it.
    /// Case matters: a sentence starts with a capital, a command or keyword doesn't.
    private static let codeLine = pattern([
        // Comments, strings over several lines, decorators, formulas, markup
        #"^(?://|/\*|\*/|<!--|--(?:\s|\[|$)|#!|#(?:include|define|if|endif|pragma|import)\b|;|%|```|@\w|\\|=[\w(]|::|\{-|'\s|[Rr][Ee][Mm]\s)"#,
        #"\*/|"{3}|'{3}|</\w|/>|-->|^</?[A-Za-z!?]|<%|%>|\{%"#,
        // Brackets, ends of statements, operators
        #"[{}]$|^[\[\](){}<>;,]+$|^[}\])]|\)\s*;$|[=\[(]$|=>|==|!=|&&|\|\||:=|\+=|::|\?\.|\w\(\)\s*[;{.]"#,
        #"[=(){}\[\]<>"].*;$|\bfor \w+ in \w+[.(\[]|\w\*\*\w"#,
        #"^[\w.$\[\]"'-]+(?:\s*:\s*[\w<>\[\]?]+)?\s*=\s*\S|\S\s=\s*$"#,
        #"\p{Lu}{2,}\s?\(\s?\S+.*\)|\w\[[^\]]+\]\s*[=+*/),]|'[^']+'\["#,
        #"^\.?[A-Za-z_][\w.]*\("#,
        // Data: keys, quoted lines in a list, tags, tables
        #"^(?:- )?["'][^"']*["']\s*[:=]|^["'].*["'],$|^\w+ "[^"]*"$|^\[.*\],?$|^\[["'{]|^\[\[?[\w.-]+\]\]?\s"#,
        #"^(?:- )?\p{Ll}[\p{L}\p{M}\p{N}_.-]*:(?:\s|$)|^\p{Lu}[A-Za-z]*(?:-[A-Za-z]+)+:\s"#,
        #"^\{(?!\{\s*\w+\s*\}\}).*\}"#,
        #"^\||\|.*\||[├└│┌┐┘┤┬┴┼─]|^\+-|\t\S"#,
        #"[^\s\d],\S+,\S"#,
        #"\S/$"#,
        // Keywords
        #"^(?:let|var|const|def|func|fn|function|import|export|package|using|namespace|typedef|struct|enum|interface|impl|class|public|private|protected|static|void|int|guard|elif|elsif|fi|esac|done|endif|begin|end|rescue|unless|async|await|yield|throw|raise|assert|print|println|printf|echo|return|break|continue|pass|del|lambda|local|extends|override|extension|protocol|switch|case|try|catch|finally|defer|repeat)\b"#,
        #"^(?:if|for|while|else|with|except|when|until|do|then)\b.*(?::|\(|\{|\)|then|do)$"#,
        #"^(?i:select)\b.*\b(?i:from)\b|^(?i:insert into|update \S+ set|delete from|create (?:or replace )?(?:table|view|index|function|procedure|database)|alter table|drop table|group by|order by|inner join|left join|right join|union all)\b"#,
        #"^(?:SELECT|FROM|WHERE|JOIN|ON|HAVING|LIMIT|SET|VALUES|WITH|AND|OR|WHEN|THEN|END|COPY|RUN|CMD|ENV|WORKDIR|EXPOSE|ENTRYPOINT|EVALUATE|RETURN|VAR|DIM|SUB)\s"#,
        #"^(?:tell|end tell|on run|display dialog|set [\w ]+ to)\b|^(?:graph|flowchart) [A-Z]{2}\b"#,
        // Terminal
        #"^(?:\$|❯|➜|PS [A-Z]:.*>|[A-Z]:\\.*>)"#,
        #"^\p{Lu}\p{Ll}+-\p{Lu}[A-Za-z]+(?:\s-|\s*$|\s*\|)"#,
        #"^--?[A-Za-z][\w-]*(?:,|\s|=|$)|^(?i:usage):"#,
        // Logs, errors, output, changes
        #"^\[?\d{4}[-/]\d{2}[-/]\d{2}[T ]\d{2}:\d{2}|^\[?\d{1,2}:\d{2}:\d{2}|^\p{Lu}\p{Ll}{2}\s+\d{1,2} \d{2}:\d{2}:\d{2}"#,
        #"^[\[(<]?(?:ERROR|ERR|WARN|WARNING|INFO|DEBUG|TRACE|FATAL|PASS|FAIL|FAILED|OK)\b|^[✓✔✗✘⨯]|\(\d+(?:\.\d+)? ?(?:m?s|seconds?)\)|^\S+\.\w+:\d+"#,
        #"^(?i:[\w.]*(?:error|exception|warning|fatal|panic|traceback|failure))\b.{0,40}:|^(?i:lỗi|cảnh báo|错误|警告|エラー)\s?[:：]|^at \S+\(|^Caused by|^On branch "#,
        #"^@@ |^[+-][^\s\d+-]|^commit [0-9a-f]{7,}|^<{4,}|^>{4,}|^={4,}$|HTTP/\d"#
    ])

    private static func isCode(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        // In the middle of a comment block "*" stands one column to the right of the code.
        let isComment = text == "*" || text.hasPrefix("* *") && !text.hasPrefix("* **") || text.hasPrefix("*") && (line.count - line.trimmingPrefix(/\s+/).count) % 2 == 1
        return isComment || matches(text, codeLine) || isCommand(text)
    }

    private static let command = pattern([
        #"^(?:sudo |time )?(?:git|npm|npx|yarn|pnpm|pip3?|pipx|brew|apt|apt-get|yum|dnf|docker|docker-compose|kubectl|helm|cd|ls|rm|mv|cp|mkdir|rmdir|chmod|chown|curl|wget|ssh|scp|rsync|cat|grep|sed|awk|tar|unzip|source|python3?|node|deno|bun|swift|swiftc|xcodebuild|xcrun|cargo|rustc|go|java|javac|mvn|gradle|make|cmake|gcc|clang|ruby|gem|bundle|rails|php|composer|dotnet|terraform|ansible|aws|gcloud|az|gh|code|open|killall|kill|ps|top|defaults|launchctl|systemctl|service|psql|mysql|sqlite3|redis-cli|ffmpeg|dbt|conda|uv|poetry|pytest|jest|eslint|tsc|vim|nano|touch|find|ln|df|du|diff|man|which|whoami|sudo)(?=\s|$)"#
    ])

    /// A command and what looks like its arguments. "git là công cụ…" is a sentence.
    private static func isCommand(_ text: String) -> Bool {
        guard let match = command.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return false }
        guard let argument = text[range.upperBound...].split(separator: " ").first else { return true }
        if let first = argument.first, "\"'".contains(first) { return true }
        return argument.allSatisfy(\.isASCII) && !smallWords.contains(argument.lowercased())
    }

    private static let heading = pattern([#"^#{1,6} (?!.*\.$)"#])
    private static let columns = pattern([#"\S {2,}\S.* {2,}\S"#])
    private static let gap = pattern([#"[^\s.!?:。] {2,}\S"#])
    private static let label = pattern([#"^\s*(?:- )?\p{L}[\p{L}\p{N}]*:\s+\S"#])
    private static let step = pattern([#"^\s*(?:Given|When|Then|And|But|Feature|Scenario|Background)\b(?!.*[.,])"#])
    /// Errors are written as sentences too, so a short text with one of these isn't surely prose.
    private static let complaint = pattern([#"\b(?i:cannot|could not|couldn't|can't|unable to|failed|not found|not recognized|no such|denied|not defined|undefined|unexpected|refused|timed out|aborted|dumped|exception|invalid|up to date|không thể kết nối|không tìm thấy|thất bại)\b"#])

    /// What only shows in several lines: a run of comments, columns, settings, a comparison, steps of a test.
    private static func hasCodeLayout(_ lines: [String]) -> Bool {
        func count(_ pattern: NSRegularExpression) -> Int { lines.count { matches($0, pattern) } }
        let texts = lines.map { $0.trimmingCharacters(in: .whitespaces) }

        // "#" starts a heading, or a comment. A heading is short and has text below it.
        let marked = texts.indices.filter { texts[$0].hasPrefix("#") }
        let isComment = marked.contains { index in
            index + 1 == texts.count || texts[index + 1].hasPrefix("#") || !matches(texts[index], heading)
                || texts[index].split(separator: " ").count > 8
        }
        if isComment || marked.count * 2 > texts.count { return true }
        if count(columns) > 0 || count(gap) > 1 { return true }
        // "Label: value" in every other line is a form or settings.
        if lines.count > 1, count(label) * 2 >= lines.count { return true }
        if lines.contains(where: { $0.hasPrefix("+ ") }), lines.contains(where: { $0.hasPrefix("- ") }) { return true }
        if count(step) > 1 { return true }
        // Every line of a log starts the same way.
        let starts = Set(texts.map { $0.split(separator: " ").prefix(2) })
        if lines.count > 1, starts.count == 1, !lines.contains(where: { Line($0).isItem }) { return true }
        // A piece cut out of code, or code that is indented without being a list.
        if lines.allSatisfy({ $0.hasPrefix("    ") || $0.hasPrefix("\t") }) { return true }
        let indented = lines.count { ($0.hasPrefix("  ") || $0.hasPrefix("\t")) && !Line($0).isItem }
        if indented * 2 > lines.count { return true }
        return lines.count <= 3 && count(complaint) > 0
    }
}
