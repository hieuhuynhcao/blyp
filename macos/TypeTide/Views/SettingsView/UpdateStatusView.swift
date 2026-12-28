import SwiftUI

/// "Blyp X is available" with its Update button, then how the update is going. Shown in the banner and under Updates.
struct UpdateStatusView: View {
    let version: String
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            switch updater.phase {
            case .idle:
                Text(tr("Blyp %@ is available", version))
                Spacer()
                updateButton(tr("Update"))
            case .downloading(let fraction):
                Text(tr("Downloading Blyp %@…", version))
                ProgressView(value: min(max(fraction, 0), 1))
                Button(tr("Cancel")) { updater.cancel() }.controlSize(.small)
            case .installing:
                Text(tr("Installing Blyp %@…", version))
                Spacer()
                ProgressView().controlSize(.small)
            case .failed(let error):
                Text(message(error)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                switch error {
                case .network, .damaged: updateButton(tr("Try Again"))
                case .cannotReplace: Button(tr("Open Download Page")) { UpdateChecker.shared.openDownloadPage() }.controlSize(.small)
                case .untrusted, .needsNewerMacOS: EmptyView()
                }
            }
        }
    }

    private func updateButton(_ title: String) -> some View {
        Button(title) { updater.update(to: version) }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
    }

    private func message(_ error: UpdateError) -> String {
        switch error {
        case .network: tr("Can’t download the update. Check your connection and try again.")
        case .damaged: tr("The downloaded file is damaged, so nothing was installed.")
        case .untrusted: tr("The downloaded file isn’t the expected Blyp version, so nothing was installed.")
        case .needsNewerMacOS(let minimum): tr("Blyp %@ needs macOS %@ or later.", version, minimum)
        case .cannotReplace: tr("Blyp can’t update itself where it is installed. Install the new version from the download page.")
        }
    }
}
