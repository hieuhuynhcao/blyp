//
//  SettingsView.swift
//  TypeTide
//
//  设置页面 - 稳定的双栏布局，不让 NavigationSplitView 注入多余工具栏。
//

import SwiftUI

// MARK: - Main Settings Window

struct SettingsView: View {
    @ObservedObject private var route = SettingsRoute.shared
    @AppStorage(AppLanguage.key) private var language = AppLanguage.vietnamese.rawValue
    @AppStorage(AppSettings.Keys.hasCompletedFirstLaunch) private var hasCompletedFirstLaunch = false

    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        VStack(spacing: 0) {
            if let version = updates.newVersion { UpdateBanner(version: version) }
            content
        }
        .id(language)   // every text is read again
        .frame(minWidth: 780, minHeight: 560)
        .onChange(of: language) { _, _ in SettingsOpener.languageChanged() }
    }

    private var content: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(PreferencesSection.allCases, selection: $route.selection) { section in
                    Label {
                        Text(section.title)
                    } icon: {
                        IconBadge(symbol: section.icon, color: section.tint, size: 20)
                    }
                    .tag(section)
                }
                .listStyle(.sidebar)
            }
            .frame(minWidth: 180, idealWidth: 190, maxWidth: 220)

            if (route.showsGuide || !hasCompletedFirstLaunch) && route.selection == .general {
                FirstLaunchView(page: $route.guidePage) { section in
                    route.selection = section
                } finish: {
                    hasCompletedFirstLaunch = true
                    route.showsGuide = false
                    route.showsPermission = false
                }
            } else if route.showsPermission && route.selection == .general {
                PermissionView { route.showsPermission = false }
            } else {
                switch route.selection {
                case .general:
                    GeneralSettingsView { route.guidePage = 0; route.showsGuide = true }
                case .behavior:
                    BehaviorSettingsView()
                case .appearance:
                    AppearanceSettingsView()
                case .llms:
                    LLMSettingsView()
                case .usage:
                    UsageSettingsView()
                case .prompts:
                    PromptsSettingsView()
                case .language:
                    LanguageSettingsView()
                case .shortcuts:
                    ShortcutsSettingsView()
                case .skipApps:
                    SkipAppsSettingsView()
                case .diagnostics:
                    DiagnosticsSettingsView()
                case .about:
                    AboutView()
                }
            }
        }
    }
}

private struct UpdateBanner: View {
    let version: String

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(tr("Blyp %@ is available.", version))
            Spacer()
            Button(tr("Download")) { UpdateChecker.shared.openDownloadPage() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, Theme.Spacing.large)
        .padding(.vertical, Theme.Spacing.small)
        .background(Theme.accentSoft)
    }
}

#Preview {
    SettingsView()
}
