import SwiftUI

struct PromptsSettingsView: View {
    @ObservedObject private var store = PromptStore.shared
    @ObservedObject private var llms = LLMProfileStore.shared
    @State private var editing: PromptTemplate?
    @State private var deleting: PromptTemplate?
    @State private var confirmsRestore = false

    var body: some View {
        Form {
            Section {
                if llms.defaultProfile.kind == .apple {
                    SettingsNote(text: tr("Apple Translation is the default. It isn't an LLM, so these prompts aren't used. Choose another default in LLMs, or switch in the popup."),
                                 symbol: "exclamationmark.triangle.fill", tint: .orange)
                }
                promptPicker(tr("Popup"), selection: $store.popupPromptID)
                promptPicker(tr("Rewrite and replace"), selection: $store.rewritePromptID)
                SettingsNote(text: tr("You can switch prompts for one translation in the popup. Rewrite has its own choice because its result is pasted into your text, and prompts like “Learn English” add a word list."))
            } header: {
                SettingsSectionHeader(symbol: "star.fill", color: .orange, title: tr("Default prompts"))
            }

            Section {
                ForEach(store.templates) { template in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(template.displayName)
                            Text(template.instructions)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        rowButton(tr("Edit"), "pencil", template) { editing = template }
                        rowButton(tr("Duplicate"), "plus.square.on.square", template) { store.duplicate(template) }
                        rowButton(tr("Delete"), "trash", template) { deleting = template }
                            .disabled(store.templates.count == 1)
                    }
                }
                HStack {
                    Button(tr("New Prompt…")) { editing = .init(id: UUID().uuidString, name: "", instructions: "") }
                    Spacer()
                    Button(tr("Restore Originals…")) { confirmsRestore = true }
                }
            } header: {
                SettingsSectionHeader(symbol: "text.quote", color: .orange, title: tr("Prompts"),
                                      subtitle: tr("How to translate: tone, terms and format"))
            }

            Section {
                DisclosureGroup(tr("Rules Blyp always adds")) {
                    Text(TranslationPrompt.fixedRules)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                SettingsNote(text: tr("These keep the model translating instead of answering the text. They're in English because the model receives them word for word, and can't be edited."))
            }
        }
        .settingsPage(tr("Prompts"))
        .sheet(item: $editing) { PromptEditor(template: $0) { store.save($0) } }
        .confirmationDialog(tr("Delete “%@”?", "\(deleting?.displayName ?? "")"), isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { template in
            Button(tr("Delete"), role: .destructive) { store.delete(template) }
            Button(tr("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("Restore the original prompts?"), isPresented: $confirmsRestore) {
            Button(tr("Restore")) { store.restoreBuiltIns() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Your edits to them are lost. Prompts you created stay."))
        }
    }

    private func promptPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(store.templates) { Text($0.displayName).tag($0.id) }
        }
    }

    private func rowButton(_ title: String, _ symbol: String, _ template: PromptTemplate,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel("\(title) \(template.displayName)")
    }
}

private struct PromptEditor: View {
    @State var template: PromptTemplate
    let save: (PromptTemplate) -> Void
    @Environment(\.dismiss) private var dismiss

    private var isValid: Bool {
        ![template.name, template.instructions].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(tr("Name"), text: $template.name)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $template.instructions)
                .font(.body)
                .frame(minHeight: 180)
                .padding(4)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                .accessibilityLabel(tr("Instructions"))
            Toggle(tr("Adds something after the translation, such as a word list"), isOn: $template.addsNotes)
            SettingsNote(text: tr("Variables: {{source_lang}} and {{target_lang}}. Say how to translate; Blyp adds the text itself and its own rules."))
            HStack {
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save")) { save(template); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
