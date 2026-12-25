import SwiftUI
import Translation

/// Language-pack status for the configured pair. macOS shows its own download
/// confirmation; Blyp never downloads anything without this button.
struct AppleTranslationSettingsView: View {
    @AppStorage("sourceLanguage") private var nativeRaw = LanguageConfig.sourceLanguage.rawValue
    @AppStorage("targetLanguage") private var foreignRaw = LanguageConfig.targetLanguage.rawValue
    @State private var status: LanguageAvailability.Status?
    @State private var configuration: TranslationSession.Configuration?
    @State private var isDownloading = false
    @State private var error: String?

    private var native: Language { Language(rawValue: nativeRaw) ?? LanguageConfig.sourceLanguage }
    private var foreign: Language { Language(rawValue: foreignRaw) ?? LanguageConfig.targetLanguage }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent(tr("Languages"), value: "\(foreign.shortName) ↔ \(native.shortName)")
            if native == foreign {
                SettingsNote(text: tr("Choose two different languages in Language settings."), tint: .orange)
            } else if status == .installed {
                Label(tr("Ready for offline translation"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if status == .supported {
                HStack {
                    Button(isDownloading ? tr("Downloading…") : tr("Download Languages…")) { download() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isDownloading)
                    if isDownloading { ProgressView().controlSize(.small) }
                }
                SettingsNote(text: tr("macOS asks for confirmation, then downloads the language pack once. It is shared with the system Translate app."))
            } else if status != nil {
                SettingsNote(text: tr("Apple Translation doesn't support this pair. Use Ollama or an API backend."), tint: .orange)
            }
            if let error { SettingsNote(text: error, tint: .orange) }
            SettingsNote(text: tr("Translated on this Mac by macOS. No account or model needed."), symbol: "hand.raised.fill", tint: .green)
            SettingsNote(text: tr("Apple Translation isn't an LLM: it doesn't use prompts and supports the Faithful style only."))
        }
        .task(id: nativeRaw + foreignRaw) { await refresh() }
        .translationTask(configuration) { session in
            do { try await session.prepareTranslation() }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
            isDownloading = false
            await refresh()
        }
    }

    private func download() {
        error = nil
        isDownloading = true
        let source = AppleTranslation.locale(for: foreign), target = AppleTranslation.locale(for: native)
        if configuration?.source == source, configuration?.target == target {
            configuration?.invalidate()
        } else {
            configuration = .init(source: source, target: target)
        }
    }

    private func refresh() async {
        status = native == foreign ? nil : await AppleTranslation.status(from: foreign, to: native)
    }
}
