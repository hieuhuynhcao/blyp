import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(AppSettings.Keys.popupStyle) private var styleRaw = PopupStyle.glass.rawValue
    @AppStorage(AppSettings.Keys.popupSheetOpacity) private var sheetOpacity = Theme.Popup.defaultSheetOpacity
    @AppStorage(AppSettings.Keys.popupFontSize) private var fontSize = Theme.Popup.defaultFontSize
    @AppStorage(AppSettings.Keys.popupSize) private var popupSize: String?
    @AppStorage(AppSettings.Keys.popupPin, store: AppSettings.pinStore) private var pin: String?

    var body: some View {
        Form {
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
                SettingsSectionHeader(symbol: "circle.lefthalf.filled", color: .indigo,
                                      title: tr("Translation window"), subtitle: tr("Also applies to the floating icon"))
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
}
