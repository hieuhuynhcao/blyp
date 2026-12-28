import AppKit
import Combine

/// Downloads, checks and installs a new version, only after the user clicks Update.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Phase: Equatable { case idle, downloading(Double), installing, failed(UpdateError) }

    @Published private(set) var phase = Phase.idle
    var isBusy: Bool { switch phase { case .downloading, .installing: true; case .idle, .failed: false } }

    private let app: URL
    private let current: String
    private let requirement: String
    private let address: (String) -> URL?
    private let openDownloadPage: @MainActor () -> Void
    private let restart: @MainActor (_ app: URL, _ old: URL) throws -> Void
    private var task: Task<Void, Never>?

    init(app: URL = Bundle.main.bundleURL,
         current: String = UpdateChecker.installedVersion,
         requirement: String = UpdatePackage.requirement,
         address: @escaping (String) -> URL? = { UpdatePackage.address(of: $0) },
         openDownloadPage: @escaping @MainActor () -> Void = { UpdateChecker.shared.openDownloadPage() },
         restart: @escaping @MainActor (URL, URL) throws -> Void = { app, old in
             try UpdatePackage.reopenAfterQuit(app, old: old)
             NSApp.terminate(nil)
         }) {
        self.app = app
        self.current = current
        self.requirement = requirement
        self.address = address
        self.openDownloadPage = openDownloadPage
        self.restart = restart
    }

    @discardableResult
    func update(to version: String) -> Task<Void, Never>? {
        guard !isBusy else { return task }
        phase = .downloading(0)
        task = Task {
            do {
                // Everything temporary is gone by the time `restart` quits the app.
                let old = try await install(version)
                do { try restart(app, old) } catch {
                    // Still running the old version, so it belongs back in its place.
                    try? UpdatePackage.swap(old, with: app)
                    try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
                    throw UpdateError.cannotReplace
                }
                phase = .idle
            } catch let error as UpdateError {
                phase = .failed(error)
                if error == .cannotReplace { openDownloadPage() }
            } catch {
                phase = .idle   // cancelled
            }
        }
        return task
    }

    /// An error is about one attempt: it goes once the user checks again or another version is out.
    func clearError() { if case .failed = phase { phase = .idle } }

    /// Only the download can be cancelled; what follows takes a moment.
    func cancel() { if case .downloading = phase { task?.cancel() } }

    /// Returns where the replaced app is now.
    private func install(_ version: String) async throws -> URL {
        guard UpdatePackage.canReplace(app) else { throw UpdateError.cannotReplace }
        guard let url = address(version) else { throw UpdateError.network }
        let folder = FileManager.default.temporaryDirectory.appending(path: "BlypUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appending(path: "Blyp.dmg")
        try await UpdatePackage.download(url, to: image) { fraction in
            Task { @MainActor in if case .downloading = self.phase { self.phase = .downloading(fraction) } }
        }
        try Task.checkCancellation()
        phase = .installing

        let (app, current, requirement) = (app, current, requirement)
        return try await Task.detached {
            let volume = folder.appending(path: "volume")
            try UpdatePackage.mount(image, at: volume)
            defer { UpdatePackage.unmount(volume) }
            let source = volume.appending(path: "Blyp.app")
            try UpdatePackage.check(source, isVersion: version, newerThan: current, requirement: requirement)
            let staged = try UpdatePackage.stage(source, for: app)
            do {
                // Again, now on the copy that will be used.
                try UpdatePackage.check(staged, isVersion: version, newerThan: current, requirement: requirement)
                try UpdatePackage.swap(staged, with: app)
            } catch {
                try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
                throw error
            }
            return staged
        }.value
    }
}
