//
//  TypeTideApp.swift
//  TypeTide
//
//  菜单栏状态项 + 可选的 Dock 图标；设置窗口由 SettingsOpener 创建。
//

import SwiftUI
import AppKit

@main
enum TypeTideApp {
    private static let delegate = AppDelegate()

    static func main() {
        AppLanguage.applyToSystemPanels()
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}

/// 从 AppKit 代码打开 SwiftUI Settings 场景的桥。
@MainActor
enum SettingsOpener {
    private static var windowController: NSWindowController?
    private static var closeObserver: NSObjectProtocol?

    static func open() {
        NSApp.activate(ignoringOtherApps: true)
        if windowController == nil {
            let host = NSHostingController(rootView: SettingsView())
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = tr("Blyp Settings")
            window.contentViewController = host
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("TypeTideSettingsWindow")
            // Clamp restored windows too: older releases saved a shorter setup window.
            window.contentMinSize = NSSize(width: 780, height: 560)
            let contentSize = window.contentRect(forFrameRect: window.frame).size
            window.setContentSize(NSSize(width: max(780, contentSize.width),
                                         height: max(560, contentSize.height)))
            window.center()
            windowController = NSWindowController(window: window)
            // Release the window and its views once closed.
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                Task { @MainActor in
                    if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
                    closeObserver = nil
                    windowController = nil
                    SettingsRoute.shared.reset()
                }
            }
        }
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
    }

    static func openPermission() {
        SettingsRoute.shared.goToPermission()
        open()
    }

    static func languageChanged() {
        AppLanguage.applyToSystemPanels()
        windowController?.window?.title = tr("Blyp Settings")
        NSApp.mainMenu = MainMenu.make()
    }

    static func dockSettingChanged() {
        NSApp.setActivationPolicy(AppSettings.showsInDock ? .regular : .accessory)
        // macOS sends the app to the back when its Dock icon goes away.
        Task { @MainActor in if windowController != nil { open() } }
    }
}

/// Built by hand so it follows the app's language, and so ⌘, opens the one Settings window.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()
        add(to: main, "Blyp", [
            item(tr("About Blyp"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item(tr("Settings…"), #selector(AppDelegate.openSettings), ","),
            .separator(),
            item(tr("Hide Blyp"), #selector(NSApplication.hide(_:)), "h"),
            item(tr("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item(tr("Quit Blyp"), #selector(NSApplication.terminate(_:)), "q")
        ])
        add(to: main, tr("Edit"), [
            item(tr("Undo"), Selector(("undo:")), "z"),
            item(tr("Redo"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(tr("Cut"), #selector(NSText.cut(_:)), "x"),
            item(tr("Copy"), #selector(NSText.copy(_:)), "c"),
            item(tr("Paste"), #selector(NSText.paste(_:)), "v"),
            item(tr("Select All"), #selector(NSText.selectAll(_:)), "a")
        ])
        NSApp.windowsMenu = add(to: main, tr("Window"), [
            item(tr("Close Window"), #selector(NSWindow.performClose(_:)), "w"),
            item(tr("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m")
        ])
        return main
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    @discardableResult
    private static func add(to main: NSMenu, _ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        main.addItem(holder)
        return menu
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    let statusMenu = NSMenu()

    private var launchedAt = Date.now
    private var lastQuitOfAnotherApp = Date.distantPast

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.applyChoice()
        NSApp.setActivationPolicy(AppSettings.showsInDock ? .regular : .accessory)
        NSApp.mainMenu = MainMenu.make()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.lastQuitOfAnotherApp = .now } }
        installCompactStatusItem()

        // 系统服务
        _ = SystemServiceProvider.shared

        // 注册全局快捷键 + 划词触发
        TriggerController.shared.start()

#if DEBUG
        PopupDemo.runIfRequested()
#endif

#if !BENCHMARK
        // Once per launch. Not in the test host, where it would only steal the focus.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                switch LaunchScreen.atLaunch(hasSeenGuide: UserDefaults.standard.bool(forKey: AppSettings.Keys.hasCompletedFirstLaunch),
                                             hasPermission: AccessibilityPermission.isGranted) {
                case .none: break
                case .guide: SettingsOpener.open()
                case .permission: SettingsOpener.openPermission()
                }
            }
        }
#endif

#if BENCHMARK
        Benchmark.run()
#elseif !DEBUG
        UpdateChecker.shared.announce = { [weak self] in UpdateNotice.show(version: $0) { self?.startUpdate() } }
        UpdateChecker.shared.start()
#endif
    }

    /// App 已在运行时被再次打开（Finder/启动台双击）：没有可见窗口就打开设置，
    /// 避免“怎么双击都没反应”。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !hasWindow { SettingsOpener.open() }
        return true
    }

    private var hasWindow: Bool { NSApp.windows.contains { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) } }

    /// ⌘Tab to an app without a window would seem to do nothing, so show Settings.
    /// Not at launch, and not when macOS brings Blyp forward because another app quit.
    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard NSApp.isActive, !hasWindow, AppSettings.showsInDock,
                  Date.now.timeIntervalSince(launchedAt) > 3, Date.now.timeIntervalSince(lastQuitOfAnotherApp) > 1 else { return }
            SettingsOpener.open()
        }
    }

    /// SwiftUI MenuBarExtra 在 macOS 26 会强制使用约 50×34 pt 的 Liquid Glass
    /// 容器。NSStatusItem.squareLength 保持与 Wi-Fi、电池等系统项一致的紧凑宽度。
    private func installCompactStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = BrandIcon.templateImage.copy() as? NSImage ?? BrandIcon.templateImage
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = true
            button.image = image
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = "Blyp"
        }
        statusMenu.autoenablesItems = false
        statusMenu.delegate = self
        item.menu = statusMenu
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        statusMenu.removeAllItems()

        if let version = UpdateChecker.shared.newVersion {
            let notice = NSMenuItem(title: tr("Blyp %@ is available", version), action: nil, keyEquivalent: "")
            notice.isEnabled = false
            statusMenu.addItem(notice)
            let update = NSMenuItem(title: tr("Update"), action: #selector(startUpdate), keyEquivalent: "")
            update.target = self
            update.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            statusMenu.addItem(update)
            statusMenu.addItem(.separator())
        }

        if !AccessibilityPermission.isGranted {
            let permission = NSMenuItem(title: tr("Accessibility Permission Needed…"), action: #selector(openPermission), keyEquivalent: "")
            permission.target = self
            permission.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            statusMenu.addItem(permission)
            statusMenu.addItem(.separator())
        }

        let enabled = NSMenuItem(title: AppSettings.isEnabled ? tr("Blyp is On") : tr("Blyp is Off"),
                                 action: #selector(toggleEnabled), keyEquivalent: "")
        enabled.target = self
        enabled.state = AppSettings.isEnabled ? .on : .off
        statusMenu.addItem(enabled)
        statusMenu.addItem(.separator())

        let read = NSMenuItem(title: "\(AppSettings.readShortcutAction.displayName):  \(AppSettings.readShortcut?.displayString ?? tr("Not set"))",
                              action: nil, keyEquivalent: "")
        read.isEnabled = false
        statusMenu.addItem(read)
        let rewrite = NSMenuItem(title: "\(AppSettings.rewriteShortcutAction.displayName):  \(AppSettings.rewriteShortcut?.displayString ?? tr("Not set"))",
                                 action: nil, keyEquivalent: "")
        rewrite.isEnabled = false
        statusMenu.addItem(rewrite)
        statusMenu.addItem(.separator())

        let settings = NSMenuItem(title: tr("Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        statusMenu.addItem(settings)

        let quit = NSMenuItem(title: tr("Quit Blyp"), action: #selector(quitApp), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = [.command]
        quit.target = self
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        statusMenu.addItem(quit)
    }

    @objc private func toggleEnabled() {
        AppSettings.isEnabled.toggle()
        TriggerController.shared.applyEnabledState()
        rebuildStatusMenu()
    }

    @objc func openSettings() { SettingsOpener.open() }
    /// Settings shows the progress.
    @objc private func startUpdate() {
        guard let version = UpdateChecker.shared.newVersion else { return }
        SettingsOpener.open()
        Updater.shared.update(to: version)
    }
    @objc private func openPermission() { SettingsOpener.openPermission() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    func menuWillOpen(_ menu: NSMenu) { rebuildStatusMenu() }
}
