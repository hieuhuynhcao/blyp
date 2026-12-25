import SwiftUI

/// Shown when Blyp runs without the Accessibility permission although the guide was finished.
struct PermissionView: View {
    let finish: () -> Void
    @State private var hasPermission: Bool

    init(hasPermission: Bool = AccessibilityPermission.isGranted, finish: @escaping () -> Void) {
        self.finish = finish
        _hasPermission = State(initialValue: hasPermission)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: hasPermission ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(hasPermission ? Theme.success : Theme.warning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hasPermission ? tr("Permission granted") : tr("Blyp needs the Accessibility permission"))
                            .font(.title.bold())
                        Text(hasPermission ? tr("Your shortcuts work again.")
                                           : tr("Without it, Blyp can’t read or replace text. The permission can be lost after an update."))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                if hasPermission {
                    Button(tr("Done"), action: finish)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    step(1, tr("Open System Settings → Privacy & Security → Accessibility (called Device Control and Data Access on some macOS versions)."))
                    step(2, tr("If Blyp is in the list, select it and click − to remove it. Turning its switch off and on isn’t enough."))
                    step(3, tr("Come back and click Grant Permission to add Blyp again, or click + and choose it. Then turn its switch on."))
                    HStack {
                        Button(tr("Open System Settings")) { AccessibilityPermission.openSystemSettings() }
                            .buttonStyle(.borderedProminent)
                        Button(tr("Grant Permission")) { AccessibilityPermission.request() }
                        Button(tr("Show Current App")) { AccessibilityPermission.revealCurrentApp() }
                        Spacer()
                        Button(tr("Later"), action: finish)
                    }
                    SettingsNote(text: tr("This screen updates by itself once the permission is on."))
                }
            }
            .padding(28)
            .frame(maxWidth: 680, alignment: .leading)
        }
        .tint(Theme.accent)
        .task {
            // Only while this screen is visible.
            while !Task.isCancelled, !hasPermission {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                hasPermission = AccessibilityPermission.isGranted
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)").font(.callout.bold()).foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
                .background(Theme.accentSoft, in: .circle)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
        }
        .accessibilityElement(children: .combine)
    }
}
