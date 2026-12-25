//
//  BehaviorSettingsView.swift
//  TypeTide
//
//  触发与改写行为设置。
//

import SwiftUI

struct BehaviorSettingsView: View {
    @AppStorage(AppSettings.Keys.backend) private var backendRaw = TranslationBackend.apple.rawValue
    @AppStorage(AppSettings.Keys.selectionTrigger) private var selectionRaw = SelectionTrigger.none.rawValue
    @AppStorage(AppSettings.Keys.rewritePreview) private var rewritePreview = false
    @AppStorage(AppSettings.Keys.rewriteStyle) private var rewriteStyleRaw = RewriteStyle.faithful.rawValue

    @AppStorage(AppSettings.Keys.keepsFormatting) private var keepsFormatting = true

    var body: some View {
        Form {
            Section {
                Picker("After selecting text", selection: $selectionRaw) {
                    ForEach(SelectionTrigger.allCases) { t in
                        Text(t.displayName).tag(t.rawValue)
                    }
                }
                .onChange(of: selectionRaw) { _, _ in
                    TriggerController.shared.applyEnabledState()
                }
                SettingsNote(text: "“Show floating icon” pops a small button next to your selection; “Auto-translate” shows the translation immediately. The shortcut always works regardless.")

            } header: {
                SettingsSectionHeader(symbol: "text.viewfinder", color: .blue,
                                      title: "Selection translation", subtitle: "Choose what happens after selecting text")
            }

            Section {
                Toggle("Keep formatting", isOn: $keepsFormatting)
                SettingsNote(text: keepsFormatting
                             ? "Keeps paragraphs, lists, headings, tables, bold, italic and links. To read them, Blyp briefly copies your selection with ⌘C, then restores your clipboard. Code and URLs aren’t translated."
                             : "Blyp reads and pastes plain text only.")
            } header: {
                SettingsSectionHeader(symbol: "textformat", color: .indigo, title: "Formatting")
            }

            Section {
                Toggle(isOn: $rewritePreview) {
                    SettingsLabel(symbol: "eye.fill", color: .teal, title: "Preview before replacing")
                }
                SettingsNote(text: rewritePreview
                             ? "Rewrite shows the result in a popup; click Replace to apply."
                             : "Rewrite replaces the text in place immediately (undo with ⌘Z).")

                Picker("Style", selection: $rewriteStyleRaw) {
                    ForEach(RewriteStyle.allCases) { s in
                        Text(s.displayName).tag(s.rawValue)
                    }
                }
                if backendRaw == TranslationBackend.apple.rawValue {
                    SettingsNote(text: "Apple Translation supports the Faithful style only. Select Faithful here, or choose Ollama/API in Backend for other styles.", tint: .orange)
                }
            } header: {
                SettingsSectionHeader(symbol: "pencil.and.outline", color: .purple,
                                      title: "Rewrite & replace", subtitle: "Control preview and writing style")
            }
        }
        .settingsPage("Behavior")
    }
}
