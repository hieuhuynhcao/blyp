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
        for text in ["$\\frac{a}{b}$", "$x_{a_b}$", "$\\sqrt{x}$", "$Q_N + \\foo$", "$x^2^3$", "$x_$", "$x_{}$", "$$Q_N$$", "$Q_{N$",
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
            ("10 m$^2$", "10 m2", "10 m^2")
        ] { XCTAssertEqual(plain(latex, source: source), expected, "\(latex) from \(source)") }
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
