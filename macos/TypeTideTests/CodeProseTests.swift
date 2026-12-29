import XCTest
@testable import TypeTide

nonisolated func codeProseSamples(_ name: String) throws -> [(name: String, text: String)] {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name).txt")
    return try String(contentsOf: file, encoding: .utf8).split(separator: "##### ").map { part in
        let end = part.firstIndex(of: "\n")!
        return (String(part[..<end]), String(part[part.index(after: end)...]).trimmingCharacters(in: .newlines))
    }
}

final class CodeProseTests: XCTestCase {
    func testNoCodeIsTakenForProse() throws {
        let samples = try codeProseSamples("code-blocks")
        XCTAssertGreaterThanOrEqual(samples.count, 40)
        for sample in samples {
            XCTAssertFalse(CodeProse.isProse(sample.text), sample.name)
            // Most pages indent or number nothing, but a copied block may lose its first or last line.
            for part in [sample.text.components(separatedBy: "\n").dropFirst(), sample.text.components(separatedBy: "\n").dropLast()]
            where part.count > 2 && !sample.name.hasPrefix("prose mixed") && !["docstring", "latex", "yaml, folded text"].contains(sample.name) {
                XCTAssertFalse(CodeProse.isProse(part.joined(separator: "\n")), sample.name + ", a part")
            }
        }
    }

    func testProseIsRecognized() throws {
        let samples = try codeProseSamples("prose-blocks")
        XCTAssertGreaterThanOrEqual(samples.count, 20)
        for sample in samples { XCTAssertTrue(CodeProse.isProse(sample.text), sample.name) }
    }

    func testANamedLanguageIsCode() {
        let text = "Hãy viết câu trả lời ngắn gọn và dễ hiểu."
        for language in ["", "text", "markdown"] { XCTAssertTrue(CodeProse.isProse(text, language: language)) }
        for language in ["python", "sql", "yaml", "json", "bash"] { XCTAssertFalse(CodeProse.isProse(text, language: language)) }
    }
}
