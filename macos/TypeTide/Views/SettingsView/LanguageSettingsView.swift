//
//  LanguageSettingsView.swift
//  TypeTide
//
//  Created by eevv on 10/10/25.
//


import SwiftUI

struct LanguageSettingsView: View {
    @State private var selectedLanguage = LanguageConfig.sourceLanguage
    @State private var selectedTargetLanguage = LanguageConfig.targetLanguage
    @State private var readDirection = AppSettings.readDirection
    @State private var rewriteDirection = AppSettings.rewriteDirection

    var body: some View {
        Form {
            Section {
                Picker(tr("Native language"), selection: $selectedLanguage) {
                    ForEach(Language.allCases) { language in
                        Text(language.displayName)
                            .tag(language)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: selectedLanguage) { _, newLanguage in
                    LanguageConfig.sourceLanguage = newLanguage
                }

                Picker(tr("Foreign language"), selection: $selectedTargetLanguage) {
                    ForEach(Language.allCases) { language in
                        Text(language.displayName)
                            .tag(language)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: selectedTargetLanguage) { _, newLanguage in
                    LanguageConfig.targetLanguage = newLanguage
                }

                if selectedLanguage == selectedTargetLanguage {
                    HStack(alignment: .top, spacing: 10) {
                        IconBadge(symbol: "exclamationmark.triangle.fill", color: .red, size: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Same language selected"))
                                .font(.callout.weight(.semibold))
                                .foregroundColor(.red)
                            Text(tr("Native and foreign are both %@. Translation won't do anything useful.", selectedLanguage.shortName))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    SettingsNote(text: tr("Blyp translates between %@ and %@. Make sure your AI model supports both.", selectedLanguage.shortName, selectedTargetLanguage.shortName))
                }
            } header: {
                SettingsSectionHeader(symbol: "globe", color: .green,
                                      title: tr("Languages"), subtitle: tr("Your native + foreign pair"))
            }

            Section {
                Picker(tr("Read (popup)"), selection: $readDirection) {
                    ForEach(TranslationDirection.allCases) { dir in
                        Text(dir.label(native: selectedLanguage, foreign: selectedTargetLanguage))
                            .tag(dir)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: readDirection) { _, newValue in
                    AppSettings.readDirection = newValue
                }

                Picker(tr("Rewrite (replace in place)"), selection: $rewriteDirection) {
                    ForEach(TranslationDirection.allCases) { dir in
                        Text(dir.label(native: selectedLanguage, foreign: selectedTargetLanguage))
                            .tag(dir)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: rewriteDirection) { _, newValue in
                    AppSettings.rewriteDirection = newValue
                }

                SettingsNote(text: tr("Auto detects the selected text's language and translates to the other one. Choose a fixed direction if you only ever translate one way, or if mixed-language text gets mis-detected."))
            } header: {
                SettingsSectionHeader(symbol: "arrow.left.arrow.right.circle.fill", color: .orange,
                                      title: tr("Translation Direction"), subtitle: tr("Per shortcut · auto or fixed"))
            }

        }
        .settingsPage(tr("Language"))
    }
}
