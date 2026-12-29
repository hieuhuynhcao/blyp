//
//  TriggerController.swift
//  TypeTide
//
//  编排主链路：
//  - 读·划词翻译：快捷键 / 划词图标 / 自动 → 弹窗流式显示译文。
//  - 写·输入改写：快捷键 → 译为目标语言 → 直接替换或先预览。
//

import AppKit
import ApplicationServices

@MainActor
final class TriggerController {
    static let shared = TriggerController()
    private init() {}

    private let readHotkeyID: UInt32 = 1
    private let rewriteHotkeyID: UInt32 = 2
    private let maximumInputCharacters = 5_000

    private var streamTask: Task<Void, Never>?
    private var rewriteTask: Task<Void, Never>?
    private var rewriteRequestID: UInt64 = 0

    private(set) var readShortcutStatus: ShortcutRegistrationStatus = .inactive
    private(set) var rewriteShortcutStatus: ShortcutRegistrationStatus = .inactive

    var shortcutsReady: Bool {
        ShortcutConfiguration.isReady(
            read: AppSettings.readShortcut, readStatus: readShortcutStatus,
            rewrite: AppSettings.rewriteShortcut, rewriteStatus: rewriteShortcutStatus
        )
    }

    /// 母语（读模式的目标 / 写模式的源）
    private var nativeLanguage: Language { LanguageConfig.sourceLanguage }
    /// 外语（写模式的目标）
    private var foreignLanguage: Language { LanguageConfig.targetLanguage }

    // MARK: - 生命周期

    func start() {
        applyEnabledState()
    }

    /// 根据开关 + 快捷键 + 划词设置重新装配触发。
    func applyEnabledState() {
        GlobalShortcutCenter.shared.unregisterAll()
        SelectionMonitor.shared.stop()
        SelectionIconWindow.shared.hide()
        readShortcutStatus = .inactive
        rewriteShortcutStatus = .inactive

        guard AppSettings.isEnabled else { return }

        let readShortcut = AppSettings.readShortcut
        let rewriteShortcut = AppSettings.rewriteShortcut
        if ShortcutConfiguration.isDuplicate(readShortcut, rewriteShortcut) {
            readShortcutStatus = .duplicate
            rewriteShortcutStatus = .duplicate
            return
        }

        if let readShortcut {
            readShortcutStatus = GlobalShortcutCenter.shared.register(id: readHotkeyID, shortcut: readShortcut) { [weak self] in
                Task { @MainActor in self?.performShortcutAction(AppSettings.readShortcutAction) }
            }
        } else {
            readShortcutStatus = .notConfigured
        }
        if let rewriteShortcut {
            rewriteShortcutStatus = GlobalShortcutCenter.shared.register(id: rewriteHotkeyID, shortcut: rewriteShortcut) { [weak self] in
                Task { @MainActor in self?.performShortcutAction(AppSettings.rewriteShortcutAction) }
            }
        } else {
            rewriteShortcutStatus = .notConfigured
        }

        setupSelectionTrigger()
    }

    private func setupSelectionTrigger() {
        let mode = AppSettings.selectionTrigger
        guard mode != .none else { return }

        SelectionMonitor.shared.onSelection = { [weak self] text, location, element, range in
            guard let self, AppSettings.isEnabled, AccessibilityPermission.isGranted,
                  !AppSettings.shouldSkipFrontmostApplication() else { return }
            switch mode {
            case .none:
                break
            case .icon:
                // 图标贴合选区：优先用选区屏幕矩形，拿不到再退回鼠标点
                let anchor = PopupPositioner.anchorRect(element: element, range: range)
                SelectionIconWindow.shared.show(near: text == nil ? .zero : anchor, fallback: location) { iconFrame in
                    guard text == nil || AppSettings.keepsFormatting else {
                        self.presentRead(text: text ?? "", element: element, range: range, expandingFrom: iconFrame)
                        return
                    }
                    // Only this click may press ⌘C.
                    Task { @MainActor in
                        let copied = await SelectionCapture.readSelection()
                        guard let text = copied?.text ?? text else {
                            self.presentCaptureFailure(tr("No text was selected, or this app doesn’t allow copying it."))
                            return
                        }
                        guard text.count <= self.maximumInputCharacters else {
                            self.presentCaptureFailure(tr("The selection is too long (%@ characters; maximum %@).", "\(text.count)", "\(self.maximumInputCharacters)"))
                            return
                        }
                        self.presentRead(text: text, document: copied?.document,
                                         element: element, range: range, expandingFrom: iconFrame)
                    }
                }
            case .auto:
                guard let text else { return }
                self.presentRead(text: text, element: element, range: range)
            }
        }
        SelectionMonitor.shared.allowsUnreported = { mode == .icon && AppSettings.iconWithoutText }
        SelectionMonitor.shared.start()
    }

    // MARK: - 读·划词翻译

    private func performShortcutAction(_ action: ShortcutAction) {
        if action.usesPopup { handleRead(action: action) }
        else { handleRewrite(action: action) }
    }

    func handleRead(action: ShortcutAction = .smartPopup) {
        guard AppSettings.isEnabled else { return }
        guard AccessibilityPermission.isGranted else {
            SettingsOpener.openPermission()
            return
        }
        guard !AppSettings.shouldSkipFrontmostApplication() else { return }
        Task { @MainActor in
            guard let cap = await SelectionCapture.readSelection() else {
                presentCaptureFailure(tr("Couldn’t read selected text. The app may not expose its selection and the clipboard fallback received no text."))
                return
            }
            guard cap.text.count <= maximumInputCharacters else {
                presentCaptureFailure(tr("The selection is too long (%@ characters; maximum %@).", "\(cap.text.count)", "\(maximumInputCharacters)"))
                return
            }
            presentRead(text: cap.text, document: cap.document, element: cap.element, range: cap.range,
                        targetOverride: targetOverride(for: action))
        }
    }

    func presentCaptureFailure(_ message: String) {
        let mouse = NSEvent.mouseLocation
        let anchor = NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1)
        // Next to the pointer, without taking the place of a pinned translation.
        let popup: PopupController = AppSettings.popupPin == nil ? .shared : .notices
        let model = popup.show(original: tr("No selection"), target: nativeLanguage,
                               anchor: anchor, onReplace: nil, dismissOnInteraction: true)
        model.failTranslation(message)
    }

    /// 显示读翻译弹窗并流式填充（供快捷键 / 图标 / 自动模式共用）。
    /// Lines a PDF or mail wrapped are joined, unless the source can surely be edited: Replace must keep its lines.
    func presentRead(text: String, document: RichDocument? = nil, element: AXUIElement?, range: CFRange?, targetOverride: Language? = nil,
                     isEditable: Bool? = nil, dismissOnInteraction: Bool = false, expandingFrom iconFrame: NSRect? = nil) {
        let joinsLines = !(isEditable ?? SelectionCapture.canSetText(element))
        let anchor = PopupPositioner.anchorRect(element: element, range: range)
        let dir = targetOverride.map { (from: Language.detect(in: text, native: nativeLanguage, foreign: foreignLanguage), to: $0) }
            ?? resolveDirection(text: text, mode: AppSettings.readDirection, isWrite: false)
        let model = PopupController.shared.show(original: text, target: dir.to, anchor: anchor,
                                                onReplace: nil, dismissOnInteraction: dismissOnInteraction,
                                                expandingFrom: iconFrame)
        let source = ReplaceSource(target: RewriteTarget(processID: RewriteTarget.current().processID, field: element),
                                   original: text, isWholeField: false)
        model.onDismiss = { [weak self] in self?.streamTask?.cancel() }
        if !SelectionCapture.isReadOnly(element) {
            model.onReplace = { [weak self, weak model] in
                guard let self, let model else { return }
                self.replace(source, with: model)
            }
        }
        model.onRetarget = { [weak self, weak model] newTarget in
            guard let self, let model else { return }
            model.targetLanguage = newTarget
            self.runTranslationStream(text: text, document: document, from: dir.from, style: .faithful, joinsLines: joinsLines, into: model)
        }
        model.prompt = PromptStore.shared.popupPrompt
        model.profile = LLMProfileStore.shared.defaultProfile
        runTranslationStream(text: text, document: document, from: dir.from, style: .faithful, joinsLines: joinsLines, into: model)
    }

    /// Paste the popup's translation over the text it came from, and close the popup.
    /// The popup can outlive an app switch or a new selection: if the original text isn't surely there anymore,
    /// nothing is pasted and the popup stays.
    private func replace(_ source: ReplaceSource, with model: TranslationPopupModel) {
        guard !model.isReplacing, !model.translation.isEmpty, PopupController.shared.currentModel === model else { return }
        // Before anything waits: a second click must not paste a second time.
        model.isReplacing = true
        Task {
            await paste(model, over: source)
            model.isReplacing = false
        }
    }

    private func paste(_ model: TranslationPopupModel, over source: ReplaceSource) async {
        let popup = PopupController.shared, target = source.target
        // Only a popup the user clicked into holds the keyboard. Otherwise it stays, and catches a double click.
        if popup.isKey {
            popup.setHidden(true)
            try? await Task.sleep(for: .milliseconds(80))
        }
        let isBack = await target.takeBackFocus {
            if popup.isKey, popup.currentModel === model { popup.setHidden(true) }
        }
        guard popup.currentModel === model else { return }   // a newer popup took its place
        var isDone = false
        let isUnchanged = isBack ? await source.isUnchanged() : false
        if isUnchanged {
            // A translation equal to the original changes nothing, so there is nothing to look for.
            func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
            let isSame = trimmed(model.result.plain) == trimmed(source.original)
            isDone = await TextReplacer.replace(with: model.result, selectAll: source.isWholeField, hasFocus: { source.hasFocus },
                                                isOriginalStillThere: { isSame ? nil : source.isOriginalStillThere() })
        }
        guard popup.currentModel === model else { return }
        guard !isDone else { return popup.close() }
        popup.setHidden(false)
        model.warningOffersRetry = false
        if !target.isAppFocused, let name = source.appName {
            model.warning = target.hasQuit
                ? tr("Nothing was replaced: %@ has quit. Use Copy instead.", name)
                : tr("Nothing was replaced: Blyp couldn’t return to %@. Open that app again and click Replace, or use Copy.", name)
            return
        }
        if isUnchanged, source.isOriginalStillThere() == true {
            model.warning = tr("Nothing was replaced: the app didn’t take the paste. Click Replace again, or use Copy.")
            return
        }
        model.warning = source.isWholeField
            ? tr("Nothing was replaced: the text field has changed, or this app doesn’t report it. Use Copy instead.")
            : tr("Nothing was replaced: the original text is no longer selected, or this app doesn’t report it. Select it again and click Replace, or use Copy.")
    }

    // MARK: - 方向决策与共用流式

    /// 按模式决定 from/to。
    /// - auto：检测选中文字语言；母语→外语、外语→母语、第三种/检测不确定→（读:母语 / 写:外语）。
    /// - 固定模式：跳过检测，直接用配置好的方向（对中英混排等检测易错场景更稳）。
    private func resolveDirection(text: String, mode: TranslationDirection, isWrite: Bool) -> (from: Language?, to: Language) {
        let route = TranslationRouting.resolve(
            text: text, mode: mode, isWrite: isWrite,
            native: nativeLanguage, foreign: foreignLanguage
        )
        return (route.source, route.target)
    }

    /// 共用的流式翻译，把结果写入弹窗 model（读 / 改写预览 / 弹窗重定向复用）。
    /// Target language and prompt come from the popup, where the user can change them.
    private func runTranslationStream(text: String, document: RichDocument?, from: Language?, style: RewriteStyle,
                                      joinsLines: Bool, into model: TranslationPopupModel, useCache: Bool = true) {
        streamTask?.cancel()
        prepareRetry(text: text, document: document, from: from, style: style, joinsLines: joinsLines, for: model)
        let provider = TranslationService.shared.provider(for: model.profile)
        model.usesPrompt = provider.usesPrompt
        model.isMarkdown = document != nil
        model.resetTranslation()
        let to = model.targetLanguage, prompt = model.prompt
        streamTask = Task { @MainActor in
            let output = StreamCoalescer { model.appendTranslation($0) }
            do {
                for try await event in TranslationService.shared.stream(text: text, document: document, from: from, to: to, style: style,
                                                                        prompt: prompt, joinsLines: joinsLines, useCache: useCache, using: provider) {
                    if Task.isCancelled { break }
                    switch event {
                    case .delta(let delta):
                        output.add(delta)
                    case .reset:
                        output.cancel()
                        model.resetTranslation()
                    case .replace(let text):
                        output.cancel()
                        model.setTranslation(text)
                    case .warning(let message):
                        model.warning = message
                    }
                }
                // A cancelled request must not touch the popup: a newer one may own it.
                guard !Task.isCancelled else { return output.cancel() }
                output.finish()
                model.finishTranslation()
                if model.phase == .failed { model.failTranslation(tr("No translation returned")) }
            } catch {
                output.cancel()
                guard !Task.isCancelled else { return }
                model.failTranslation((error as? TranslationError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func prepareRetry(text: String, document: RichDocument?, from: Language?,
                              style: RewriteStyle, joinsLines: Bool, for model: TranslationPopupModel) {
        model.onRetry = { [weak self, weak model] in
            guard let self, let model else { return }
            self.runTranslationStream(text: text, document: document, from: from, style: style, joinsLines: joinsLines, into: model, useCache: false)
        }
        model.onProfileChange = { [weak self, weak model] profile in
            guard let self, let model else { return }
            model.profile = profile
            self.runTranslationStream(text: text, document: document, from: from, style: style, joinsLines: joinsLines, into: model)
        }
        model.onPromptChange = { [weak self, weak model] prompt in
            guard let self, let model else { return }
            model.prompt = prompt
            self.runTranslationStream(text: text, document: document, from: from, style: style, joinsLines: joinsLines, into: model)
        }
    }

    // MARK: - 写·输入改写

    func handleRewrite(action: ShortcutAction = .smartReplace) {
        guard AppSettings.isEnabled else { return }
        guard AccessibilityPermission.isGranted else {
            SettingsOpener.openPermission()
            return
        }
        guard !AppSettings.shouldSkipFrontmostApplication() else { return }
        let target = RewriteTarget.current()   // before any waiting
        startRewrite { [self] requestID in
            guard let cap = await SelectionCapture.captureForRewrite() else {
                guard isCurrentRewrite(requestID) else { return }
                presentCaptureFailure(tr("Couldn’t read text to rewrite. Select text, or place the cursor in an editable text field, then try again."))
                return
            }
            guard isCurrentRewrite(requestID) else { return }
            guard cap.text.count <= maximumInputCharacters else {
                presentCaptureFailure(tr("The text is too long (%@ characters; maximum %@).", "\(cap.text.count)", "\(maximumInputCharacters)"))
                return
            }
            await rewrite(cap, in: target, action: action, requestID: requestID)
        }
    }

    @discardableResult
    func startRewrite(_ work: @escaping @MainActor (_ requestID: UInt64) async -> Void) -> Task<Void, Never> {
        rewriteTask?.cancel()
        rewriteRequestID &+= 1
        let requestID = rewriteRequestID
        let task = Task { @MainActor in await work(requestID) }
        rewriteTask = task
        return task
    }

    func rewrite(_ cap: RewriteCapture, in target: RewriteTarget, action: ShortcutAction, requestID: UInt64) async {
        let style = AppSettings.rewriteStyle
        let source = ReplaceSource(target: target, original: cap.text, isWholeField: cap.isWholeField)
        let dir = targetOverride(for: action).map { (from: Language.detect(in: cap.text, native: nativeLanguage, foreign: foreignLanguage), to: $0) }
            ?? resolveDirection(text: cap.text, mode: AppSettings.rewriteDirection, isWrite: true)

        /// 弹窗显示译文 + Replace 按钮（顶部可改目标语言）
        @MainActor func showPreview() -> TranslationPopupModel {
            let anchor = PopupPositioner.anchorRect(element: cap.element, range: cap.selectedRange)
            let model = PopupController.shared.show(original: cap.text, target: dir.to, anchor: anchor, onReplace: nil)
            model.prompt = PromptStore.shared.rewritePrompt
            model.profile = LLMProfileStore.shared.defaultProfile
            model.onDismiss = { [weak self] in self?.streamTask?.cancel() }
            model.onReplace = { [weak self, weak model] in
                guard let self, let model else { return }
                self.replace(source, with: model)
            }
            model.onRetarget = { [weak self, weak model] newTarget in
                guard let self, let model else { return }
                model.targetLanguage = newTarget
                self.runTranslationStream(text: cap.text, document: cap.document, from: dir.from, style: style, joinsLines: false, into: model)
            }
            return model
        }

        /// The translation is ready but its place is gone or can't be confirmed: the user decides.
        @MainActor func showUnpasted(_ result: FormattedText) {
            let model = showPreview()
            prepareRetry(text: cap.text, document: cap.document, from: dir.from, style: style, joinsLines: false, for: model)
            model.usesPrompt = TranslationService.shared.provider().usesPrompt
            model.isMarkdown = result.isMarkdown
            model.setTranslation(result.string)
            model.finishTranslation()
            model.warningOffersRetry = false
            model.warning = target.field == nil
                ? tr("This app doesn’t say which text field is active, so nothing was replaced. Check the cursor, then click Replace or Copy.")
                : tr("The app or text field changed, so nothing was replaced. Replace goes back to the original field; Copy leaves it alone.")
        }

        if AppSettings.rewritePreview {
            guard isCurrentRewrite(requestID) else { return }
            runTranslationStream(text: cap.text, document: cap.document, from: dir.from, style: style, joinsLines: false, into: showPreview())
        } else {
            // 直接替换
            do {
                let translated = try await TranslationService.shared.translateFully(
                    text: cap.text, document: cap.document, from: dir.from, to: dir.to, style: style,
                    prompt: PromptStore.shared.rewritePrompt)
                guard isCurrentRewrite(requestID) else { return }
                let result = FormattedText(string: translated, isMarkdown: cap.document != nil,
                                           source: TranslationService.shared.provider().usesPrompt ? SymbolSource(cap.text) : nil)
                if await !TextReplacer.replace(with: result, selectAll: cap.isWholeField, hasFocus: { target.isFocused }),
                   isCurrentRewrite(requestID) { showUnpasted(result) }
            } catch {
                guard isCurrentRewrite(requestID) else { return }
                let model = showPreview()
                prepareRetry(text: cap.text, document: cap.document, from: dir.from, style: style, joinsLines: false, for: model)
                model.usesPrompt = TranslationService.shared.provider().usesPrompt
                model.failTranslation((error as? TranslationError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func isCurrentRewrite(_ requestID: UInt64) -> Bool {
        requestID == rewriteRequestID && !Task.isCancelled
    }

    private func targetOverride(for action: ShortcutAction) -> Language? {
        switch action {
        case .nativePopup, .nativeReplace: return nativeLanguage
        case .foreignPopup, .foreignReplace: return foreignLanguage
        case .smartPopup, .smartReplace: return nil
        }
    }
}
