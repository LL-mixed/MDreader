import XCTest

final class MacInstallerTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!
    private var source: URL!
    private var destination: URL!

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        source = root.appendingPathComponent("Build Products/MDreader.app", isDirectory: true)
        destination = root.appendingPathComponent("MDreader.app", isDirectory: true)
        try makeBundle(source, version: "new")
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: root)
    }

    private func makeBundle(_ url: URL, version: String, id: String = MacInstaller.bundleID) throws {
        let contents = url.appendingPathComponent("Contents")
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"],
            format: .xml, options: 0
        )
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try version.write(to: url.appendingPathComponent("version"), atomically: true, encoding: .utf8)
    }

    private func version(_ url: URL) throws -> String {
        try String(contentsOf: url.appendingPathComponent("version"), encoding: .utf8)
    }

    private func installer(
        verify: @escaping (URL) throws -> Void = { _ in },
        quit: @escaping () throws -> Void = {},
        launch: @escaping (URL) throws -> Void = { _ in },
        recycle: @escaping (URL) throws -> Void = { _ in XCTFail("Unexpected cleanup") }
    ) -> MacInstaller {
        MacInstaller(destination: destination, verify: verify, quit: quit, launch: launch, recycle: recycle)
    }

    func testFreshInstallLaunchesTheCopyAndKeepsBuildProducts() throws {
        var launched: URL?
        try installer(launch: { launched = $0 }).install(from: source)
        XCTAssertEqual(launched, destination)
        XCTAssertEqual(try version(destination), "new")
        XCTAssertEqual(try version(source), "new")
    }

    func testUpgradeVerifiesBeforeQuitAndRecyclesOnlyAfterLaunch() throws {
        try makeBundle(destination, version: "old")
        var events: [String] = []
        let updater = installer(
            verify: { events.append("verify " + (try self.version($0))) },
            quit: { events.append("quit " + (try self.version(self.destination))) },
            launch: { events.append("launch " + (try self.version($0))) },
            recycle: { events.append("recycle " + (try self.version($0))) }
        )
        try updater.install(from: source)
        XCTAssertEqual(events, ["verify new", "quit old", "launch new", "recycle old"])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testInvalidBundleNeverQuitsRunningApp() throws {
        try makeBundle(destination, version: "old")
        let updater = installer(verify: MacApplication.verify, quit: { XCTFail("Unexpected quit") })
        XCTAssertThrowsError(try updater.install(from: source))
        XCTAssertEqual(try version(destination), "old")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testUnrelatedAppIsNeverReplaced() throws {
        try makeBundle(destination, version: "other", id: "org.example.other")
        XCTAssertThrowsError(try installer(quit: { XCTFail("Unexpected quit") }).install(from: source))
        XCTAssertEqual(try version(destination), "other")
    }

    func testRefusedQuitLeavesOldAppIntact() throws {
        try makeBundle(destination, version: "old")
        let updater = installer(
            quit: { throw InstallError("cancelled") },
            launch: { _ in XCTFail("Unexpected launch") }
        )
        XCTAssertThrowsError(try updater.install(from: source))
        XCTAssertEqual(try version(destination), "old")
    }

    func testLaunchFailureRestoresAndRelaunchesOldVersion() throws {
        try makeBundle(destination, version: "old")
        var launches: [String] = []
        let updater = installer(launch: { url in
            launches.append(try self.version(url))
            if launches.count == 1 { throw InstallError("launch failed") }
        })
        XCTAssertThrowsError(try updater.install(from: source))
        XCTAssertEqual(launches, ["new", "old"])
        XCTAssertEqual(try version(destination), "old")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testFailedFirstLaunchRemovesOnlyTheNewCopy() throws {
        let updater = installer(launch: { _ in throw InstallError("launch failed") })
        XCTAssertThrowsError(try updater.install(from: source))
        XCTAssertFalse(files.fileExists(atPath: destination.path))
        XCTAssertEqual(try version(source), "new")
    }

    func testBlockedRollbackKeepsTheRecoveryBundle() throws {
        try makeBundle(destination, version: "old")
        var quits = 0
        let updater = installer(quit: {
            quits += 1
            if quits > 1 { throw InstallError("cancelled") }
        }, launch: { _ in throw InstallError("launch failed") })
        XCTAssertThrowsError(try updater.install(from: source))
        let items = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(items.first { $0.lastPathComponent.hasPrefix(".MDreader-install-") })
        XCTAssertEqual(try version(backup.appendingPathComponent("MDreader.app")), "old")
    }
}
