import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(AppSettings.Keys.popupStyle) private var styleRaw = PopupStyle.glass.rawValue
    @AppStorage(AppSettings.Keys.popupSheetOpacity) private var sheetOpacity = Theme.Popup.defaultSheetOpacity
    @AppStorage(AppSettings.Keys.popupFontSize) private var fontSize = Theme.Popup.defaultFontSize
    @AppStorage(AppSettings.Keys.popupSize) private var popupSize: String?

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $styleRaw) {
                    ForEach(PopupStyle.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                SettingsNote(text: "Minimal uses a plain background without glass. Choose it for the lightest rendering.")

                Slider(value: $sheetOpacity, in: Theme.Popup.sheetOpacities) {
                    Text("Text background")
                } minimumValueLabel: {
                    Text("Clearer").font(.caption)
                } maximumValueLabel: {
                    Text("Solid").font(.caption)
                }
                SettingsNote(text: "The range keeps text readable on any background. Reduce Transparency and Increase Contrast in System Settings always make it solid.")
            } header: {
                SettingsSectionHeader(symbol: "circle.lefthalf.filled", color: .indigo,
                                      title: "Translation window", subtitle: "Also applies to the floating icon")
            }

            Section {
                Stepper("Text size: \(Int(fontSize)) pt", value: $fontSize, in: Theme.Popup.fontSizes, step: 1)
                HStack {
                    Text(popupSize == nil ? "Window size follows the text" : "Window size is the one you dragged")
                    Spacer()
                    Button("Use Automatic Size") { popupSize = nil }.disabled(popupSize == nil)
                }
            } header: {
                SettingsSectionHeader(symbol: "textformat.size", color: .blue, title: "Text and size")
            }
        }
        .settingsPage("Appearance")
    }
}
