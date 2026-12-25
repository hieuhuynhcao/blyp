//
//  LanguageConfig.swift
//  TypeTide
//
//  语言配置 - 定义支持的检测语言
//

import Foundation
import NaturalLanguage

/// 通用语言类型（用于检测和目标翻译）
/// Keep the picker, detection and prompt names aligned on both platforms.
enum Language: String, CaseIterable, Identifiable {
    case english = "en"
    case chinese = "zh"
    case hindi = "hi"
    case spanish = "es"
    case french = "fr"
    case arabic = "ar"
    case bengali = "bn"
    case russian = "ru"
    case portuguese = "pt"
    case indonesian = "id"
    case vietnamese = "vi"

    var id: String { rawValue }

    /// The language's own name.
    var shortName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        case .hindi: return "हिन्दी"
        case .spanish: return "Español"
        case .french: return "Français"
        case .arabic: return "العربية"
        case .bengali: return "বাংলা"
        case .russian: return "Русский"
        case .portuguese: return "Português"
        case .indonesian: return "Bahasa Indonesia"
        case .vietnamese: return "Tiếng Việt"
        }
    }

    /// Its own name, followed by its name in the interface language.
    var displayName: String {
        let translated = tr(promptName)
        return shortName.lowercased() == translated.lowercased() ? shortName : "\(shortName) (\(translated))"
    }

    /// English, because the prompts are in English.
    var promptName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "Chinese"
        case .hindi: return "Hindi"
        case .spanish: return "Spanish"
        case .french: return "French"
        case .arabic: return "Arabic"
        case .bengali: return "Bengali"
        case .russian: return "Russian"
        case .portuguese: return "Portuguese"
        case .indonesian: return "Indonesian"
        case .vietnamese: return "Vietnamese"
        }
    }

    /// 用 NaturalLanguage 检测文本的主语言，映射到支持的语言之一。
    /// 文本为空、无法判断、或不在支持集合内时返回 nil（交由调用方走兜底方向）。
    static func detect(in text: String) -> Language? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        return recognizer.dominantLanguage.flatMap { Language(detected: $0) }
    }

    /// Short text is often taken for a language Blyp doesn't have ("hi my name is Hieu" for Dutch).
    /// Unless macOS is sure of that, pick the likelier of the user's own two languages.
    static func detect(in text: String, native: Language, foreign: Language) -> Language? {
        if let language = detect(in: text) { return language }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value < 0.9 else { return nil }
        recognizer.reset()
        recognizer.languageConstraints = [native.recognized, foreign.recognized]
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { Language(detected: $0) }
    }

    private init?(detected: NLLanguage) {
        switch detected {
        case .english: self = .english
        case .simplifiedChinese, .traditionalChinese: self = .chinese
        case .hindi: self = .hindi
        case .spanish: self = .spanish
        case .french: self = .french
        case .arabic: self = .arabic
        case .bengali: self = .bengali
        case .russian: self = .russian
        case .portuguese: self = .portuguese
        case .indonesian: self = .indonesian
        case .vietnamese: self = .vietnamese
        default: return nil
        }
    }

    // MARK: Mixed text

    private static func sentences(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let line = String(line), tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = line
            return tokenizer.tokens(for: line.startIndex..<line.endIndex).map { String(line[$0]) }
        }
    }

    private static func letterCount(_ text: String) -> Int { text.count(where: \.isLetter) }

    private var recognized: NLLanguage { self == .chinese ? .simplifiedChinese : NLLanguage(rawValue) }

    /// How much of the text, by letters, is in sentences of this language rather than `other` (0...1).
    func share(of text: String, versus other: Language) -> Double {
        var own = 0, total = 0
        for sentence in Self.sentences(in: text) {
            let count = Self.letterCount(sentence)
            guard count > 0 else { continue }
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = [recognized, other.recognized]
            recognizer.processString(sentence)
            total += count
            if recognizer.dominantLanguage == recognized { own += count }
        }
        return total == 0 ? 0 : Double(own) / Double(total)
    }

    /// The main language among the sentences that aren't in this one; nil when all of them are.
    func mainOtherLanguage(in text: String) -> Language? {
        var counts: [Language: Int] = [:]
        for sentence in Self.sentences(in: text) {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sentence)
            guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.6,
                  let language = Language(detected: best.key), language != self else { continue }
            counts[language, default: 0] += Self.letterCount(sentence)
        }
        return counts.max { $0.value < $1.value }?.key
    }
}

/// 翻译方向模式（读 ⌥D / 写 ⌥R 各自独立配置）
enum TranslationDirection: String, CaseIterable, Identifiable {
    case auto              // 自动双向：检测选中文字语言，在母语/外语间互译
    case nativeToForeign   // 固定：母语 → 外语（跳过检测）
    case foreignToNative   // 固定：外语 → 母语（跳过检测）

    var id: String { rawValue }

    /// 依据当前配置的母语 / 外语生成可读标签
    func label(native: Language, foreign: Language) -> String {
        switch self {
        case .auto: return tr("Auto · bidirectional")
        case .nativeToForeign: return "\(native.shortName) → \(foreign.shortName)"
        case .foreignToNative: return "\(foreign.shortName) → \(native.shortName)"
        }
    }
}

/// 语言检测配置管理器
struct LanguageConfig {
    /// 用户选择的源语言（检测语言）
    static var sourceLanguage: Language {
        get {
            if let savedLang = UserDefaults.standard.string(forKey: "sourceLanguage"),
               let language = Language(rawValue: savedLang) {
                return language
            }
            return .vietnamese
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "sourceLanguage")
        }
    }

    /// 用户选择的目标语言（翻译到）
    static var targetLanguage: Language {
        get {
            if let savedLang = UserDefaults.standard.string(forKey: "targetLanguage"),
               let language = Language(rawValue: savedLang) {
                return language
            }
            return .english // 默认为英语
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "targetLanguage")
        }
    }
}
