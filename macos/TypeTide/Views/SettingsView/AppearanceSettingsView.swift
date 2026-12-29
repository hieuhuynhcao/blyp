import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(AppSettings.Keys.appAppearance) private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage(AppSettings.Keys.floatingButtonStyle) private var buttonRaw = FloatingButtonStyle.blyp.rawValue
    @AppStorage(AppSettings.Keys.selectionTrigger) private var trigger = SelectionTrigger.none.rawValue
    @AppStorage(AppSettings.Keys.popupStyle) private var styleRaw = PopupStyle.glass.rawValue
    @AppStorage(AppSettings.Keys.popupSheetOpacity) private var sheetOpacity = Theme.Popup.defaultSheetOpacity
    @AppStorage(AppSettings.Keys.popupFontSize) private var fontSize = Theme.Popup.defaultFontSize
    @AppStorage(AppSettings.Keys.popupSize) private var popupSize: String?
    @AppStorage(AppSettings.Keys.popupPin, store: AppSettings.pinStore) private var pin: String?

    var body: some View {
        Form {
            Section {
                Picker(tr("Display mode"), selection: appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                SettingsSectionHeader(symbol: "sun.max.fill", color: .orange, title: tr("Display mode"))
            }

            Section {
                FloatingButtonPicker(selection: buttonStyle)
                if trigger != SelectionTrigger.icon.rawValue {
                    SettingsNote(text: tr("The floating button is off. To turn it on, open %@ and choose “%@” for “%@”.",
                                          PreferencesSection.behavior.title, SelectionTrigger.icon.displayName, tr("After selecting text")))
                }
            } header: {
                SettingsSectionHeader(symbol: "circle.circle.fill", color: Theme.accent, title: tr("Floating button"))
            }

            Section {
                Picker(tr("Style"), selection: $styleRaw) {
                    ForEach(PopupStyle.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                SettingsNote(text: tr("Minimal uses a plain background without glass. Choose it for the lightest rendering."))

                Slider(value: $sheetOpacity, in: Theme.Popup.sheetOpacities) {
                    Text(tr("Text background"))
                } minimumValueLabel: {
                    Text(tr("Clearer")).font(.caption)
                } maximumValueLabel: {
                    Text(tr("Solid")).font(.caption)
                }
                SettingsNote(text: tr("The range keeps text readable on any background. Reduce Transparency and Increase Contrast in System Settings always make it solid."))
            } header: {
                SettingsSectionHeader(symbol: "circle.lefthalf.filled", color: .indigo, title: tr("Translation window"))
            }

            Section {
                Stepper(tr("Text size: %@ pt", "\(Int(fontSize))"), value: $fontSize, in: Theme.Popup.fontSizes, step: 1)
                HStack {
                    Text(pin != nil ? tr("The window is pinned: it keeps its place and size") : popupSize == nil ? tr("Window size follows the text") : tr("Window size is the one you dragged"))
                    Spacer()
                    Button(tr("Use Automatic Size")) { popupSize = nil }.disabled(popupSize == nil || pin != nil)
                }
            } header: {
                SettingsSectionHeader(symbol: "textformat.size", color: .blue, title: tr("Text and size"))
            }
        }
        .settingsPage(tr("Appearance"))
    }

    // An unknown stored value counts as the default.
    private var appearance: Binding<AppAppearance> {
        Binding { AppAppearance(rawValue: appearanceRaw) ?? .system } set: { appearanceRaw = $0.rawValue; $0.apply() }
    }
    private var buttonStyle: Binding<FloatingButtonStyle> {
        Binding { FloatingButtonStyle(rawValue: buttonRaw) ?? .blyp } set: { buttonRaw = $0.rawValue }
    }
}

/// The buttons as they look next to a selection. Click one, or use the arrow keys.
private struct FloatingButtonPicker: View {
    @Binding var selection: FloatingButtonStyle

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(FloatingButtonStyle.allCases) { style in
                let isSelected = style == selection
                Button { selection = style } label: {
                    VStack(spacing: 4) {
                        FloatingButtonFace(style: style)
                            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                            .padding(5)
                            .overlay { if isSelected { Circle().strokeBorder(.primary, lineWidth: 2) } }
                            .overlay(alignment: .bottomTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(Color(nsColor: .windowBackgroundColor), .primary)
                                }
                            }
                        Text(style.displayName)
                            .font(.caption)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel(style.displayName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        // Reached with Tab even when Keyboard Navigation is off in System Settings.
        .focusable(interactions: .edit)
        .onMoveCommand { direction in
            switch direction {
            case .left: selection = selection.next(-1)
            case .right: selection = selection.next(1)
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Floating button"))
    }
}
