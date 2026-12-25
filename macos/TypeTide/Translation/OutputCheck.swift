import Foundation

/// Spots replies that can't be a full translation, such as an exam question that was answered.
/// Deliberately lenient: a false alarm on a good translation is worse than a missed odd case.
nonisolated enum OutputCheck {
    /// Shorter sources vary too much in length between languages to judge.
    private static let minimumSourceLength = 40.0
    private static let minimumLengthRatio = 0.3
    private static let minimumSourceLines = 3

    static func looksIncomplete(source: String, output: String) -> Bool {
        let sourceLength = length(source)
        if sourceLength >= minimumSourceLength, length(output) < sourceLength * minimumLengthRatio { return true }
        let sourceLines = lines(source)
        return sourceLines >= minimumSourceLines && lines(output) * 2 < sourceLines
    }

    /// Visible characters; a CJK character carries about as much as 2.5 letters.
    private static func length(_ text: String) -> Double {
        text.unicodeScalars.reduce(0) { total, scalar in
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .nonspacingMark { return total }
            return total + (scalar.properties.isIdeographic ? 2.5 : 1)
        }
    }

    private static func lines(_ text: String) -> Int {
        text.split(whereSeparator: \.isNewline)
            .filter { !$0.allSatisfy(\.isWhitespace) }
            .count
    }
}
