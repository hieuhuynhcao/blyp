//
//  GeneralSettingsView.swift
//  TypeTide
//

import SwiftUI

struct GeneralSettingsView: View {
    let openGuide: () -> Void
    @AppStorage(AppLanguage.key) private var language = AppLanguage.vietnamese.rawValue
    @AppStorage(AppSettings.Keys.showsInDock) private var showsInDock = true
    @AppStorage(AppSettings.Keys.enabled) private var isEnabled = true
    @AppStorage(UpdateChecker.Key.automatic) private var checksForUpdates = true
    @ObservedObject private var updates = UpdateChecker.shared
    @State private var hasPermission = AccessibilityPermission.isGranted
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    private var updateMessage: String? {
        switch updates.status {
        case .checking: tr("Checking…")
        case .failed: tr("Can't check for new versions. Try again later.")
        case .idle, .upToDate:
            if let version = updates.newVersion { tr("Blyp %@ is available", version) }
            else if updates.status == .upToDate { tr("Blyp is up to date.") }
            else { nil }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $isEnabled) {
                    SettingsLabel(symbol: "power", color: .green, title: tr("Enable Blyp"))
                }
                .onChange(of: isEnabled) { _, _ in
                    TriggerController.shared.applyEnabledState()
                }

                Picker(selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0.rawValue) }
                } label: {
                    SettingsLabel(symbol: "character.bubble.fill", color: .teal, title: tr("App language"))
                }

                Toggle(isOn: $showsInDock) {
                    SettingsLabel(symbol: "dock.rectangle", color: .purple, title: tr("Show in the Dock and ⌘Tab"))
                }
                .onChange(of: showsInDock) { _, _ in SettingsOpener.dockSettingChanged() }
                if !showsInDock {
                    SettingsNote(text: tr("Blyp stays in the menu bar. Open Settings from its icon there."))
                }

                Toggle(isOn: $launchAtLogin) {
                    SettingsLabel(symbol: "arrow.up.forward.app.fill", color: .indigo, title: tr("Launch at login"))
                }
                .onChange(of: launchAtLogin) { _, newValue in
                    if !LaunchAtLogin.set(newValue) {
                        // 失败时回滚到真实状态
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                }

                HStack {
                    SettingsLabel(symbol: hasPermission ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                                  color: hasPermission ? .blue : .orange,
                                  title: tr("Accessibility Permission"))
                    Spacer()
                    if hasPermission {
                        Text(tr("Granted")).foregroundColor(.blue).fontWeight(.medium)
                    } else {
                        Button(tr("Grant Permission")) { AccessibilityPermission.request() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                if !hasPermission {
                    AccessibilityHelpView()
                }
            } header: {
                SettingsSectionHeader(symbol: "gearshape.fill", color: .blue,
                                      title: tr("Status"), subtitle: tr("Core toggles and permissions"))
            }

            Section {
                SettingsLabel(symbol: "text.magnifyingglass", color: .blue,
                              title: AppSettings.readShortcut.map {
                                  tr("Select text, then press %@ to run its configured action.", $0.displayString)
                              } ?? tr("The selection shortcut is not set. Configure it in Shortcuts if needed."))
                SettingsLabel(symbol: "arrow.left.arrow.right", color: .green,
                              title: AppSettings.rewriteShortcut.map {
                                  tr("Type or select text, then press %@ to run its configured action.", $0.displayString)
                              } ?? tr("The rewrite shortcut is not set. Configure it in Shortcuts if needed."))
                Button(tr("Open the Guide Again")) { openGuide() }
            } header: {
                SettingsSectionHeader(symbol: "book.fill", color: .purple, title: tr("How to use"))
            }

            Section {
                LabeledContent {
                    Text(UpdateChecker.installedVersion)
                } label: {
                    SettingsLabel(symbol: "number", color: .gray, title: tr("Version"))
                }
                Toggle(isOn: $checksForUpdates) {
                    SettingsLabel(symbol: "arrow.triangle.2.circlepath", color: .blue, title: tr("Check for new versions automatically"))
                }
                HStack {
                    if let message = updateMessage { Text(message).foregroundStyle(.secondary) }
                    Spacer()
                    Button(tr("Check Now")) { Task { await updates.checkNow() } }
                        .disabled(updates.status == .checking)
                    if updates.newVersion != nil {
                        Button(tr("Update")) { updates.openDownloadPage() }.buttonStyle(.borderedProminent)
                    }
                }
            } header: {
                SettingsSectionHeader(symbol: "arrow.down.circle.fill", color: .blue, title: tr("Updates"))
            }
        }
        .settingsPage(tr("General"))
        .task {
            while !Task.isCancelled {
                hasPermission = AccessibilityPermission.isGranted
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasPermission = AccessibilityPermission.isGranted
        }
    }
}
