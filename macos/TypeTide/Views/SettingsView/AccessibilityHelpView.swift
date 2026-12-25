import SwiftUI

/// Shared recovery instructions for onboarding and Settings. Authorization remains
/// an explicit action in macOS; revealing the bundle avoids granting an old copy.
struct AccessibilityHelpView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsNote(text: tr("1. In the macOS prompt, choose Open System Settings.\n2. Enable Blyp under Privacy & Security → Accessibility (called Device Control and Data Access on some macOS versions).\n3. Return here; permission status refreshes automatically."))
            HStack {
                Button(tr("Open System Settings")) { AccessibilityPermission.openSystemSettings() }
                Button(tr("Show Current App")) { AccessibilityPermission.revealCurrentApp() }
            }.controlSize(.small)
            DisclosureGroup(tr("Blyp is missing or permission still fails")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Click Show Current App, then drag the revealed Blyp.app into the permission list, or use + to select it. Enable its switch."))
                    Text(tr("If a previous copy already appears, remove that Blyp entry with − and add this running copy again. Quit and reopen Blyp if macOS requests it."))
                    Text(tr("Current app: %@", Bundle.main.bundleURL.path))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }.font(.caption).foregroundStyle(.secondary)
            }.font(.caption)
        }
    }
}
