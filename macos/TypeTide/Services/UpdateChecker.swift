import AppKit
import Combine

/// Asks GitHub for the latest version number at most once a day, and only tells the user.
/// `Updater` installs the version, and only after a click.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum Key {
        static let automatic = "checksForUpdates"
        static let lastCheck = "lastUpdateCheck"
        static let latest = "latestVersion"
        static let announced = "announcedVersion"
    }
    enum Status { case idle, checking, upToDate, failed }
    typealias Fetch = (URL) async throws -> (Data, Int)

    /// Fixed, so a changed answer from the server can't send the user elsewhere.
    static let downloadPage = URL(string: "https://github.com/hieuhuynhcao/blyp/releases/latest")!
#if UPDATE_TEST   // Only for trying an update by hand (docs/signing.md); never set for a release.
    private static let endpoint = URL(string: "http://127.0.0.1:8931/latest")!
    private static let firstWait = Duration.seconds(5)
#else
    private static let endpoint = URL(string: "https://api.github.com/repos/hieuhuynhcao/blyp/releases/latest")!
    private static let firstWait = Duration.seconds(180)
#endif
    private static let day: TimeInterval = 24 * 60 * 60

    @Published private(set) var newVersion: String?
    @Published private(set) var status = Status.idle
    var announce: (String) -> Void = { _ in }

    private let defaults: UserDefaults
    private let current: String
    private let fetch: Fetch
    private let updater: Updater
    private var schedule: Task<Void, Never>?

    static let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    init(defaults: UserDefaults = .standard,
         current: String = UpdateChecker.installedVersion,
         fetch: @escaping Fetch = UpdateChecker.request,
         updater: Updater = .shared) {
        self.updater = updater
        self.defaults = defaults
        self.current = current
        self.fetch = fetch
        // Found on an earlier run and still not installed.
        newVersion = defaults.string(forKey: Key.latest).flatMap { Self.isNewer($0, than: current) ? $0 : nil }
    }

    var isAutomatic: Bool { defaults.object(forKey: Key.automatic) as? Bool ?? true }

    /// Never at launch: the first check waits a few minutes, then one task sleeps until the next is due.
    func start() {
        guard schedule == nil else { return }
        schedule = Task {
            try? await Task.sleep(for: Self.firstWait)
            while !Task.isCancelled {
                var wait = Self.day
                if isAutomatic {
                    wait = timeUntilDue()
                    if wait <= 0 { wait = await checkInBackground() ? Self.day : 60 * 60 }
                }
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(60))
            }
        }
    }

    func timeUntilDue(now: Date = .now) -> TimeInterval {
        guard let last = defaults.object(forKey: Key.lastCheck) as? Date, last <= now else { return 0 }
        return Self.day - now.timeIntervalSince(last)
    }

    /// Each version is announced once, and not if the user just asked and reads the answer in Settings.
    @discardableResult
    func checkInBackground() async -> Bool {
        let succeeded = await check()
        if let newVersion, defaults.string(forKey: Key.announced) != newVersion {
            defaults.set(newVersion, forKey: Key.announced)
            announce(newVersion)
        }
        return succeeded
    }

    func checkNow() async {
        updater.clearError()
        await check()
        if let newVersion { defaults.set(newVersion, forKey: Key.announced) }
    }

    @discardableResult
    func check() async -> Bool {
        guard status != .checking else { return true }
        status = .checking
        do {
            let (data, code) = try await fetch(Self.endpoint)
            // 404: nothing has been released yet.
            let latest = code == 404 ? current : try Self.version(in: data, status: code)
            defaults.set(Date.now, forKey: Key.lastCheck)
            defaults.set(latest, forKey: Key.latest)
            let found = Self.isNewer(latest, than: current) ? latest : nil
            if found != newVersion { updater.clearError() }
            newVersion = found
            status = .upToDate
            return true
        } catch {
            status = .failed
            return false
        }
    }

    func openDownloadPage() { NSWorkspace.shared.open(Self.downloadPage) }

    static func version(in data: Data, status: Int) throws -> String {
        struct Release: Decodable { let tag_name: String }
        guard status == 200 else { throw URLError(.badServerResponse) }
        let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
        guard let match = tag.wholeMatch(of: /v?([0-9]{1,6}(?:\.[0-9]{1,6}){0,3})/) else { throw URLError(.cannotParseResponse) }
        return String(match.1)
    }

    nonisolated static func isNewer(_ version: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            let numbers = text.split(separator: ".").map { Int($0) ?? 0 }
            return numbers + Array(repeating: 0, count: max(0, 4 - numbers.count))
        }
        return parts(current).lexicographicallyPrecedes(parts(version))
    }

    private static func request(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Ephemeral: no cookies or cache left on disk.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
