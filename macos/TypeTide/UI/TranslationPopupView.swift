//
//  TranslationPopupView.swift
//  TypeTide
//
//  划词翻译弹窗内容（流式展示）。
//

import SwiftUI
import AppKit
import Combine

@MainActor
final class TranslationPopupModel: ObservableObject {
    enum Phase: Equatable {
        case waiting
        case flowing
        case complete
        case failed
    }

    @Published var original: String
    @Published var translation: String = ""
    /// `translation` is Markdown because the source had formatting.
    @Published var isMarkdown = false
    @Published var errorText: String?
    @Published private(set) var phase: Phase = .waiting
    /// 当前目标语言（弹窗顶部可改选，触发 onRetarget 重新翻译）
    @Published var targetLanguage: Language
    /// While pinned, clicking elsewhere keeps the popup open.
    @Published var isPinned = false
    @Published var prompt = PromptTemplate.general
    /// The LLM translating here; switching it doesn't change the default.
    @Published var profile = LLMProfile.apple
    /// False when the backend isn't an LLM, so the popup says prompts don't apply.
    @Published var usesPrompt = true
    /// The result is shown but probably isn't a full translation.
    @Published var warning: String?
    var warningOffersRetry = true

    /// 复制译文
    var onCopy: ((_ plainOnly: Bool) -> Void)?
    /// 替换原文（读模式可选；为 nil 时不显示）
    var onReplace: (() -> Void)?
    /// 用户在弹窗里改选目标语言时回调（按新目标重新翻译）
    var onRetarget: ((Language) -> Void)?
    /// Translate again with the backend, ignoring the cache.
    var onRetry: (() -> Void)?
    var onPromptChange: ((PromptTemplate) -> Void)?
    var onProfileChange: ((LLMProfile) -> Void)?
    /// 弹窗关闭时取消仍在进行的请求
    var onDismiss: (() -> Void)?

    var result: FormattedText { .init(string: translation, isMarkdown: isMarkdown) }
    var isTranslating: Bool { phase == .waiting || phase == .flowing }

    init(original: String, target: Language) {
        self.original = original
        self.targetLanguage = target
    }

    func resetTranslation() {
        translation = ""
        errorText = nil
        warning = nil
        warningOffersRetry = true
        phase = .waiting
    }

    func appendTranslation(_ delta: String) {
        guard !delta.isEmpty else { return }
        translation += delta
        phase = .flowing
    }

    func setTranslation(_ text: String) {
        guard !text.isEmpty else { return }
        translation = text
        phase = .flowing
    }

    func finishTranslation() {
        phase = translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .failed : .complete
    }

    func failTranslation(_ message: String) {
        errorText = message
        phase = .failed
    }
}

struct TranslationPopupView: View {
    @ObservedObject var model: TranslationPopupModel
    /// Fixed while the popup is open; the surface behind this view is created with it.
    private let isGlass = AppSettings.popupStyle == .glass
    @AppStorage(AppSettings.Keys.popupSheetOpacity) private var sheetOpacity = Theme.Popup.defaultSheetOpacity
    @AppStorage(AppSettings.Keys.popupFontSize) private var fontSize = Theme.Popup.defaultFontSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: Theme.Popup.headerHeight)
            sheet
            profileRow.frame(height: Theme.Popup.profileHeight)
            footer.frame(height: Theme.Popup.footerHeight)
        }
        .opacity(appeared || reduceMotion ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PopupFrame(isGlass: isGlass))
        .tint(Theme.accent)
        .onAppear { withAnimation(.easeOut(duration: Theme.Popup.motion)) { appeared = true } }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 4) {
            Image(nsImage: BrandIcon.templateImage)
                .resizable()
                .scaledToFit()
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
            targetMenu
            promptMenu
            if model.isTranslating {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.leading, 4)
                    .accessibilityLabel(tr("Translating"))
            }
            Spacer(minLength: 0)
            iconButton(model.isPinned ? "pin.fill" : "pin",
                       label: model.isPinned ? tr("Unpin") : tr("Pin"),
                       help: model.isPinned ? tr("Unpin: clicking elsewhere closes this window")
                                            : tr("Pin: keep open when clicking elsewhere"),
                       tint: model.isPinned ? Theme.accent : nil) { model.isPinned.toggle() }
            moreMenu
            iconButton("xmark", label: tr("Close translation"), help: tr("Close (Esc)")) {
                PopupController.shared.close()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, Theme.Popup.inset)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
    }

    /// 目标语言下拉：即时把当前译文重定向到任意语言（含第三种语言）
    private var targetMenu: some View {
        Menu {
            ForEach(Language.allCases) { lang in
                Button {
                    guard lang != model.targetLanguage else { return }
                    model.onRetarget?(lang)
                } label: {
                    if lang == model.targetLanguage {
                        Label(lang.displayName, systemImage: "checkmark")
                    } else {
                        Text(lang.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(model.targetLanguage.shortName).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .frame(height: Theme.Control.minimumHitSize)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tr("Translate into another language"))
        .accessibilityLabel(tr("Target language"))
        .accessibilityValue(model.targetLanguage.shortName)
    }

    @ViewBuilder
    private var promptMenu: some View {
        if model.onPromptChange == nil {
            EmptyView()   // nothing to translate, e.g. no text was captured
        } else if model.usesPrompt {
            Menu {
                ForEach(PromptStore.shared.templates) { template in
                    Button {
                        guard template != model.prompt else { return }
                        model.onPromptChange?(template)
                    } label: {
                        if template.id == model.prompt.id {
                            Label(template.displayName, systemImage: "checkmark")
                        } else {
                            Text(template.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(model.prompt.displayName).font(.system(size: 12)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .padding(.horizontal, 6)
                .frame(height: Theme.Control.minimumHitSize)
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(tr("Translate again with another prompt"))
            .accessibilityLabel(tr("Prompt"))
            .accessibilityValue(model.prompt.displayName)
        } else {
            Text(tr("No prompt"))
                .font(.system(size: 12))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .help(tr("Apple Translation isn't an LLM, so prompts don't apply. Choose another LLM below to use them."))
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(tr("Copy as Plain Text")) { model.onCopy?(true) }
                .disabled(model.phase != .complete)
            Divider()
            Button(tr("Automatic Size")) { PopupController.shared.useAutomaticSize() }
                .disabled(AppSettings.popupSize == nil)
            Divider()
            Button(tr("Settings…")) { SettingsOpener.open() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .frame(width: Theme.Control.minimumHitSize, height: Theme.Control.minimumHitSize)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tr("More"))
        .accessibilityLabel(tr("More options"))
    }

    private func iconButton(_ symbol: String, label: String, help: String, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? .primary)
        }
        .buttonStyle(PopupIconButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }

    // MARK: Text

    private var sheet: some View {
        Group {
            if let error = model.errorText {
                ScrollView {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warning)
                            .accessibilityHidden(true)
                        Text(error)
                            .foregroundStyle(Color(nsColor: Theme.Popup.text))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                    .padding(Theme.Popup.textInset.width)
                }
            } else {
                let waiting = model.translation.isEmpty
                VStack(spacing: 0) {
                    if let warning = model.warning { warningBanner(warning) }
                    TranslationTextView(text: waiting ? .init(string: model.original) : model.result,
                                        fontSize: fontSize,
                                        color: waiting ? Theme.Popup.secondaryText : Theme.Popup.text,
                                        label: waiting ? tr("Original text, translating") : tr("Translation"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PopupSheetBackground(opacity: sheetOpacity) }
        .overlay {
            ZStack {
                if model.isTranslating {
                    TranslatingBorder(cornerRadius: Theme.Popup.sheetRadius, isAnimated: !reduceMotion)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.Popup.motion), value: model.isTranslating)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(.rect(cornerRadius: Theme.Popup.sheetRadius, style: .continuous))
        .padding(.horizontal, Theme.Popup.inset)
    }

    private func warningBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: Theme.Popup.text))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.warningOffersRetry {
                Button(tr("Retry")) { model.onRetry?() }
                    .buttonStyle(PopupCapsuleButtonStyle(isProminent: true))
                    .font(.system(size: 11))
            }
        }
        .padding(8)
        .background(Theme.warning.opacity(0.14))
    }

    // MARK: LLM

    /// Always visible, so it's clear where the text goes.
    private var profileRow: some View {
        HStack(spacing: 0) {
            if model.onProfileChange != nil {
                Menu {
                    ForEach(LLMProfileStore.shared.profiles) { profile in
                        Button {
                            guard profile != model.profile else { return }
                            model.onProfileChange?(profile)
                        } label: {
                            if profile.id == model.profile.id {
                                Label(profile.label, systemImage: "checkmark")
                            } else {
                                Text(profile.label)
                            }
                        }
                    }
                    Divider()
                    Button(tr("Manage LLMs…")) { SettingsOpener.open() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.profile.isOnDevice ? "laptopcomputer" : "cloud")
                            .font(.system(size: 10))
                        Text(model.profile.name).lineLimit(1).truncationMode(.middle)
                        Text("· \(model.profile.place)").fixedSize()
                        Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
                    }
                    .font(.system(size: 11))
                    .padding(.horizontal, 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(model.profile.isOnDevice ? tr("Translated on this Mac. Click to use another LLM.")
                                               : tr("The text is sent to %@. Click to use another LLM.", URL(string: model.profile.baseURL)?.host() ?? "cloud"))
                .accessibilityLabel("LLM")
                .accessibilityValue(model.profile.label)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Popup.inset + 2)
        .padding(.top, 2)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 2) {
            iconButton("textformat.size.smaller", label: tr("Smaller text"), help: tr("Smaller text")) { changeFont(by: -1) }
                .disabled(fontSize <= Theme.Popup.fontSizes.lowerBound)
            iconButton("textformat.size.larger", label: tr("Larger text"), help: tr("Larger text")) { changeFont(by: 1) }
                .disabled(fontSize >= Theme.Popup.fontSizes.upperBound)
            if model.errorText == nil, model.onRetry != nil {
                iconButton("arrow.clockwise", label: tr("Translate again"), help: tr("Translate again, ignoring the saved result")) {
                    model.onRetry?()
                }
                .disabled(model.isTranslating)
            }
            Spacer(minLength: 4)
            if model.errorText != nil {
                if model.onRetry != nil {
                    Button { model.onRetry?() } label: { Label(tr("Retry"), systemImage: "arrow.clockwise") }
                        .buttonStyle(PopupCapsuleButtonStyle(isProminent: true))
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        model.onCopy?(false)
                        copied = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            copied = false
                        }
                    } label: {
                        Label(copied ? tr("Copied") : tr("Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(PopupCapsuleButtonStyle(isProminent: false))
                    .accessibilityHint(tr("Copies the complete translation to the clipboard"))

                    if model.onReplace != nil {
                        Button { model.onReplace?() } label: {
                            Label(tr("Replace"), systemImage: "arrow.left.arrow.right")
                        }
                        .buttonStyle(PopupCapsuleButtonStyle(isProminent: true))
                        .accessibilityHint(tr("Replaces the selected text with the translation"))
                    }
                }
                // Copying or pasting half a translation is never useful.
                .disabled(model.phase != .complete)
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.Popup.inset + 2)
    }

    private func changeFont(by delta: Double) {
        let range = Theme.Popup.fontSizes
        fontSize = min(max(fontSize + delta, range.lowerBound), range.upperBound)
    }
}

/// The one glass layer of a floating panel; its content uses plain fills.
/// AppKit's glass view is used because a SwiftUI `glassEffect` gives the panel a square shadow.
enum PopupSurface {
    @MainActor
    static func wrap(_ content: NSView, cornerRadius: CGFloat) -> NSView {
        guard AppSettings.popupStyle == .glass else { return content }
        // A light tint keeps header and footer symbols legible over bright or busy windows.
        let tint = Theme.Popup.sheet.withAlphaComponent(0.35)
        guard #available(macOS 26, *), !Compatibility.forcesMacOS15 else {
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            return BlurSurface(content, cornerRadius: cornerRadius, tint: solid ? Theme.Popup.sheet : tint)
        }
        let glass = NSGlassEffectView()
        glass.cornerRadius = cornerRadius
        glass.tintColor = tint
        glass.contentView = content
        // Glass draws its own shadow, which the window would cut off as a square behind each corner.
        let clip = NSView(frame: glass.frame)
        clip.wantsLayer = true
        clip.layer?.cornerRadius = cornerRadius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]
        clip.addSubview(glass)
        return clip
    }
}

/// The panel's background before macOS 26, which has no glass.
final class BlurSurface: NSView {
    let blur = NSVisualEffectView()
    private let cornerRadius: CGFloat

    init(_ content: NSView, cornerRadius: CGFloat, tint: NSColor) {
        self.cornerRadius = cornerRadius
        super.init(frame: content.frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active   // the panel is usually not the active window
        let overlay = NSBox()   // unlike a layer, follows light and dark
        overlay.boxType = .custom
        overlay.borderWidth = 0
        overlay.fillColor = tint
        blur.addSubview(overlay)
        // Next to the blur, not inside it: there macOS would fade the text.
        addSubview(blur)
        addSubview(content)
        for view in [blur, overlay, content] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The blur itself is drawn outside the app, where only a mask image rounds it.
    override func layout() {
        super.layout()
        guard blur.maskImage?.size != bounds.size else { return }
        blur.maskImage = NSImage(size: bounds.size, flipped: false) { [cornerRadius] rect in
            NSColor.black.setFill()
            NSBezierPath(cgPath: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect).cgPath).fill()
            return true
        }
    }
}

private struct PopupFrame: ViewModifier {
    let isGlass: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Popup.cornerRadius, style: .continuous)
        content
            .background(isGlass ? .clear : Color(nsColor: .windowBackgroundColor))
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.2),
                                   lineWidth: contrast == .increased ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
    }
}

private struct PopupSheetBackground: View {
    let opacity: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let solid = reduceTransparency || contrast == .increased
        let range = Theme.Popup.sheetOpacities
        Color(nsColor: Theme.Popup.sheet)
            .opacity(solid ? 1 : min(max(opacity, range.lowerBound), range.upperBound))
    }
}

private struct PopupIconButtonStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: Theme.Control.minimumHitSize, height: Theme.Control.minimumHitSize)
            .background(.primary.opacity(configuration.isPressed ? 0.18 : hovering && isEnabled ? 0.09 : 0),
                        in: .circle)
            .contentShape(.circle)
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { hovering = $0 }
    }
}

/// System bordered styles turn gray here because the panel is usually not the active window.
private struct PopupCapsuleButtonStyle: ButtonStyle {
    let isProminent: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .frame(height: 24)
            .foregroundStyle(isProminent ? Color.white : .primary)
            .background {
                if isProminent {
                    Capsule().fill(Theme.accent)
                        .brightness(configuration.isPressed ? -0.12 : hovering && isEnabled ? -0.05 : 0)
                } else {
                    Capsule().fill(.primary.opacity(configuration.isPressed ? 0.24 : hovering && isEnabled ? 0.16 : 0.1))
                }
            }
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}
