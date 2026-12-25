import SwiftUI

struct LLMSettingsView: View {
    @ObservedObject private var store = LLMProfileStore.shared
    @State private var editing: LLMProfile?
    @State private var deleting: LLMProfile?
    @State private var keychainFailed = false

    var body: some View {
        Form {
            Section {
                Picker("Default LLM", selection: $store.defaultID) {
                    ForEach(store.profiles) { Text($0.label).tag($0.id) }
                }
                SettingsNote(text: "Used for every new translation, and for Rewrite. You can switch for one translation in the popup. If an LLM fails, Blyp shows the error; it never switches to another one by itself.")
                ConnectionTest { TranslationService.shared.provider() }
                    .id(store.defaultProfile)
            } header: {
                SettingsSectionHeader(symbol: "star.fill", color: .teal, title: "Default")
            }

            Section {
                ForEach(store.profiles) { profile in
                    HStack(spacing: 10) {
                        Image(systemName: profile.isOnDevice ? "laptopcomputer" : "cloud")
                            .foregroundStyle(profile.isOnDevice ? .green : .indigo)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.label)
                            Text(detail(profile)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if profile.kind != .apple {
                            rowButton("Edit", "pencil", profile) { editing = profile }
                            rowButton("Delete", "trash", profile) { deleting = profile }
                        }
                    }
                }
                Menu("Add LLM") {
                    ForEach(LLMPreset.all) { preset in
                        Button(preset.name) { editing = preset.newProfile() }
                    }
                }
                .fixedSize()
                SettingsNote(
                    text: "“Cloud” means the text you translate is sent to that service. Avoid it for passwords, private messages or other sensitive text.",
                    symbol: "exclamationmark.shield.fill", tint: .orange
                )
            } header: {
                SettingsSectionHeader(symbol: "server.rack", color: .teal, title: "LLMs")
            }

            Section { AppleTranslationSettingsView() } header: {
                SettingsSectionHeader(symbol: "cpu", color: .green, title: "Apple Translation", subtitle: "Runs privately on this Mac")
            }
        }
        .settingsPage("LLMs")
        .sheet(item: $editing) { profile in
            LLMEditor(profile: profile, key: store.key(for: profile))
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { profile in
            Button("Delete", role: .destructive) { keychainFailed = !store.delete(profile) }
        } message: { _ in
            Text("Its API key is removed from the Keychain too.")
        }
        .alert("The Keychain refused to delete the API key, so nothing was deleted.", isPresented: $keychainFailed) {}
    }

    private func detail(_ profile: LLMProfile) -> String {
        guard profile.kind != .apple else { return "Built into macOS, not an LLM" }
        let model = profile.model.isEmpty ? "No model" : profile.model
        return "\(model) — \(URL(string: profile.baseURL)?.host() ?? profile.baseURL)"
    }

    private func rowButton(_ title: String, _ symbol: String, _ profile: LLMProfile, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel("\(title) \(profile.name)")
    }
}

private struct LLMEditor: View {
    @State var profile: LLMProfile
    @State var key: String
    @State private var models: [String] = []
    @State private var isLoadingModels = false
    @State private var keychainFailed = false
    @Environment(\.dismiss) private var dismiss

    private var urlProblem: String? {
        do { _ = try Endpoint.url(profile.baseURL, path: ""); return nil }
        catch { return (error as? TranslationError)?.errorDescription }
    }
    private var isValid: Bool {
        urlProblem == nil && ![profile.name, profile.model].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $profile.name)
                Picker("Type", selection: $profile.kind) {
                    Text(TranslationBackend.ollama.displayName).tag(TranslationBackend.ollama)
                    Text(TranslationBackend.openai.displayName).tag(TranslationBackend.openai)
                }
                TextField("Base URL", text: $profile.baseURL, prompt: Text(verbatim: "https://…/v1"))
                if !profile.baseURL.isEmpty, let urlProblem { SettingsNote(text: urlProblem, tint: .orange) }
                if profile.kind == .openai {
                    SecureField("API key", text: $key)
                    SettingsNote(text: Endpoint.isLoopback(profile.baseURL) ? "Optional for a server on this Mac. Stored in the Keychain."
                                                                            : "Stored in the Keychain.")
                }
                TextField("Model", text: $profile.model, prompt: Text("Name as the service writes it"))
                if profile.kind == .ollama { ollamaModels }

                Toggle("Set temperature", isOn: .init(
                    get: { profile.temperature != nil }, set: { profile.temperature = $0 ? 0.3 : nil }))
                if let temperature = profile.temperature {
                    HStack {
                        Slider(value: .init(get: { temperature }, set: { profile.temperature = ($0 * 10).rounded() / 10 }), in: 0...1)
                            .accessibilityLabel("Temperature")
                        Text(temperature, format: .number.precision(.fractionLength(1))).monospacedDigit()
                    }
                }
                SettingsNote(text: "Lower is more literal and consistent. Turn it off if the model reports that temperature isn’t supported.")
                ConnectionTest { LLMProfileStore.provider(for: trimmed, key: trimmedKey) }
                    .id(profile)
                    .disabled(!isValid)
            }
            .formStyle(.grouped)
            HStack {
                Label(profile.place, systemImage: profile.isOnDevice ? "laptopcomputer" : "cloud")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if LLMProfileStore.shared.save(trimmed, key: trimmedKey) { dismiss() } else { keychainFailed = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding(16)
        }
        .frame(width: 520, height: 560)
        .alert("The Keychain refused the API key, so nothing was saved.", isPresented: $keychainFailed) {}
        .task(id: profile.kind) { if profile.kind == .ollama { await loadModels() } }
    }

    private var trimmed: LLMProfile {
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.baseURL = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return profile
    }
    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder
    private var ollamaModels: some View {
        HStack {
            if models.isEmpty {
                SettingsNote(text: isLoadingModels ? "Checking Ollama…" : "Ollama isn’t responding, or has no translation model. Start it or run `ollama pull <model>`, then refresh.")
            } else {
                let recommended = OllamaModelResolver.recommendation(from: models)?.model
                Menu("Installed models") {
                    ForEach(models, id: \.self) { model in
                        Button(model == recommended ? "\(model) · Recommended for this Mac" : model) { profile.model = model }
                    }
                }
                .fixedSize()
            }
            Spacer()
            Button("Refresh") { Task { await loadModels() } }.disabled(isLoadingModels)
        }
    }

    private func loadModels() async {
        isLoadingModels = true
        defer { isLoadingModels = false }
        // Embedding models can't translate.
        models = await OllamaModelResolver.installedModels(baseURL: profile.baseURL).filter { model in
            !["embed", "bge", "minilm"].contains { model.lowercased().contains($0) }
        }
    }
}

/// Translates one fixed sentence; never the clipboard or a selection.
private struct ConnectionTest: View {
    let provider: () -> TranslationProvider
    @State private var isTesting = false
    @State private var result: BackendHealthResult?

    var body: some View {
        HStack {
            Button(isTesting ? "Testing…" : "Test Connection") {
                Task {
                    isTesting = true
                    result = await BackendHealthChecker.check(provider())
                    isTesting = false
                }
            }
            .disabled(isTesting)
            Spacer()
            if let result {
                StatusPill(text: result.isSuccess ? "Ready · \(result.totalMilliseconds) ms" : "Needs attention",
                           style: result.isSuccess ? .success : .warning)
            }
        }
        if let result, !result.isSuccess {
            SettingsNote(text: result.message, symbol: "wrench.and.screwdriver.fill", tint: .orange)
        }
    }
}
