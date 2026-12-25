import Foundation

struct TranslationRoute: Equatable {
    let source: Language?
    let target: Language
}

enum TranslationRouting {
    static func resolve(
        text: String,
        mode: TranslationDirection,
        isWrite: Bool,
        native: Language,
        foreign: Language
    ) -> TranslationRoute {
        switch mode {
        case .nativeToForeign:
            return TranslationRoute(source: native, target: foreign)
        case .foreignToNative:
            return TranslationRoute(source: foreign, target: native)
        case .auto:
            let detected = Language.detect(in: text, native: native, foreign: foreign)
            // Reading a page that mixes both languages: a few native words must not turn it around.
            if !isWrite, detected == native, foreign != native, foreign.share(of: text, versus: native) >= 1.0 / 3 {
                return TranslationRoute(source: foreign, target: native)
            }
            let target: Language
            if detected == native {
                target = foreign
            } else if detected == foreign {
                target = native
            } else {
                target = isWrite ? foreign : native
            }
            return TranslationRoute(source: detected, target: target)
        }
    }
}
