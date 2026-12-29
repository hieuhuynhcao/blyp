//
//  PopupController.swift
//  TypeTide
//
//  管理单个翻译弹窗 NSPanel：定位、显示、关闭。
//

import AppKit
import Combine
import SwiftUI

/// Can take keys after a click (Esc, selecting text) but never activates Blyp,
/// so the app being translated stays frontmost.
private final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PopupHostingView: NSHostingView<TranslationPopupView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class PopupController: NSObject, NSWindowDelegate {
    static let shared = PopupController()
    /// Messages such as "nothing was selected" while the translation popup is pinned.
    static let notices = PopupController()
    private override init() {}

    private var panel: NSPanel?
    private var host: PopupHostingView?
    private var panelStyle = PopupStyle.glass
    private var isMessage = false
    private(set) var currentModel: TranslationPopupModel?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var subscriptions: Set<AnyCancellable> = []
    private var settleTask: Task<Void, Never>?

    /// Where the panel is, or is animating to.
    private var targetFrame = NSRect.zero
    private var fixedEdge = PopupLayout.FixedEdge.top

    /// 在锚点附近显示弹窗，返回可写入流式结果的 model。
    /// It stays open until the user closes it or translates something else; `dismissOnInteraction` is for a mere message.
    /// `expandingFrom` is the floating icon's frame when the popup grows out of it.
    @discardableResult
    func show(original: String, target: Language, anchor: NSRect, onReplace: (() -> Void)?,
              dismissOnInteraction: Bool = false, expandingFrom source: NSRect? = nil) -> TranslationPopupModel {
        if self === Self.shared { Self.notices.close() }
        let pin = dismissOnInteraction ? nil : AppSettings.popupPin
        let staysOpen = pin != nil && panel != nil && !isMessage && panelStyle == AppSettings.popupStyle
        if !staysOpen { close() }
        isMessage = dismissOnInteraction

        let model = TranslationPopupModel(original: original, target: target)
        model.onReplace = onReplace
        model.onCopy = { [weak model] in model?.result.write(to: .general, plainOnly: $0) }
        model.popup = self

        if staysOpen, let pin {
            replaceContent(with: model, at: pin.frame(in: PopupDisplay.current))
            return model
        }
        let visible = PopupLayout.visibleFrame(for: anchor, in: PopupDisplay.current.map(\.visible))
        let saved = AppSettings.popupSize
        let size = saved ?? NSSize(width: PopupLayout.defaultWidth,
                                   height: automaticHeight(for: model, width: PopupLayout.defaultWidth))
        let placement = PopupLayout.placement(size: size,
                                              reserving: saved?.height ?? PopupLayout.maxAutomaticHeight,
                                              anchor: anchor, visible: visible)
        targetFrame = pin?.frame(in: PopupDisplay.current) ?? placement.frame
        fixedEdge = placement.fixedEdge

        let expands = source != nil && pin == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let panel = PopupPanel(contentRect: expands ? source! : targetFrame,
                               styleMask: [.borderless, .nonactivatingPanel, .resizable],
                               backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // A window shadow draws a square outline around glass, which has its own edge.
        panel.hasShadow = AppSettings.popupStyle == .minimal
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]
        panel.canHide = false   // still appears after ⌘H
        panel.contentMinSize = PopupLayout.minSize
        let host = PopupHostingView(rootView: TranslationPopupView(model: model))
        host.sizingOptions = []   // The controller owns the window size.
        panel.contentView = PopupSurface.wrap(host, cornerRadius: Theme.Popup.cornerRadius)
        panel.delegate = self
        panel.orderFrontRegardless()

        self.panel = panel
        self.host = host
        panelStyle = AppSettings.popupStyle
        currentModel = model
        if expands { move(to: targetFrame) }
        followContent(of: model)
        installMonitors(dismissOnClickOutside: dismissOnInteraction)
        return model
    }

    /// A pinned popup keeps its window, so nothing flickers. Everything tied to the old text goes with its model.
    private func replaceContent(with model: TranslationPopupModel, at frame: NSRect) {
        subscriptions.removeAll()
        let dismiss = currentModel?.onDismiss
        currentModel = model
        dismiss?()
        host?.rootView = TranslationPopupView(model: model)
        if settleTask == nil, !isUserResizing, frame != targetFrame {
            targetFrame = frame
            panel?.setFrame(frame, display: true)
        }
        panel?.orderFrontRegardless()   // hidden while Replace was at work
        followContent(of: model)
    }

    func close() {
        removeMonitors()
        subscriptions.removeAll()
        settleTask?.cancel()
        settleTask = nil
        isAnimating = false
        isUserResizing = false
        let dismiss = currentModel?.onDismiss
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        host = nil
        currentModel = nil
        dismiss?()
    }

    /// Out of the way for a moment, with everything in it kept.
    func setHidden(_ isHidden: Bool) {
        if isHidden { panel?.orderOut(nil) } else { panel?.orderFrontRegardless() }
    }

    var isVisible: Bool { panel != nil }
    var closesOnOutsideClick: Bool { clickMonitor != nil }
    var isOnScreen: Bool { panel?.isVisible == true }
    var isKey: Bool { panel?.isKeyWindow == true }
    var frame: NSRect? { panel == nil ? nil : targetFrame }

    // MARK: - Pin

    var isPinned: Bool { !isMessage && AppSettings.popupPin != nil }

    /// Every later translation appears where the popup is now, in this size, or next to its text again.
    func togglePin() {
        guard panel != nil, !isMessage else { return }
        if isPinned { AppSettings.popupPin = nil } else { savePin() }
    }

    private func savePin() { AppSettings.popupPin = PopupPin(frame: targetFrame, in: PopupDisplay.current) }

    // MARK: - Size

    /// Forget the dragged size and follow the content again. A pinned popup only takes that size once.
    func useAutomaticSize() {
        if isPinned, let model = currentModel {
            let width = PopupLayout.fitted(targetFrame, toHeight: 0, visible: visibleFrame).width
            move(to: PopupLayout.fitted(targetFrame, toHeight: automaticHeight(for: model, width: width), visible: visibleFrame))
            return savePin()
        }
        AppSettings.popupSize = nil
        guard panel != nil else { return }
        targetFrame.size.width = PopupLayout.defaultWidth
        fitToContent()
    }

    private func followContent(of model: TranslationPopupModel) {
        // @Published fires before the value changes, so measure on the next main-queue turn.
        model.objectWillChange.map { _ in () }
            .merge(with: NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.fitToContent() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.screensChanged() }
            .store(in: &subscriptions)
    }

    private func fitToContent() {
        guard let panel, let model = currentModel, AppSettings.popupSize == nil, !isPinned,
              !isUserResizing, settleTask == nil else { return }
        let frame = PopupLayout.resized(targetFrame,
                                        toHeight: automaticHeight(for: model, width: targetFrame.width),
                                        fixedEdge: fixedEdge, visible: visibleFrame)
        if frame != targetFrame || (!isAnimating && frame != panel.frame) { move(to: frame) }
    }

    private func automaticHeight(for model: TranslationPopupModel, width: CGFloat) -> CGFloat {
        let text = model.errorText.map { FormattedText(string: $0) }
            ?? (model.translation.isEmpty ? .init(string: model.original) : model.result)
        let height = TranslationTextView.height(of: text, fontSize: AppSettings.popupFontSize,
                                                width: width - Theme.Popup.inset * 2)
        let banner = model.warning == nil ? 0 : Theme.Popup.warningHeight
        let chrome = Theme.Popup.headerHeight + Theme.Popup.profileHeight + Theme.Popup.footerHeight + banner
        return min(max(height + chrome, PopupLayout.minSize.height), PopupLayout.maxAutomaticHeight)
    }

    private var visibleFrame: NSRect {
        PopupLayout.visibleFrame(for: targetFrame, in: PopupDisplay.current.map(\.visible))
    }

    private var isAnimating = false
    private var isUserResizing = false

    /// A new call retargets a running animation from where the panel is now.
    private func move(to frame: NSRect) {
        guard let panel else { return }
        targetFrame = frame
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(frame, display: true)
            return
        }
        isAnimating = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.Popup.motion
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isAnimating = false }
        }
    }

    private func screensChanged() {
        guard isPinned, let pin = AppSettings.popupPin else { return keepOnScreen() }
        guard panel != nil, settleTask == nil, !isUserResizing else { return }
        let frame = pin.frame(in: PopupDisplay.current)
        if frame != targetFrame { move(to: frame) }
    }

    private func keepOnScreen() {
        guard panel != nil else { return }
        let frame = PopupLayout.clamped(targetFrame, in: visibleFrame)
        if frame != targetFrame { move(to: frame) }
    }

    // MARK: - NSWindowDelegate

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        PopupLayout.clamped(frameSize, in: visibleFrame)
    }

    /// Animated setFrame calls also report live resizing, without the mouse button down.
    func windowWillStartLiveResize(_ notification: Notification) {
        isUserResizing = !isAnimating && NSEvent.pressedMouseButtons & 1 == 1
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard isUserResizing, let panel else { return }
        isUserResizing = false
        targetFrame = panel.frame
        fixedEdge = .top
        if !isPinned { AppSettings.popupSize = panel.frame.size }
        keepOnScreen()
        if isPinned { savePin() }
    }

    func windowDidMove(_ notification: Notification) {
        // Only a drag by the user: wait for the button to come up, then pull it back on screen.
        guard let panel, !panel.inLiveResize, !isAnimating, settleTask == nil,
              NSEvent.pressedMouseButtons & 1 == 1 else { return }
        settleTask = Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 == 1 {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
            guard let self, let panel = self.panel else { return }
            self.settleTask = nil
            self.targetFrame = panel.frame
            self.fixedEdge = .top
            self.keepOnScreen()
            if self.isPinned { self.savePin() }
            self.fitToContent()
        }
    }

    // MARK: - Dismissal

    private func installMonitors(dismissOnClickOutside: Bool) {
        if dismissOnClickOutside {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                // Answering macOS's question about the API key isn't clicking away.
                guard !MainActor.assumeIsolated({ LLMProfileStore.shared.mayBeInKeychainDialog(clickAt: event.timestamp) }) else { return }
                Task { @MainActor in self?.close() }
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == 53, let panel = self?.panel, event.window === panel else { return event }
            Task { @MainActor in self?.close() }
            return nil
        }
    }

    private func removeMonitors() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        clickMonitor = nil
        keyMonitor = nil
    }
}
