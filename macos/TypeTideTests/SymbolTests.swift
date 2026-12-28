import AppKit
import XCTest
@testable import TypeTide

/// Simple LaTeX that a model added around symbols: "QN" in the source, "$Q_N$" in the reply.
@MainActor
final class SymbolRecognitionTests: XCTestCase {
    /// Formulas in brackets, with "_" and "^" before subscripts and superscripts.
    private func read(_ text: String, source: String = "QN", isPartial: Bool = false) -> String {
        guard let source = SymbolSource(source) else { return "LaTeX in the source" }
        return SymbolScanner.scan(text, source: source, isPartial: isPartial).map { piece in
            switch piece {
            case .text(let text): text
            case .formula(let formula):
                "[" + formula.runs.map { ($0.script < 0 ? "_" : $0.script > 0 ? "^" : "") + $0.text }.joined(separator: "|") + "]"
            }
        }.joined()
    }

    private func plain(_ text: String, source: String) -> String {
        guard let source = SymbolSource(source) else { return "LaTeX in the source" }
        return SymbolScanner.scan(text, source: source).map { piece in
            switch piece {
            case .text(let text): text
            case .formula(let formula): formula.plain
            }
        }.joined()
    }

    func testSubscriptsAndSuperscripts() {
        for (latex, expected) in [
            ("Gọi $Q_N$ là số quý.", "Gọi [Q|_N] là số quý."),
            ("$Q_{SQL}$", "[Q|_SQL]"),
            ("($x^2$)", "([x|^2])"),
            ("$x_i^2$", "[x|_i|^2]"),
            ("\\(Q_N\\)", "[Q|_N]"),
            ("$x_1y$, $N$-NN", "[x|_1|y], [N]-NN"),
            ("$x^{n+1} = 2$", "[x|^n+1| = 2]"),
            ("$Revenue_{2024}$", "[Revenue|_2024]"),
            ("m$^2$ và 30$^\\circ$C", "m[^2] và 30[°]C"),
            ("h$_i$ và W$_{out}$", "h[_i] và W[_out]"),
            ("$a_1$$b_2$", "[a|_1][b|_2]"),
            ("$QN$", "[QN]"),
            ("$95\\%$", "[95%]"),
            ("计算$Q_N$的值", "计算[Q|_N]的值")
        ] { XCTAssertEqual(read(latex), expected) }
    }

    func testGreekLettersAndCommonSymbols() {
        for (latex, expected) in [
            ("$\\alpha$", "[α]"), ("$\\Delta t$", "[Δt]"), ("$\\sigma_{\\alpha}$", "[σ|_α]"),
            ("$x \\leq 5$", "[x ≤ 5]"), ("$a\\leq b$", "[a ≤ b]"), ("$3 \\times 4$", "[3 × 4]"),
            ("$A \\rightarrow B$", "[A → B]"), ("$O(n \\log n)$", "[O(n log n)]"),
            ("$\\sum_{i=1}^{n} x_i$", "[∑|_i=1|^n| x|_i]")
        ] { XCTAssertEqual(read(latex), expected) }
    }

    func testWordsInsideFormulas() {
        for (latex, expected) in [
            ("$Q_{\\text{SQL}}$", "[Q|_SQL]"), ("$\\mathrm{QN}$", "[QN]"), ("$\\mathit{doanh thu}_2$", "[doanh thu|_2]"),
            ("$\\text{Số quý} = 4$", "[Số quý = 4]"), ("$\\text{snake\\_case}$", "[snake_case]")
        ] { XCTAssertEqual(read(latex), expected) }
    }

    func testOnePartThatIsNotRecognizedKeepsTheWholeFormula() {
        for text in ["$\\frac{a}{b}$", "$x_{a_b}$", "$\\sqrt{x}$", "$Q_N + \\foo$", "$x^2^3$", "$_i$", "$x_$", "$x_{}$", "$$Q_N$$", "$Q_{N$",
                     "$\\text{a$", "$x_a_b$", "$a & b$", "$x^10$", "\\(Q_N", "$Q_N\n$", "$ Q_N $"] {
            XCTAssertEqual(read(text), text)
        }
    }

    func testMoneyVariablesCodeAndNamesAreLeftAlone() {
        for text in ["$5 và $10", "US$20", "US$20 hoặc US$30", "giá $5, hoặc 10$", "từ $5 to 10$", "$5-$10", "$5 - 10$", "$5/$10", "$5",
                     "$PATH", "$HOME/bin:$PATH", "$PATH$", "$MY_VAR/$OTHER_VAR", "$snake_case$", "snake_case", "a_b và x^2",
                     "`$Q_N$`", "```\n$Q_N$\n```", "https://example.com/$Q_N$/a", "$⟦1⟧$", "⟦1⟧", "\\$5 và \\$x$", "C:\\temp\\(new", "5$ và 10$"] {
            XCTAssertEqual(read(text), text)
            XCTAssertEqual(read(text, source: "Run $PATH for $5"), text)
        }
    }

    func testASourceWithLaTeXIsNotTouched() {
        for source in ["Let $Q_N$ be", "$x$", "\\(x\\)", "\\[x\\]", "$$x$$", "\\alpha", "\\frac{a}{b}", "Q_{N}", "\\begin{matrix}"] {
            XCTAssertNil(SymbolSource(source), source)
        }
        for source in ["QN", "$5 and $10", "US$20", "echo $PATH", "snake_case", "x^2", "C:\\temp\\new", "a (b)"] {
            XCTAssertNotNil(SymbolSource(source), source)
        }
    }

    func testPlainTextUsesTheFormInTheSource() {
        for (latex, source, expected) in [
            ("$Q_N$", "Let QN be the number.", "QN"),
            ("$Q_N$", "Let Q_N be the number.", "Q_N"),
            ("$Q_N$", "Let 𝑄𝑁 be the number.", "𝑄𝑁"),
            ("$x^2$", "the area x²", "x²"),
            ("$x \\leq 5$", "if x≤5 then", "x≤5"),
            ("$Q_{SQL}$", "The QSQL queries", "QSQL"),
            ("$Q_N$", "Nothing here", "Q_N"),
            ("$Q_N$", "Only QNs and aQN", "Q_N"),
            ("$Q_{SQL}$", "Nothing here", "Q_SQL"),
            ("$x_i^2$", "Nothing here", "x_i^2"),
            ("$x \\leq 5$", "Nothing here", "x ≤ 5"),
            // Without a sign the number or the meaning would change.
            ("$10^6$", "item 106", "10^6"),
            ("$10^6$", "item 106, then 10⁶", "10⁶"),
            ("$x^{n+1}$", "Nothing here", "x^(n+1)"),
            ("10 m$^2$", "10 m2", "10 m^2"),
            ("h$_i$", "hi", "h_i")
        ] { XCTAssertEqual(plain(latex, source: source), expected, "\(latex) from \(source)") }
    }

    /// "x2" next to "x1" is the second x, whatever the model says.
    func testANumberInASequenceNeverBecomesAnExponent() {
        for (latex, source, expected) in [
            ("$x^2$", "x1, x2 and x3", "[x2]"),
            ("$x^{2}$", "x0 and x2", "[x2]"),
            ("$x^2$", "x2, ..., xn", "[x2]"),
            ("$x^2$", "x2, …, xk", "[x2]"),
            ("$x^2$", "x₁ and x2", "[x2]"),
            ("x$^2$", "x1 and x2", "x[2]"),
            ("$x^{12}$", "x1 and x12", "[x12]"),
            ("$θ^2$", "θ1 and θ2", "[θ2]"),
            ("$\\theta^2$", "θ1 and θ2", "[θ2]"),
            ("$y = w_1x_1 + w_2x^2$", "y = w1x1 + w2x2", "[y = w|_1|x|_1| + w|_2|x2]"),
            ("$x_2$", "x1 and x2", "[x|_2]"),
            // Written as a power in the source, or no other number.
            ("$x^2$", "x1 and x²", "[x|^2]"),
            ("$x^2$", "x1 and x^2", "[x|^2]"),
            ("$x^2$", "x2 grows", "[x|^2]"),
            ("$x^2$", "x2 and y1, max1, x20 m", "[x2]"),
            ("$x^2$", "x2 and y1, max1", "[x|^2]"),
            ("$x^2$", "x2 + x³", "[x|^2]"),
            ("$R^2$", "R2 = 0.9 from an open plan", "[R|^2]"),
            ("$x^n$", "x1 and xn", "[x|^n]"),
            ("$x_i^2$", "x1 and xi2", "[x|_i|^2]")
        ] { XCTAssertEqual(read(latex, source: source), expected, "\(latex) from \(source)") }
        XCTAssertEqual(plain("$x^2$", source: "x1 and x2"), "x2")
    }

    func testStreamingNeverShowsHalfAFormula() {
        for text in ["Gọi $Q_N$ là số quý.", "Gọi \\(Q_{SQL}\\) là $\\alpha \\leq \\text{số quý}$ nhé"] {
            let done = read(text)
            for count in 0...text.count {
                let shown = read(String(text.prefix(count)), isPartial: true)
                // Compares what is on screen, without the marks added here.
                func bare(_ text: String) -> String { text.filter { !"[]|_^".contains($0) } }
                XCTAssertFalse(shown.contains("$") || shown.contains("\\"), shown)
                XCTAssertTrue(bare(done).hasPrefix(bare(shown)), shown)
            }
        }
    }

    func testADollarWithoutAPartnerComesBackWhileStreaming() {
        XCTAssertEqual(read("Giá $", isPartial: true), "Giá ")
        XCTAssertEqual(read("Giá $5 hoặc hơn", isPartial: true), "Giá $5 hoặc hơn", "it can't become a formula anymore")
        XCTAssertEqual(read("Giá $5"), "Giá $5")
        XCTAssertEqual(read("Giá $"), "Giá $")
        XCTAssertEqual(read("Gọi $Q_"), "Gọi $Q_")
    }
}

@MainActor
final class SymbolDisplayTests: XCTestCase {
    private let source = SymbolSource("Let QN and x2 be numbers")

    private func shown(_ string: String, isMarkdown: Bool = false, fontSize: Double = 14) -> NSAttributedString {
        FormattedText(string: string, isMarkdown: isMarkdown, source: source).attributed(fontSize: fontSize, color: .labelColor)
    }

    func testFormulasInPlainTextAndMarkdown() throws {
        let plain = FormattedText(string: "Gọi $Q_N$ và `$Q_N$`", source: source)
        XCTAssertEqual(plain.plain, "Gọi QN và `$Q_N$`")
        let rich = FormattedText(string: "- **Gọi $Q_N$** và `$Q_N$`\n\n| $x^2$ |\n| --- |", isMarkdown: true, source: source)
        let document = try XCTUnwrap(rich.document)
        XCTAssertEqual(document.blocks[0].spans.filter { $0.symbol != nil }.map(\.text), ["QN"])
        XCTAssertEqual(document.blocks[0].spans.first { $0.symbol != nil }?.bold, true)
        XCTAssertEqual(rich.plain, "- Gọi QN và $Q_N$\n\nx2")
        XCTAssertEqual(FormattedText(string: "Gọi $Q_N$").plain, "Gọi $Q_N$", "not from an LLM")
    }

    func testScriptsAreSmallAtEverySizeAndColor() throws {
        for size in stride(from: Theme.Popup.fontSizes.lowerBound, through: Theme.Popup.fontSizes.upperBound, by: 1) {
            for isMarkdown in [false, true] {
                let text = shown("Gọi $Q_N$ và $x^2$ nhé", isMarkdown: isMarkdown, fontSize: size)
                XCTAssertEqual(text.string, "Gọi QN và x2 nhé")
                func attributes(_ character: String) -> [NSAttributedString.Key: Any] {
                    text.attributes(at: (text.string as NSString).range(of: character).location, effectiveRange: nil)
                }
                let base = try XCTUnwrap(attributes("Q")[.font] as? NSFont)
                XCTAssertEqual(base.pointSize, size)
                for (character, sign) in [("N", -1.0), ("2", 1.0)] {
                    let script = attributes(character)
                    XCTAssertEqual(try XCTUnwrap(script[.font] as? NSFont).pointSize, size * 0.65, accuracy: 0.01)
                    XCTAssertGreaterThan((script[.baselineOffset] as? Double ?? 0) * sign, size * 0.05)
                    XCTAssertEqual(script[.foregroundColor] as? NSColor, .labelColor)
                }
                XCTAssertNil(attributes("nhé")[.baselineOffset])
            }
        }
    }

    func testLinesDoNotSpreadApart() {
        func height(_ string: String, isMarkdown: Bool, size: Double) -> CGFloat {
            TranslationTextView.height(of: .init(string: string, isMarkdown: isMarkdown, source: source), fontSize: size, width: 400)
        }
        for size in stride(from: Theme.Popup.fontSizes.lowerBound, through: Theme.Popup.fontSizes.upperBound, by: 1) {
            for isMarkdown in [false, true] {
                let without = height((1...10).map { "Dòng \($0) có QN và x2" }.joined(separator: "\n"), isMarkdown: isMarkdown, size: size)
                let with = height((1...10).map { "Dòng \($0) có $Q_N$ và $x^2$" }.joined(separator: "\n"), isMarkdown: isMarkdown, size: size)
                XCTAssertLessThanOrEqual(abs(with / without - 1), 0.05, "at size \(size)")
            }
        }
    }

    func testHeightIsMeasuredOnWhatIsShown() async throws {
        defer { PopupController.shared.close() }
        let latex = String(repeating: "$Q_{\\text{SQL}}$ và ", count: 30)
        for isMarkdown in [false, true] {
            let text = FormattedText(string: latex, isMarkdown: isMarkdown, source: source)
            let (_, _, view) = try await stream(latex, isMarkdown: isMarkdown, atOnce: true)
            let layout = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
            layout.ensureLayout(for: container)
            let height = TranslationTextView.height(of: text, fontSize: AppSettings.popupFontSize, width: view.bounds.width)
            XCTAssertEqual(height, ceil(layout.usedRect(for: container).height) + view.textContainerInset.height * 2 + 2, accuracy: 1)
            XCTAssertLessThan(height, TranslationTextView.height(of: .init(string: latex), fontSize: AppSettings.popupFontSize, width: view.bounds.width) * 0.7)
        }
    }

    func testAParagraphAfterAFormulaStartsNormally() throws {
        let text = shown("Gọi $Q_N$\n\nXong", isMarkdown: true)
        let newline = text.attributes(at: (text.string as NSString).range(of: "\n").location, effectiveRange: nil)
        XCTAssertNil(newline[.baselineOffset])
        XCTAssertEqual((newline[.font] as? NSFont)?.pointSize, 14)
    }

    /// Streams into a real popup, one character at a time, and returns what the text view showed.
    private func stream(_ reply: String, isMarkdown: Bool, atOnce: Bool = false) async throws -> (steps: [String], end: NSAttributedString, view: NSTextView) {
        func find(_ view: NSView) -> NSTextView? { (view as? NSTextView) ?? view.subviews.lazy.compactMap(find).first }
        let model = PopupController.shared.show(original: "Let QN and x2 be numbers", target: .vietnamese,
                                                anchor: NSRect(x: 300, y: 500, width: 100, height: 20), onReplace: nil)
        model.isMarkdown = isMarkdown
        var steps: [String] = [], view: NSTextView?
        for piece in atOnce ? [reply] : reply.map(String.init) {
            model.appendTranslation(piece)
            try await Task.sleep(for: .milliseconds(atOnce ? 100 : 4))
            view = view ?? NSApp.windows.lazy.filter(\.isVisible).compactMap(\.contentView).compactMap(find).first
            if let text = view?.string, steps.last != text { steps.append(text) }
        }
        model.finishTranslation()
        try await Task.sleep(for: .milliseconds(100))
        let end = try XCTUnwrap(view)
        return (steps, NSAttributedString(attributedString: try XCTUnwrap(end.textStorage)), end)
    }

    func testStreamedTextEndsLikeTextShownAtOnce() async throws {
        defer { PopupController.shared.close() }
        for isMarkdown in [false, true] {
            let reply = "Gọi $Q_N$ là số.\nVà \\(x^2\\) giá $5"
            let (steps, end, _) = try await stream(reply, isMarkdown: isMarkdown)
            XCTAssertGreaterThan(steps.count, 10)
            for step in steps where !step.contains("Let QN") {
                XCTAssertFalse(step.contains("$") || step.contains("\\") || step.contains("_"), step)
            }
            XCTAssertEqual(end.string.replacingOccurrences(of: "\u{2028}", with: "\n"), "Gọi QN là số.\nVà x2 giá $5")
            let atOnce = FormattedText(string: reply, isMarkdown: isMarkdown, source: source).attributed(fontSize: AppSettings.popupFontSize, color: Theme.Popup.text)
            XCTAssertEqual(end.string, atOnce.string)
            for index in 0..<end.length {
                for key in [NSAttributedString.Key.font, .baselineOffset] {
                    XCTAssertEqual(end.attribute(key, at: index, effectiveRange: nil) as? NSObject,
                                   atOnce.attribute(key, at: index, effectiveRange: nil) as? NSObject, "\(key.rawValue) at \(index)")
                }
            }
        }
    }

    func testOnlyRepliesFromAnLLMAreRead() {
        let model = TranslationPopupModel(original: "Let QN be", target: .vietnamese)
        model.setTranslation("Gọi $Q_N$")
        model.finishTranslation()
        XCTAssertEqual(model.result.plain, "Gọi QN")
        model.usesPrompt = false
        XCTAssertEqual(model.result.plain, "Gọi $Q_N$")
        let latex = TranslationPopupModel(original: "Let $Q_N$ be", target: .vietnamese)
        latex.setTranslation("Gọi $Q_N$")
        latex.finishTranslation()
        XCTAssertEqual(latex.result.plain, "Gọi $Q_N$")
    }

    func testACachedTranslationLooksTheSame() async throws {
        let provider = SymbolProvider(reply: "Gọi $Q_N$ là số \(UUID().uuidString)")
        TranslationService.shared.providerOverride = provider
        defer { TranslationService.shared.providerOverride = nil }
        var results: [String] = []
        for _ in 0..<2 {
            let model = TranslationPopupModel(original: "Let QN be a number", target: .vietnamese)
            for try await event in TranslationService.shared.stream(text: model.original, from: .english, to: .vietnamese) {
                if case .delta(let delta) = event { model.appendTranslation(delta) }
                if case .replace(let text) = event { model.setTranslation(text) }
            }
            model.finishTranslation()
            XCTAssertEqual(model.result.attributed(fontSize: 14, color: .black).string.prefix(6), "Gọi QN")
            results.append(model.translation)
        }
        XCTAssertEqual(provider.count, 1, "the second one came from the cache")
        XCTAssertEqual(results[0], results[1])
    }
}

@MainActor
final class SymbolCopyTests: XCTestCase {
    private let source = SymbolSource("Let QN and x2 be numbers")
    private let pasteboard = NSPasteboard(name: .init("symbols-\(UUID().uuidString)"))
    private var pasted: String? { pasteboard.string(forType: .string) }
    private var html: String? { pasteboard.string(forType: .html) }
    private var rtf: String? { pasteboard.data(forType: .rtf).map { String(decoding: $0, as: UTF8.self) } }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        TextReplacer.replacementOverride = nil
        TranslationService.shared.providerOverride = nil
        RewriteTarget.currentOverride = nil
        PopupController.shared.close()
    }

    /// Only for this process: other test classes read the real settings at the same time.
    private func with(_ settings: [String: Any], _ work: () async throws -> Void) async rethrows {
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging(settings) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        try await work()
    }

    private func checkRTF(line: UInt = #line) throws {
        let text = try XCTUnwrap(NSAttributedString(rtf: XCTUnwrap(pasteboard.data(forType: .rtf)), documentAttributes: nil), line: line)
        func attributes(_ character: String) -> [NSAttributedString.Key: Any] {
            text.attributes(at: (text.string as NSString).range(of: character).location, effectiveRange: nil)
        }
        XCTAssertEqual(attributes("N")[.superscript] as? Int, -1, line: line)
        XCTAssertEqual(attributes("2")[.superscript] as? Int, 1, line: line)
        // Word and Pages make the script small themselves.
        XCTAssertEqual((attributes("N")[.font] as? NSFont)?.pointSize, (attributes("Q")[.font] as? NSFont)?.pointSize, line: line)
        XCTAssertNil(attributes("G")[.superscript], line: line)
    }

    func testMarkdownKeepsScriptsInHTMLAndRTF() throws {
        let text = FormattedText(string: "- **Gọi** $Q_N$ < $x^2$", isMarkdown: true, source: source)
        text.write(to: pasteboard)
        XCTAssertEqual(pasted, "- Gọi QN < x2")
        XCTAssertEqual(html, "<meta charset=\"utf-8\"><ul><li><strong>Gọi</strong> Q<sub>N</sub> &lt; x<sup>2</sup></li></ul>")
        try checkRTF()
        text.write(to: pasteboard, plainOnly: true)
        XCTAssertEqual(pasted, "- Gọi QN < x2")
        XCTAssertNil(html)
        XCTAssertNil(rtf)
    }

    func testPlainTextWithScriptsIsCopiedWithThem() async throws {
        let text = FormattedText(string: "Gọi $Q_N$\n    và $x^2$", source: source)
        try await with([AppSettings.Keys.keepsFormatting: true]) {
            text.write(to: pasteboard)
            XCTAssertEqual(pasted, "Gọi QN\n    và x2")
            XCTAssertEqual(html, "<meta charset=\"utf-8\">Gọi Q<sub>N</sub><br>\u{A0}\u{A0}\u{A0}\u{A0}và x<sup>2</sup>")
            try checkRTF()
        }
        await with([AppSettings.Keys.keepsFormatting: false]) {
            text.write(to: pasteboard)
            XCTAssertEqual(pasted, "Gọi QN\n    và x2")
            XCTAssertNil(html)
            XCTAssertNil(rtf)
        }
        // Nothing to gain without a script.
        FormattedText(string: "Gọi $N$ \\(\\alpha\\)", source: source).write(to: pasteboard)
        XCTAssertEqual(pasted, "Gọi N α")
        XCTAssertNil(html)
    }

    func testCopyingAPartOfThePopup() async throws {
        let source = try XCTUnwrap(SymbolSource("Let QN be"))
        for isMarkdown in [false, true] {
            let text = FormattedText(string: "Gọi $Q_N$, $z_K$ và $x^2$ nhé", isMarkdown: isMarkdown, source: source).attributed(fontSize: 14, color: .white)
            XCTAssertEqual(text.string, "Gọi QN, zK và x2 nhé")
            func copy(_ part: String) -> String? {
                FormattedText.write((text.string as NSString).range(of: part), of: text, to: pasteboard, keepsFormatting: true)
                return pasted
            }
            XCTAssertEqual(copy("QN, zK và x2"), "QN, z_K và x^2", "the source's form, or without $ and braces")
            try checkRTFColor()
            XCTAssertEqual(copy("i QN"), "i QN")
            XCTAssertEqual(copy("K và x"), "K và x", "half a formula is copied as seen")
            XCTAssertEqual(copy("Gọi"), "Gọi")
            FormattedText.write((text.string as NSString).range(of: "zK"), of: text, to: pasteboard, keepsFormatting: false)
            XCTAssertEqual(pasted, "z_K")
            XCTAssertNil(rtf)
        }
    }

    private func checkRTFColor() throws {
        let text = try XCTUnwrap(NSAttributedString(rtf: XCTUnwrap(pasteboard.data(forType: .rtf)), documentAttributes: nil))
        XCTAssertNil(text.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(text.attribute(.superscript, at: 1, effectiveRange: nil) as? Int, -1)
    }

    /// The source was plain, so only plain text goes back.
    func testReplacingPlainTextPastesPlainText() async {
        var seen: [NSPasteboard.PasteboardType] = [], text: String?
        await TextReplacer.replace(with: .init(string: "Gọi $Q_N$", source: source), selectAll: false, pasteboard: pasteboard, press: { _ in
            seen = self.pasteboard.types ?? []
            text = self.pasted
            return true
        })
        XCTAssertEqual(text, "Gọi QN")
        XCTAssertFalse(seen.contains(.html) || seen.contains(.rtf))
    }

    func testDirectRewriteNeverPastesLaTeX() async {
        var pastes: [String] = []
        TextReplacer.replacementOverride = { text, _ in pastes.append(text) }
        let field = AXUIElementCreateApplication(1001)
        RewriteTarget.currentOverride = { RewriteTarget(processID: 1, field: field) }
        for (original, reply, expected) in [
            ("Gọi QN là số quý", "Let $Q_N$ be \\(K_{max}\\)", "Let QN be K_max"),
            ("Gọi $Q_N$ là số quý", "Let $Q_N$ be", "Let $Q_N$ be"),
            ("Giá là 5 đô", "It costs $5 or US$6", "It costs $5 or US$6")
        ] {
            TranslationService.shared.providerOverride = SymbolProvider(reply: reply)
            let capture = RewriteCapture(text: original, document: nil, isWholeField: true, element: nil, selectedRange: nil, method: .accessibility)
            await with([AppSettings.Keys.rewritePreview: false]) {
                await TriggerController.shared.startRewrite {
                    await TriggerController.shared.rewrite(capture, in: RewriteTarget.current(), action: .foreignReplace, requestID: $0)
                }.value
            }
            XCTAssertEqual(pastes.last, expected)
        }
        XCTAssertEqual(pastes.count, 3)
    }

    func testServicesNeverReturnLaTeX() async throws {
        TranslationService.shared.providerOverride = SymbolProvider(reply: "Let $Q_N$ be")
        pasteboard.clearContents()
        pasteboard.setString("Gọi QN là số", forType: .string)
        var error: NSString = ""
        SystemServiceProvider.shared.translateSelection(pasteboard, userData: "", error: &error)
        for _ in 0..<100 where pasted == "Gọi QN là số" { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(pasted, "Let QN be")
    }
}

/// Which rule about symbols goes with which request.
@MainActor
final class SymbolRuleTests: XCTestCase {
    private let provider = SymbolProvider(reply: "Gọi $Q_N$ là số")

    override func setUp() async throws { TranslationService.shared.providerOverride = provider }
    override func tearDown() async throws { TranslationService.shared.providerOverride = nil }

    private func translate(_ text: String, document: RichDocument? = nil, joinsLines: Bool) async throws {
        for try await _ in TranslationService.shared.stream(text: text, document: document, from: .english, to: .vietnamese, joinsLines: joinsLines) {}
    }

    func testOnlyReadingTextWithoutLaTeXMayAddScripts() async throws {
        let id = UUID().uuidString.prefix(8)
        for (text, joinsLines, mayAdd) in [
            ("Let QN be \(id)", true, true), ("Let QN be \(id)", false, false),
            ("Let $Q_N$ be \(id)", true, false), ("Let $Q_N$ be \(id)", false, false)
        ] {
            try await translate(text, joinsLines: joinsLines)
            XCTAssertEqual(provider.last?.symbolRule, mayAdd ? TranslationPrompt.lostScriptsRule : TranslationPrompt.strictSymbolRule, text)
        }
        _ = try await TranslationService.shared.translateFully(text: "Fully QN \(id)", from: .english, to: .vietnamese)
        XCTAssertEqual(provider.last?.symbolRule, TranslationPrompt.strictSymbolRule, "⌥R and Services")
    }

    /// Small models on this Mac haven't been measured.
    func testOnlyCloudModelsRestoreScripts() async throws {
        XCTAssertTrue(OpenAIProvider(baseURL: "https://example.com/v1", apiKey: "", model: "m").restoresScripts)
        XCTAssertFalse(OpenAIProvider(baseURL: "http://127.0.0.1:1234/v1", apiKey: "", model: "m").restoresScripts)
        for model in ["qwen2.5:3b", "gpt-oss:120b-cloud"] {
            XCTAssertFalse(OllamaProvider(baseURL: "http://127.0.0.1:11434", model: model).restoresScripts)
        }
        let local = SymbolProvider(reply: "Gọi QN là số", restoresScripts: false)
        TranslationService.shared.providerOverride = local
        try await translate("Let QN be \(UUID().uuidString.prefix(8))", joinsLines: true)
        XCTAssertEqual(local.last?.symbolRule, TranslationPrompt.strictSymbolRule)
    }

    func testTheTwoRulesNeverShareACachedResult() async throws {
        let text = "Let QN be \(UUID().uuidString.prefix(8))"
        let document = RichDocument(blocks: [.init(kind: .heading(1), spans: [.init(text: text)])])
        for document in [nil, document] {
            let before = provider.count
            for joinsLines in [true, false, true, false] { try await translate(text, document: document, joinsLines: joinsLines) }
            let first = provider.count
            XCTAssertGreaterThanOrEqual(first - before, 2)
            for joinsLines in [true, false] { try await translate(text, document: document, joinsLines: joinsLines) }
            XCTAssertEqual(provider.count, first, "both are cached by now")
        }
    }

    func testThePromptHasExactlyOneSymbolRule() {
        for rule in [TranslationPrompt.strictSymbolRule, TranslationPrompt.lostScriptsRule] {
            let prompt = TranslationPrompt.system(target: .vietnamese, source: .english, symbolRule: rule)
            for other in [TranslationPrompt.strictSymbolRule, TranslationPrompt.lostScriptsRule] {
                XCTAssertEqual(prompt.contains(other), other == rule)
            }
        }
    }
}

private final class SymbolProvider: TranslationProvider {
    let id = "symbols-\(UUID().uuidString)"
    let usesPrompt = true
    private(set) var count = 0
    private(set) var last: TranslationRequest?
    private let reply: String
    let restoresScripts: Bool
    init(reply: String, restoresScripts: Bool = true) { (self.reply, self.restoresScripts) = (reply, restoresScripts) }

    func stream(_ request: TranslationRequest) -> AsyncThrowingStream<String, Error> {
        count += 1
        last = request
        return AsyncThrowingStream { $0.yield(self.reply); $0.finish() }
    }
}
