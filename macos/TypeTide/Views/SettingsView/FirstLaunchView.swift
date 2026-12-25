import SwiftUI

/// The introduction: what Blyp does, the three checks it needs, and how to start.
struct FirstLaunchView: View {
    /// Kept by the caller, so visiting another section doesn't lose the place.
    @Binding var page: Int
    let openSection: (PreferencesSection) -> Void
    let finish: () -> Void

    @AppStorage(AppLanguage.key) private var language = AppLanguage.vietnamese.rawValue
    @AppStorage(AppSettings.Keys.selectionTrigger) private var selectionRaw = SelectionTrigger.none.rawValue
    @ObservedObject private var llms = LLMProfileStore.shared
    @State private var hasPermission = AccessibilityPermission.isGranted
    @State private var backendResult: BackendHealthResult?
    @State private var isTestingBackend = false
    @State private var readStatus = TriggerController.shared.readShortcutStatus
    @State private var rewriteStatus = TriggerController.shared.rewriteShortcutStatus

    private var shortcutsReady: Bool { TriggerController.shared.shortcutsReady }
    private var backendReady: Bool { backendResult?.isSuccess == true }
    private var completedSteps: Int { [hasPermission, backendReady, shortcutsReady].filter { $0 }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch page {
                case 0: welcome
                case 1: setup
                default: start
                }
            }
            .padding(28)
            .frame(maxWidth: 680, alignment: .leading)
        }
        .id(page)   // each page starts at the top
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    Button(tr("Skip"), action: finish).opacity(page < 2 ? 1 : 0).disabled(page == 2)
                    Spacer(minLength: 12)
                    Text(tr("Step %@ of 3", "\(page + 1)")).font(.caption).foregroundStyle(.secondary)
                    if page > 0 { Button(tr("Back")) { page -= 1 } }
                    Button(page < 2 ? tr("Continue") : tr("Start Using Blyp")) { if page < 2 { page += 1 } else { finish() } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .background(.bar)
        }
        .tint(Theme.accent)
        .task {
            // Poll only while the setup view is visible; never re-prompt while polling.
            while !Task.isCancelled {
                recheck()
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
        .onChange(of: llms.defaultProfile) { _, _ in backendResult = nil }
    }

    // MARK: Pages

    @ViewBuilder
    private var welcome: some View {
        heading(tr("Welcome to Blyp"), tr("Translate the text you select, in any app, without leaving it."))
        Picker(tr("App language"), selection: $language) {
            ForEach(AppLanguage.allCases) { Text($0.name).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        point("text.magnifyingglass", .blue, tr("Read"),
              tr("Select text, then press %@. The translation appears in a small window next to it.", AppSettings.readShortcut?.displayString ?? "—"))
        point("arrow.left.arrow.right", .green, tr("Write"),
              tr("Type in your language, then press %@. Blyp replaces the text with its translation. Undo with ⌘Z.", AppSettings.rewriteShortcut?.displayString ?? "—"))
        point("server.rack", .teal, tr("Choose who translates"),
              tr("Apple Translation works on this Mac, free and private. You can add Ollama, or cloud LLMs such as Gemini and OpenAI with your own API key."))
    }

    @ViewBuilder
    private var setup: some View {
        heading(tr("Set up"), tr("Three checks. You can also finish them later in Settings."))
        HStack(spacing: 10) {
            ProgressView(value: Double(completedSteps), total: 3)
                .tint(Theme.accent)
            Text(tr("%@ of 3 complete", "\(completedSteps)"))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }

        setupRow(
            step: 1,
            title: tr("Accessibility permission"),
            detail: hasPermission ? tr("Granted") : tr("Required to read and replace text in other apps."),
            ready: hasPermission,
            action: {
                if hasPermission { recheck() }
                else { AccessibilityPermission.request() }
            },
            actionLabel: hasPermission ? tr("Recheck") : tr("Grant Permission")
        )

        if !hasPermission {
            AccessibilityHelpView()
        }

        setupRow(
            step: 2,
            title: tr("Default LLM"),
            detail: backendResult?.message ?? tr("Uses Apple Translation unless you choose another LLM. The test translates one sample sentence."),
            ready: backendReady,
            action: { Task { await testBackend() } },
            actionLabel: isTestingBackend ? tr("Testing…") : tr("Test Connection")
        )
        .disabled(isTestingBackend)

        if llms.defaultProfile.kind == .apple {
            AppleTranslationSettingsView()
        }

        setupRow(
            step: 3,
            title: tr("Global shortcuts"),
            detail: shortcutsReady
                ? shortcutSummary
                : tr("Set at least one shortcut; every shortcut you keep must be available and unique."),
            ready: shortcutsReady,
            action: {
                TriggerController.shared.applyEnabledState()
                recheck()
            },
            actionLabel: tr("Verify")
        )
        HStack {
            Button(tr("Configure LLMs")) { openSection(.llms) }
            Button(tr("Edit Shortcuts")) { openSection(.shortcuts) }
        }
        SettingsNote(text: tr("To come back here, choose General in the sidebar."))
    }

    @ViewBuilder
    private var start: some View {
        heading(tr("Try it"), tr("One minute is enough to learn it."))
        point("1.circle.fill", .blue, tr("Translate something"),
              tr("Open Notes or a web page, select a sentence and press %@.", AppSettings.readShortcut?.displayString ?? "—"))
        point("2.circle.fill", .blue, tr("Look around the window"),
              tr("At the top, change the language and prompt. At the bottom, change the LLM: “On this Mac” keeps your text here, “Cloud” sends it to that service."))
        point("3.circle.fill", .blue, tr("Prefer the mouse?"),
              tr("Turn this on to get a small button next to any text you select."))
        Toggle(tr("Show floating icon"), isOn: .init(
            get: { selectionRaw == SelectionTrigger.icon.rawValue },
            set: {
                selectionRaw = ($0 ? SelectionTrigger.icon : .none).rawValue
                TriggerController.shared.applyEnabledState()
            }))
            .padding(.leading, 44)
        point("menubar.rectangle", .purple, tr("Where to find Blyp"),
              tr("In the Dock and in the menu bar. Closing this window doesn’t quit it. Hide it from the Dock in General."))
        point("dollarsign.circle.fill", .mint, tr("Cloud LLMs can cost money"),
              tr("Usage in Settings shows the tokens and the estimated cost of each month."))
        SettingsNote(
            text: tr("Diagnostics stay on this Mac and never include selected text, translations, clipboard contents, app names, endpoint URLs, or credentials."),
            symbol: "hand.raised.fill",
            tint: .green
        )
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.largeTitle.bold())
                Text(detail).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func point(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func setupRow(
        step: Int,
        title: String,
        detail: String,
        ready: Bool,
        action: @escaping () -> Void,
        actionLabel: String
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(ready ? Theme.success : Theme.accentSoft)
                if ready {
                    Image(systemName: "checkmark").foregroundStyle(.white)
                } else {
                    Text("\(step)").font(.callout.bold()).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(actionLabel, action: action)
                .fixedSize()
        }
        .padding(14)
        .background(.quaternary, in: .rect(cornerRadius: Theme.Radius.card))
        .accessibilityElement(children: .contain)
    }

    private func recheck() {
        hasPermission = AccessibilityPermission.isGranted
        readStatus = TriggerController.shared.readShortcutStatus
        rewriteStatus = TriggerController.shared.rewriteShortcutStatus
    }

    private var shortcutSummary: String {
        let configured = [AppSettings.readShortcut, AppSettings.rewriteShortcut]
            .compactMap { $0?.displayString }
        return configured.count == 1
            ? tr("%@ is registered. The other action is disabled.", configured[0])
            : tr("%@ and %@ are registered.", configured[0], configured[1])
    }

    @MainActor
    private func testBackend() async {
        isTestingBackend = true
        defer { isTestingBackend = false }
        backendResult = await BackendHealthChecker.check()
    }
}
