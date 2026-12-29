//
//  SelectionIconWindow.swift
//  TypeTide
//
//  划词后在鼠标旁显示的小图标，点击触发翻译。
//

import AppKit
import SwiftUI

@MainActor
final class SelectionIconWindow {
    static let shared = SelectionIconWindow()
    private init() {}

    private var panel: NSPanel?
    private var dismissMonitor: Any?
    private var autoHideTask: Task<Void, Never>?
    private let size = Theme.Popup.iconSize
    private var onTap: ((NSRect) -> Void)?
    /// The visible circle; its window is a little larger.
    private(set) var frame: NSRect?

    /// 贴合选区显示图标：放在选区右端外侧、垂直居中。
    /// 选区矩形无效（退化为兜底点）时落在 fallback 鼠标点旁。
    func show(near selectionRect: NSRect, fallback: NSPoint, onTap: @escaping (NSRect) -> Void) {
        // anchorRect 在拿不到 AX 边界时返回宽度≈1 的兜底矩形 → 用鼠标点
        let usable = selectionRect.width > 2 && selectionRect.height > 2
        let origin: NSPoint
        if usable {
            origin = NSPoint(x: selectionRect.maxX + 6, y: selectionRect.midY - size / 2)
        } else {
            origin = NSPoint(x: fallback.x + 6, y: fallback.y - size - 6)
        }
        show(atOrigin: origin, onTap: onTap)
    }

    private func show(atOrigin origin: NSPoint, onTap: @escaping (NSRect) -> Void) {
        hide()

        var frame = NSRect(x: origin.x, y: origin.y, width: size, height: size)
        // 夹到选区所在屏幕内，避免落到屏幕外
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: origin.x, y: origin.y)) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            frame.origin.x = min(max(vf.minX + 4, frame.origin.x), vf.maxX - size - 4)
            frame.origin.y = min(max(vf.minY + 4, frame.origin.y), vf.maxY - size - 4)
        }
        self.frame = frame
        self.onTap = onTap
        let panel = NSPanel(contentRect: frame.insetBy(dx: -Theme.Popup.iconMargin, dy: -Theme.Popup.iconMargin),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true   // drawn outside the window, so it never catches a click
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]
        panel.canHide = false   // still appears after ⌘H
        panel.contentView = NSHostingView(rootView: SelectionIconView(action: { [weak self] in self?.tap() },
                                                                      onHover: { [weak self] in self?.hoverChanged($0) }))
        self.panel = panel
        appear(panel)

        // 点击别处或一段时间后消失
        dismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
        hide(after: .seconds(3))
    }

    /// Fades in and grows to its size, once.
    private func appear(_ panel: NSPanel) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let view = panel.contentView else {
            return panel.orderFrontRegardless()
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        view.wantsLayer = true
        let duration = 0.15, center = view.bounds.width / 2
        let small = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(center, center, 0), 0.8, 0.8, 1), -center, -center, 0)
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = small
        grow.duration = duration
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(grow, forKey: "appear")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        } completionHandler: { [weak panel] in
            MainActor.assumeIsolated { panel?.invalidateShadow() }   // it was made from the small circle
        }
    }

    var isVisible: Bool { panel != nil }

    func tap() {
        guard let frame, let onTap else { return }
        onTap(frame)
        Task { @MainActor in self.hide() }
    }

    /// Never disappears under the pointer.
    func hoverChanged(_ isHovering: Bool) {
        guard panel != nil else { return }
        if isHovering { autoHideTask?.cancel() } else { hide(after: .seconds(1.5)) }
    }

    private func hide(after delay: Duration) {
        autoHideTask?.cancel()
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self.hide() }
        }
    }

    func hide() {
        autoHideTask?.cancel()
        autoHideTask = nil
        if let dismissMonitor { NSEvent.removeMonitor(dismissMonitor) }
        dismissMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        frame = nil
        onTap = nil
    }
}

private struct SelectionIconView: View {
    let action: () -> Void
    let onHover: (Bool) -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(nsImage: BrandIcon.templateImage)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(.white)
        }
        .buttonStyle(SelectionIconStyle(isHovering: hovering))
        .onHover { hovering = $0; onHover($0) }
        .help(tr("Translate selection"))
        .accessibilityLabel(tr("Translate selected text"))
        .accessibilityHint(tr("Opens the Blyp translation popup"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A solid circle that stands out on any page, so it doesn't use glass.
private struct SelectionIconStyle: ButtonStyle {
    let isHovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: Theme.Popup.iconSize, height: Theme.Popup.iconSize)
            .background { Circle().fill(Theme.accent).brightness(isHovering ? 0.08 : 0) }
            .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
            .contentShape(.circle)
            .scaleEffect(configuration.isPressed ? 0.94 : isHovering ? 1.06 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
