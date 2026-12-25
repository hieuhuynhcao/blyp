import SwiftUI
import AppKit

/// 菜单栏视图：开关、快捷键提示、设置入口。
struct MenuBarView: View {
    @AppStorage(AppSettings.Keys.enabled) private var isEnabled = true

    var body: some View {
        Toggle(isOn: $isEnabled) {
            Text(isEnabled ? "Blyp is On" : "Blyp is Off")
        }
        .onChange(of: isEnabled) { _, _ in
            TriggerController.shared.applyEnabledState()
        }

        Divider()

        Text("\(AppSettings.readShortcutAction.displayName):  \(AppSettings.readShortcut?.displayString ?? "Not set")")
        Text("\(AppSettings.rewriteShortcutAction.displayName):  \(AppSettings.rewriteShortcut?.displayString ?? "Not set")")

        Divider()

        // 不用 SettingsLink：accessory App 的菜单栏场景里它可能不激活 App，
        // 设置窗口开在其他 App 后面或根本不出现（#3）。
        Button {
            SettingsOpener.open()
        } label: {
            Label("Settings…", systemImage: "gearshape")
        }
        .keyboardShortcut(",", modifiers: .command)

        Button(role: .destructive) {
            NSApp.terminate(nil)
        } label: {
            Label("Quit Blyp", systemImage: "power")
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}
