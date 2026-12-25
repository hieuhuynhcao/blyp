import SwiftUI

struct PromptsSettingsView: View {
    @ObservedObject private var store = PromptStore.shared
    @AppStorage(AppSettings.Keys.backend) private var backendRaw = TranslationBackend.apple.rawValue
    @State private var editing: PromptTemplate?
    @State private var deleting: PromptTemplate?
    @State private var confirmsRestore = false

    var body: some View {
        Form {
            Section {
                if backendRaw == TranslationBackend.apple.rawValue {
                    SettingsNote(text: "Apple Translation is selected. It isn't an LLM, so these prompts aren't used. Choose Ollama or an API in Backend to use them.",
                                 symbol: "exclamationmark.triangle.fill", tint: .orange)
                }
                promptPicker("Popup", selection: $store.popupPromptID)
                promptPicker("Rewrite and replace", selection: $store.rewritePromptID)
                SettingsNote(text: "You can switch prompts for one translation in the popup. Rewrite has its own choice because its result is pasted into your text, and prompts like “Học tiếng Anh” add a word list.")
            } header: {
                SettingsSectionHeader(symbol: "star.fill", color: .orange, title: "Default prompts")
            }

            Section {
                ForEach(store.templates) { template in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(template.name)
                            Text(template.instructions)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        rowButton("Edit", "pencil", template) { editing = template }
                        rowButton("Duplicate", "plus.square.on.square", template) { store.duplicate(template) }
                        rowButton("Delete", "trash", template) { deleting = template }
                            .disabled(store.templates.count == 1)
                    }
                }
                HStack {
                    Button("New Prompt…") { editing = .init(id: UUID().uuidString, name: "", instructions: "") }
                    Spacer()
                    Button("Restore Originals…") { confirmsRestore = true }
                }
            } header: {
                SettingsSectionHeader(symbol: "text.quote", color: .orange, title: "Prompts",
                                      subtitle: "How to translate: tone, terms and format")
            }

            Section {
                DisclosureGroup("Rules Blyp always adds") {
                    Text(TranslationPrompt.fixedRules)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                SettingsNote(text: "These keep the model translating instead of answering the text. They can't be edited.")
            }
        }
        .settingsPage("Prompts")
        .sheet(item: $editing) { PromptEditor(template: $0) { store.save($0) } }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { template in
            Button("Delete", role: .destructive) { store.delete(template) }
        }
        .confirmationDialog("Restore the three original prompts?", isPresented: $confirmsRestore) {
            Button("Restore") { store.restoreBuiltIns() }
        } message: {
            Text("Your edits to them are lost. Prompts you created stay.")
        }
    }

    private func promptPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(store.templates) { Text($0.name).tag($0.id) }
        }
    }

    private func rowButton(_ title: String, _ symbol: String, _ template: PromptTemplate,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel("\(title) \(template.name)")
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
            TextField("Name", text: $template.name)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $template.instructions)
                .font(.body)
                .frame(minHeight: 180)
                .padding(4)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                .accessibilityLabel("Instructions")
            Toggle("Adds something after the translation, such as a word list", isOn: $template.addsNotes)
            SettingsNote(text: "Variables: {{source_lang}} and {{target_lang}}. Say how to translate; Blyp adds the text itself and its own rules.")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(template); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
