import Network
import XCTest
@testable import TypeTide

/// Uses small made-up apps with ad hoc signatures, so no certificate is needed. Only the test of the real requirement
/// decides about Blyp's own signature; the others put a requirement in its place that their apps can meet.
@MainActor
final class UpdaterTests: XCTestCase {
    private var folder: URL!
    private var servers: [FileServer] = []
    private let lenient = #"identifier "com.hansel.blyp""#

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "UpdaterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        servers.forEach { $0.stop() }
        servers = []
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "Applications").path)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Checks

    func testRequirementIsTheOneReleasesAreSignedWith() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sha1 = try String(contentsOf: root.appending(path: "scripts/release-certificate.sha1"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        XCTAssertEqual(UpdatePackage.requirement, #"identifier "com.hansel.blyp" and certificate leaf = H"\#(sha1)""#)
    }

    func testAddressComesFromTheVersionAlone() {
        XCTAssertEqual(UpdatePackage.address(of: "1.2.3")?.absoluteString,
                       "https://github.com/hieuhuynhcao/blyp/releases/download/v1.2.3/Blyp-1.2.3.dmg")
        for bad in ["", "1.0/../../x", "https://evil.example", "1.2.3-beta.1", "1.0 "] { XCTAssertNil(UpdatePackage.address(of: bad), bad) }
    }

    func testOnlyTheExpectedAppIsAccepted() throws {
        let good = try makeApp("good")
        XCTAssertNoThrow(try check(good))
        XCTAssertThrowsError(try check(good, requirement: UpdatePackage.requirement), "ad hoc") { XCTAssertEqual($0 as? UpdateError, .untrusted) }

        let unsigned = try makeApp("unsigned", isSigned: false)
        XCTAssertThrowsError(try check(unsigned)) { XCTAssertEqual($0 as? UpdateError, .untrusted) }

        let changed = try makeApp("changed")
        try Data("#!/bin/sh\necho other\n".utf8).write(to: changed.appending(path: "Contents/MacOS/Blyp"))
        XCTAssertThrowsError(try check(changed), "changed after signing") { XCTAssertEqual($0 as? UpdateError, .untrusted) }

        let added = try makeApp("added")
        try Data("x".utf8).write(to: added.appending(path: "Contents/Resources/added.txt"))
        XCTAssertThrowsError(try check(added), "a file added after signing") { XCTAssertEqual($0 as? UpdateError, .untrusted) }

        let other = try makeApp("other", identifier: "com.example.other")
        XCTAssertThrowsError(try check(other)) { XCTAssertEqual($0 as? UpdateError, .untrusted) }
        XCTAssertThrowsError(try check(other, requirement: #"identifier "com.example.other""#), "bundle ID") { XCTAssertEqual($0 as? UpdateError, .untrusted) }

        let link = folder.appending(path: "link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: good)
        XCTAssertThrowsError(try check(link))
        XCTAssertThrowsError(try check(folder.appending(path: "missing.app")))
    }

    func testVersionMustBeTheAnnouncedOneAndNewer() throws {
        let app = try makeApp("app", version: "2.0.0")
        XCTAssertThrowsError(try check(app, version: "2.0.1"), "not the announced one") { XCTAssertEqual($0 as? UpdateError, .untrusted) }
        XCTAssertThrowsError(try check(app, current: "2.0.0"), "same") { XCTAssertEqual($0 as? UpdateError, .untrusted) }
        XCTAssertThrowsError(try check(app, current: "2.1.0"), "older") { XCTAssertEqual($0 as? UpdateError, .untrusted) }
        let demanding = try makeApp("demanding", minimum: "99.0")
        XCTAssertThrowsError(try check(demanding)) { XCTAssertEqual($0 as? UpdateError, .needsNewerMacOS("99.0")) }
    }

    // MARK: From the click to the restart

    func testUpdateReplacesTheAppAndRestarts() async throws {
        let installed = try makeInstalled()
        var restarted: (URL, URL)?
        let updater = try await updater(installed, image: goodImage()) {
            restarted = ($0, $1)
            XCTAssertEqual(self.leftovers(), [], "nothing runs after the app quits")
        }
        await updater.update(to: "2.0.0")?.value
        XCTAssertEqual(updater.phase, .idle)
        XCTAssertEqual(version(of: installed), "2.0.0")
        let old = try XCTUnwrap(restarted?.1)
        XCTAssertEqual(restarted?.0, installed)
        XCTAssertEqual(version(of: old), "1.0.0", "kept until the new one has opened")
        try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
        XCTAssertEqual(leftovers(), [])
    }

    func testRefusedPackagesLeaveTheInstalledAppAlone() async throws {
        let broken = folder.appending(path: "broken.dmg")
        try Data(repeating: 7, count: 5000).write(to: broken)
        let complete = try await goodImage()
        let truncated = folder.appending(path: "truncated.dmg")
        try Data(contentsOf: complete).dropLast(3000).write(to: truncated)
        // hdiutil takes seconds per image, so side by side.
        async let other = makeImage(makeApp("other", identifier: "com.example.other"))
        async let older = makeImage(makeApp("older", version: "0.9.0"))
        let cases: [(String, URL, UpdateError)] = [
            ("not an image", broken, .damaged),
            ("cut off", truncated, .damaged),
            ("another app", try await other, .untrusted),
            ("older than announced", try await older, .untrusted),
        ]
        for (name, image, error) in cases { try await expectRefusal(name, image, error) }
        try await expectRefusal("ad hoc", complete, .untrusted, requirement: UpdatePackage.requirement)
        try await expectRefusal("not found", complete, .network, status: "404 Not Found")
    }

    private func expectRefusal(_ name: String, _ image: URL, _ error: UpdateError, status: String = "200 OK",
                               requirement: String? = nil) async throws {
        let installed = try makeInstalled()
        let updater = try await updater(installed, image: image, status: status, requirement: requirement) { _, _ in XCTFail("\(name): restarted") }
        await updater.update(to: "2.0.0")?.value
        XCTAssertEqual(updater.phase, .failed(error), name)
        XCTAssertEqual(version(of: installed), "1.0.0", name)
        XCTAssertNoThrow(try check(installed, version: "1.0.0", current: "0.1"), "\(name): still intact")
        XCTAssertEqual(leftovers(), [], name)
    }

    func testNoNetwork() async throws {
        let installed = try makeInstalled()
        for address in ["http://127.0.0.1:9/Blyp.dmg", "https://blyp.invalid/Blyp.dmg"] {
            var pages = 0
            let updater = Updater(app: installed, current: "1.0.0", requirement: lenient, address: { _ in URL(string: address) },
                                  openDownloadPage: { pages += 1 }, restart: { _, _ in XCTFail() })
            await updater.update(to: "2.0.0")?.value
            XCTAssertEqual(updater.phase, .failed(.network))
            XCTAssertEqual(pages, 0)
        }
        XCTAssertEqual(version(of: installed), "1.0.0")
        XCTAssertEqual(leftovers(), [])
    }

    func testAnOldErrorDoesNotStay() async throws {
        let suite = "UpdaterTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let updater = Updater(app: try makeInstalled(), current: "1.0.0", requirement: lenient, address: { _ in nil },
                              openDownloadPage: {}, restart: { _, _ in XCTFail() })
        var latest = "2.0.0", isOffline = false
        let checker = UpdateChecker(defaults: defaults, current: "1.0.0", fetch: { _ in
            if isOffline { throw URLError(.notConnectedToInternet) }
            return (Data(#"{"tag_name":"v\#(latest)"}"#.utf8), 200)
        }, updater: updater)
        func fail() async {
            await updater.update(to: latest)?.value
            XCTAssertEqual(updater.phase, .failed(.network))
        }
        await checker.checkInBackground()
        await fail()
        await checker.checkInBackground()
        XCTAssertEqual(updater.phase, .failed(.network), "the same version again changes nothing")
        latest = "2.0.1"
        await checker.checkInBackground()
        XCTAssertEqual(updater.phase, .idle, "a newer version")
        await fail()
        await checker.checkNow()
        XCTAssertEqual(updater.phase, .idle, "Check Now")
        await fail()
        isOffline = true
        await checker.checkNow()
        XCTAssertEqual(updater.phase, .idle, "Check Now without a network")
    }

    func testCheckingDoesNotDisturbADownload() async throws {
        let silent = try FileServer(nil)
        defer { silent.stop() }
        let address = await silent.start()
        let updater = Updater(app: try makeInstalled(), current: "1.0.0", requirement: lenient, address: { _ in address },
                              openDownloadPage: { XCTFail() }, restart: { _, _ in XCTFail() })
        let task = updater.update(to: "2.0.0")
        updater.clearError()
        XCTAssertTrue(updater.isBusy)
        updater.cancel()
        await task?.value
    }

    /// Not installed and no download page, but the next try starts from the beginning and can succeed.
    func testAWrongSignatureCanBeTriedAgain() async throws {
        let installed = try makeInstalled()
        let other = try await makeImage(makeApp("other", identifier: "com.example.other")), good = try await goodImage()
        var addresses: [URL] = [], restarts = 0
        for image in [other, good] {
            let server = try FileServer(Data(contentsOf: image))
            servers.append(server)
            addresses.append(await server.start())
        }
        let updater = Updater(app: installed, current: "1.0.0", requirement: lenient, address: { _ in addresses.removeFirst() },
                              openDownloadPage: { XCTFail() }, restart: { _, old in
                                  restarts += 1
                                  try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
                              })
        await updater.update(to: "2.0.0")?.value
        XCTAssertEqual(updater.phase, .failed(.untrusted))
        XCTAssertEqual(version(of: installed), "1.0.0")
        XCTAssertTrue(UpdateError.untrusted.canRetry)
        await updater.update(to: "2.0.0")?.value
        XCTAssertEqual(updater.phase, .idle)
        XCTAssertEqual(version(of: installed), "2.0.0")
        XCTAssertEqual(restarts, 1)
    }

    func testCancelling() async throws {
        let installed = try makeInstalled()
        let silent = try FileServer(nil)
        defer { silent.stop() }
        let address = await silent.start()
        let updater = Updater(app: installed, current: "1.0.0", requirement: lenient, address: { _ in address },
                              openDownloadPage: { XCTFail() }, restart: { _, _ in XCTFail() })
        let task = updater.update(to: "2.0.0")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(updater.isBusy)
        updater.cancel()
        await task?.value
        XCTAssertEqual(updater.phase, .idle, "cancelling is not an error")
        XCTAssertEqual(version(of: installed), "1.0.0")
        XCTAssertEqual(leftovers(), [])
    }

    func testWithoutWritePermissionTheDownloadPageOpens() async throws {
        let installed = try makeInstalled()
        let applications = installed.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: applications)
        var pages = 0
        let updater = Updater(app: installed, current: "1.0.0", requirement: lenient, address: { _ in XCTFail("must not download"); return nil },
                              openDownloadPage: { pages += 1 }, restart: { _, _ in XCTFail() })
        await updater.update(to: "2.0.0")?.value
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: applications)
        XCTAssertEqual(updater.phase, .failed(.cannotReplace))
        XCTAssertEqual(pages, 1)
        XCTAssertEqual(version(of: installed), "1.0.0")
        XCTAssertFalse(UpdatePackage.canReplace(URL(filePath: "/private/var/folders/x/T/AppTranslocation/1/d/Blyp.app")))
    }

    func testOldAppGoesBackWhenTheRestartFails() async throws {
        let installed = try makeInstalled()
        var pages = 0
        let server = try await FileServer(Data(contentsOf: goodImage()))
        servers.append(server)
        let address = await server.start()
        let updater = Updater(app: installed, current: "1.0.0", requirement: lenient, address: { _ in address }, openDownloadPage: { pages += 1 }) { _, _ in throw CocoaError(.fileNoSuchFile) }
        await updater.update(to: "2.0.0")?.value
        XCTAssertEqual(updater.phase, .failed(.cannotReplace))
        XCTAssertEqual(pages, 1)
        XCTAssertEqual(version(of: installed), "1.0.0")
        XCTAssertEqual(leftovers(), [])
    }

    /// The script that waits for Blyp to quit; `/usr/bin/true` and `false` stand in for `open`.
    func testNewAppIsOpenedAfterQuittingAndTheOldOneReturnsIfThatFails() async throws {
        for (opener, expected) in [("/usr/bin/true", "2.0.0"), ("/usr/bin/false", "1.0.0")] {
            let installed = try makeInstalled(version: "2.0.0")
            let stage = folder.appending(path: "stage-\(expected)")
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            let old = stage.appending(path: "Blyp.app")
            try FileManager.default.moveItem(at: makeApp("old-\(expected)", version: "1.0.0"), to: old)
            let running = Process()
            running.executableURL = URL(filePath: "/bin/sleep")
            running.arguments = ["30"]
            try running.run()
            try UpdatePackage.reopenAfterQuit(installed, old: old, process: running.processIdentifier, opener: opener)
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "waits for Blyp to quit")
            running.terminate()
            for _ in 0..<50 where FileManager.default.fileExists(atPath: stage.path) { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path), opener)
            XCTAssertEqual(version(of: installed), expected, opener)
        }
    }

    // MARK: Helpers

    private func check(_ app: URL, version: String = "2.0.0", current: String = "1.0.0", requirement: String? = nil) throws {
        try UpdatePackage.check(app, isVersion: version, newerThan: current, requirement: requirement ?? lenient)
    }

    private func updater(_ installed: URL, image: URL, status: String = "200 OK", requirement: String? = nil,
                         restart: @escaping (URL, URL) throws -> Void) async throws -> Updater {
        let server = try FileServer(Data(contentsOf: image), status: status)
        servers.append(server)
        let address = await server.start()
        return Updater(app: installed, current: "1.0.0", requirement: requirement ?? lenient, address: { _ in address },
                       openDownloadPage: { XCTFail("no reason to open the download page") }, restart: restart)
    }

    private func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    private func leftovers() -> [String] {
        let temporary = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        return temporary.filter { $0.hasPrefix("BlypUpdate-") }
    }

    private func makeInstalled(version: String = "1.0.0") throws -> URL {
        let applications = folder.appending(path: "Applications")
        try? FileManager.default.removeItem(at: applications)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let app = applications.appending(path: "Blyp.app")
        try FileManager.default.moveItem(at: makeApp("installed-\(UUID().uuidString)", version: version), to: app)
        return app
    }

    private func makeApp(_ name: String, identifier: String = "com.hansel.blyp", version: String = "2.0.0",
                         minimum: String = "26.0", isSigned: Bool = true) throws -> URL {
        let app = folder.appending(path: "\(name)/Blyp.app")
        for part in ["MacOS", "Resources"] {
            try FileManager.default.createDirectory(at: app.appending(path: "Contents/\(part)"), withIntermediateDirectories: true)
        }
        let info: NSDictionary = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "Blyp", "CFBundlePackageType": "APPL",
                                  "CFBundleShortVersionString": version, "LSMinimumSystemVersion": minimum]
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        let executable = app.appending(path: "Contents/MacOS/Blyp")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        if isSigned { XCTAssertEqual(try Self.status("/usr/bin/codesign", ["--force", "--sign", "-", app.path]), 0) }
        return app
    }

    private static var goodImageData: Data?
    private func goodImage() async throws -> URL {
        if Self.goodImageData == nil { Self.goodImageData = try await Data(contentsOf: makeImage(makeApp("new"))) }
        let image = folder.appending(path: "good.dmg")
        try Self.goodImageData?.write(to: image)
        return image
    }

    private func makeImage(_ app: URL) async throws -> URL {
        let image = folder.appending(path: "\(UUID().uuidString).dmg")
        try await run("/usr/bin/hdiutil", ["create", "-quiet", "-volname", "Blyp", "-srcfolder", app.deletingLastPathComponent().path,
                                     "-fs", "HFS+", "-format", "UDZO", image.path])
        return image
    }

    private func run(_ tool: String, _ arguments: [String]) async throws {
        let status = try await Task.detached { try Self.status(tool, arguments) }.value
        XCTAssertEqual(status, 0, "\(tool) \(arguments)")
    }

    nonisolated private static func status(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

/// Answers every request on 127.0.0.1 with the same file, or never when there is none.
nonisolated private final class FileServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "FileServer")
    private let reply: Data?
    private var connections: [NWConnection] = []

    init(_ file: Data?, status: String = "200 OK") throws {
        reply = file.map { Data("HTTP/1.1 \(status)\r\nContent-Length: \($0.count)\r\nConnection: close\r\n\r\n".utf8) + $0 }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async -> URL {
        listener.newConnectionHandler = { [self] connection in
            connections.append(connection)
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [reply] _, _, _, _ in
                guard let reply else { return }
                connection.send(content: reply, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
        }
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .ready = $0 { continuation.resume() } }
            listener.start(queue: queue)
        }
        return URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/Blyp.dmg")!
    }

    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }
}
