import XCTest
@testable import SceneReaderCore

final class UpdaterTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent("updater-\(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? files.removeItem(at: root)
    }

    private func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// An archive laid out like GitHub's, with everything in one top folder.
    private func archive(buildScript: String) throws -> URL {
        try write(buildScript, to: "repo/Script-Reader-abc/build.sh")
        let archive = root.appendingPathComponent("source.tar.gz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archive.path, "-C", root.appendingPathComponent("repo").path, "Script-Reader-abc"]
        try tar.run()
        tar.waitUntilExit()
        return archive
    }

    func testBuildsAndReplacesTheApp() throws {
        let archive = try archive(buildScript: """
        mkdir -p "Full Company.app" && printf %s "$SR_COMMIT" > "Full Company.app/version"
        """)
        try write("old", to: "Applications/Full Company.app/version")
        let installed = root.appendingPathComponent("Applications/Full Company.app")

        let new = try Updater.build(archive: archive, commit: "abc123", in: root.appendingPathComponent("work"),
                                    log: root.appendingPathComponent("build.log"))
        try Updater.replace(installed, with: new)

        XCTAssertEqual(read(installed.appendingPathComponent("version")), "abc123")
        let left = try files.contentsOfDirectory(atPath: root.appendingPathComponent("Applications").path)
        XCTAssertEqual(left, ["Full Company.app"])
    }

    func testFailedBuildIsReportedAndLogged() throws {
        let archive = try archive(buildScript: "echo compile error here; exit 1\n")
        let log = root.appendingPathComponent("build.log")
        XCTAssertThrowsError(try Updater.build(archive: archive, commit: "x",
                                               in: root.appendingPathComponent("work"), log: log))
        XCTAssertTrue(read(log)?.contains("compile error here") == true)
    }

    func testUpdatingAnAppWithTheOldNameRenamesIt() throws {
        try write("old", to: "Applications/Scene Reader.app/version")
        try write("new", to: "built/Full Company.app/version")
        let apps = root.appendingPathComponent("Applications")
        let place = try Updater.replace(apps.appendingPathComponent("Scene Reader.app"),
                                        with: root.appendingPathComponent("built/Full Company.app"))
        XCTAssertEqual(place.lastPathComponent, "Full Company.app")
        XCTAssertEqual(read(place.appendingPathComponent("version")), "new")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: apps.path), ["Full Company.app"])
    }

    func testFailedReplaceKeepsTheOldApp() throws {
        try write("old", to: "Applications/Full Company.app/version")
        let installed = root.appendingPathComponent("Applications/Full Company.app")
        XCTAssertThrowsError(try Updater.replace(installed, with: root.appendingPathComponent("missing.app")))
        XCTAssertEqual(read(installed.appendingPathComponent("version")), "old")
    }

    func testVoiceHelperIsOnlyRefreshedWhenInstalled() throws {
        try write("new helper", to: "source/voices/kokoro_server.py")
        let source = root.appendingPathComponent("source")
        let voices = root.appendingPathComponent("kokoro")
        try Updater.refreshVoiceHelper(from: source, installed: voices)
        XCTAssertFalse(files.fileExists(atPath: voices.path))
        try write("old helper", to: "kokoro/kokoro_server.py")
        try Updater.refreshVoiceHelper(from: source, installed: voices)
        XCTAssertEqual(read(voices.appendingPathComponent("kokoro_server.py")), "new helper")
    }

    func testReadsGitHubReplies() throws {
        let latest = try Updater.parseCommit(Data(#"{"sha":"b2","commit":{"message":"Fix voices\n\nMore"}}"#.utf8))
        XCTAssertEqual(latest, Updater.Release(commit: "b2", notes: ["Fix voices"]))

        let ahead = Data("""
        {"status":"ahead","commits":[
          {"sha":"a1","commit":{"message":"First"}},
          {"sha":"m","commit":{"message":"Merge pull request #2"}},
          {"sha":"b2","commit":{"message":"Second"}}]}
        """.utf8)
        XCTAssertEqual(Updater.parseComparison(ahead, latest: "b2"),
                       .available(Updater.Release(commit: "b2", notes: ["Second", "First"])))
        XCTAssertEqual(Updater.parseComparison(Data(#"{"status":"behind","commits":[]}"#.utf8), latest: "b2"),
                       .newerThanGitHub)
    }

    /// Talks to the real repository when UPDATER_NETWORK is set.
    func testAgainstGitHub() async throws {
        guard ProcessInfo.processInfo.environment["UPDATER_NETWORK"] != nil else {
            throw XCTSkip("UPDATER_NETWORK is not set")
        }
        guard case .available(let release) = try await Updater.check(installed: nil) else {
            return XCTFail("expected a version")
        }
        let status = try await Updater.check(installed: release.commit)
        XCTAssertEqual(status, .upToDate)
        let older = try await Updater.check(installed: "09a6813a2defdb377cb4d71b9f805f63bb5574df")
        guard case .available(let update) = older else { return XCTFail("expected an update") }
        XCTAssertTrue(update.notes.contains("Add natural voices with the Kokoro speech model"))
        let archive = try await Updater.download(release, to: root)
        XCTAssertGreaterThan(try Data(contentsOf: archive).count, 5_000)
    }
}
