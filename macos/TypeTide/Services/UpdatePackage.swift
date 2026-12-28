import AppKit
import Security

nonisolated enum UpdateError: Error, Equatable {
    case network, damaged, untrusted, needsNewerMacOS(String), cannotReplace

    var canRetry: Bool { self == .network || self == .damaged || self == .untrusted }
}

/// Everything about an update that doesn't need the interface: where it comes from, whether it is really Blyp,
/// and putting it in place of the installed app. Nothing here runs before the user clicks Update.
nonisolated enum UpdatePackage {
    /// What macOS itself knows Blyp by (`codesign -d -r-`). The certificate is the one in scripts/release-certificate.sha1.
    static let requirement = #"identifier "com.hansel.blyp" and certificate leaf = H"365d5a72dfd45181b9547a093741ae6cc40b4930""#

#if UPDATE_TEST
    private static let releases = "http://127.0.0.1:8931/releases/download"
#else
    private static let releases = "https://github.com/hieuhuynhcao/blyp/releases/download"
#endif

    /// Built here from the version number alone: no address in GitHub's answer is ever used.
    static func address(of version: String) -> URL? {
        guard version.wholeMatch(of: /[0-9]{1,6}(\.[0-9]{1,6}){0,3}/) != nil else { return nil }
        return URL(string: "\(releases)/v\(version)/Blyp-\(version).dmg")
    }

    // MARK: Download

    static func download(_ url: URL, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (temporary, response) = try await session.download(for: URLRequest(url: url, timeoutInterval: 30),
                                                                   delegate: DownloadDelegate(progress: progress))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.network }
            try FileManager.default.moveItem(at: temporary, to: file)
        } catch {
            try Task.checkCancellation()
            throw UpdateError.network
        }
    }

    private final class DownloadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Double) -> Void
        private var observation: NSKeyValueObservation?
        init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.progress.observe(\.fractionCompleted) { [progress] value, _ in progress(value.fractionCompleted) }
        }

        /// GitHub sends downloads on to its file server; never to an unencrypted one.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }
    }

    // MARK: Disk image

    /// Read-only, and not shown in the Finder. hdiutil checks the image's own checksum first.
    static func mount(_ image: URL, at folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", folder.path, image.path])
        else { throw UpdateError.damaged }
    }

    static func unmount(_ folder: URL) { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", folder.path]) }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: Checks

    /// The signature comes first: until it holds, nothing the app says about itself counts.
    static func check(_ app: URL, isVersion version: String, newerThan current: String,
                      system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                      requirement: String = requirement) throws {
        guard (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { throw UpdateError.damaged }
        var code: SecStaticCode?, rule: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSRestrictSymlinks)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else { throw UpdateError.untrusted }

        // Read from the file: `Bundle` remembers what it once read at a path.
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.hansel.blyp",
              info?["CFBundleShortVersionString"] as? String == version,
              UpdateChecker.isNewer(version, than: current),
              let minimum = info?["LSMinimumSystemVersion"] as? String else { throw UpdateError.untrusted }
        guard !UpdateChecker.isNewer(minimum, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
        else { throw UpdateError.needsNewerMacOS(minimum) }
    }

    // MARK: Installing

    /// False on a disk image, where macOS runs a quarantined app from a hidden copy, and in folders of other users.
    static func canReplace(_ app: URL) -> Bool {
        !app.path.contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.path)
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    /// A folder on the same disk as the app, so the two can trade places in one step.
    static func stage(_ source: URL, for app: URL) throws -> URL {
        do {
            let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
            let staged = folder.appending(path: "Blyp.app")
            do { try FileManager.default.copyItem(at: source, to: staged) } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return staged
        } catch { throw UpdateError.cannotReplace }
    }

    /// Swaps the two apps in a single step of the file system: at every moment one complete app is in place.
    /// Afterwards the old one is at `staged`.
    static func swap(_ staged: URL, with app: URL) throws {
        guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.cannotReplace }
    }

    /// Waits for this process to end, then opens the new app. If macOS refuses to, the old one goes back.
    static func reopenAfterQuit(_ app: URL, old: URL, process: Int32 = ProcessInfo.processInfo.processIdentifier,
                                opener: String = "/usr/bin/open") throws {
        let script = """
        while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done
        if ! "$4" "$2"; then
          /bin/mv "$2" "$3.new" && /bin/mv "$3" "$2" && "$4" "$2"
        fi
        /bin/rm -rf "$(/usr/bin/dirname "$3")"
        """
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", script, "blyp-update", String(process), app.path, old.path, opener]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
    }
}
