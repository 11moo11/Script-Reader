import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Updates the app from the public GitHub repository: downloads the source,
/// builds it on this Mac and swaps the new app in.
public enum Updater {
    public static let repository = "11moo11/Script-Reader"

    static let appName = "Full Company.app"
    /// What the app was called at first. Its bundle identifier and folders
    /// still are, so that settings and voices are kept.
    static let oldAppName = "Scene Reader.app"

    public struct Release: Equatable {
        public let commit: String
        /// What changed since the installed version, newest first.
        public let notes: [String]
    }

    public enum Status: Equatable {
        case upToDate
        case available(Release)
        /// The installed app has changes that GitHub doesn't.
        case newerThanGitHub
    }

    // MARK: - Checking

    private static let api = "https://api.github.com/repos/\(repository)"

    /// `installed` is the commit the app was built from, if known.
    public static func check(installed: String?) async throws -> Status {
        let latest = try parseCommit(await fetch(URL(string: "\(api)/commits/main")!))
        if latest.commit == installed { return .upToDate }
        if let installed, !installed.isEmpty,
           let url = URL(string: "\(api)/compare/\(installed)...\(latest.commit)"),
           let data = try? await fetch(url),
           let status = parseComparison(data, latest: latest.commit) {
            return status
        }
        // Unknown version: offer the latest.
        return .available(latest)
    }

    private struct Commit: Decodable {
        struct Detail: Decodable { let message: String }
        let sha: String
        let commit: Detail
        var summary: String { String(commit.message.prefix { $0 != "\n" }) }
    }

    private struct Comparison: Decodable {
        let status: String
        let commits: [Commit]
    }

    static func parseCommit(_ data: Data) throws -> Release {
        let commit = try JSONDecoder().decode(Commit.self, from: data)
        return Release(commit: commit.sha, notes: [commit.summary])
    }

    static func parseComparison(_ data: Data, latest: String) -> Status? {
        guard let comparison = try? JSONDecoder().decode(Comparison.self, from: data) else { return nil }
        switch comparison.status {
        case "identical": return .upToDate
        case "behind": return .newerThanGitHub
        default:
            let notes = comparison.commits.reversed().map(\.summary)
                .filter { !$0.hasPrefix("Merge ") }
            return .available(Release(commit: latest, notes: Array(notes.prefix(15))))
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("FullCompany", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw UpdateError(message: code == 403 || code == 429
                ? "GitHub is limiting requests from your network. Try again in an hour."
                : "GitHub answered with error \(code).")
        }
        return data
    }

    public static func download(_ release: Release, to directory: URL) async throws -> URL {
        let url = URL(string: "https://github.com/\(repository)/archive/\(release.commit).tar.gz")!
        let data = try await fetch(url)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("source.tar.gz")
        try data.write(to: file)
        return file
    }

    // MARK: - Building and installing

    /// Unpacks the source and runs its `build.sh`. Returns the new app.
    /// Blocks until the build ends, so call it off the main thread.
    public static func build(archive: URL, commit: String, in directory: URL, log: URL) throws -> URL {
        let files = FileManager.default
        let source = directory.appendingPathComponent("source")
        try? files.removeItem(at: source)
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        files.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }

        func run(_ path: String, _ arguments: [String], environment: [String: String] = [:]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.currentDirectoryURL = source
            process.environment = ProcessInfo.processInfo.environment
                .merging(environment) { _, new in new }
            process.standardOutput = output
            process.standardError = output
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw UpdateError(message: "The new version didn't build. Your current app is unchanged.")
            }
        }

        try run("/usr/bin/tar", ["-xzf", archive.path, "--strip-components=1"])
        try run("/bin/sh", ["build.sh"], environment: ["SR_COMMIT": commit])

        let app = source.appendingPathComponent(appName)
        guard files.fileExists(atPath: app.path) else {
            throw UpdateError(message: "The build finished without producing an app.")
        }
        return app
    }

    /// Swaps `new` into the place of `app`, keeping the old one if that fails.
    /// Returns where it is now: an app with the old name gets the new one.
    @discardableResult
    public static func replace(_ app: URL, with new: URL) throws -> URL {
        let files = FileManager.default
        let parent = app.deletingLastPathComponent()
        let renamed = parent.appendingPathComponent(appName)
        let target = app.lastPathComponent == oldAppName && !files.fileExists(atPath: renamed.path) ? renamed : app
        let staged = parent.appendingPathComponent(".SceneReader-new.app")
        let old = parent.appendingPathComponent(".SceneReader-old.app")
        try? files.removeItem(at: staged)
        try? files.removeItem(at: old)
        // Copy next to the target first, so the swap itself is just renames.
        try files.copyItem(at: new, to: staged)
        try files.moveItem(at: app, to: old)
        do {
            try files.moveItem(at: staged, to: target)
        } catch {
            try? files.moveItem(at: old, to: app)
            throw error
        }
        try? files.removeItem(at: old)
        return target
    }

    /// The natural-voice helper is installed outside the app; keep it current.
    public static func refreshVoiceHelper(from source: URL, installed directory: URL) throws {
        let files = FileManager.default
        let new = source.appendingPathComponent("voices/kokoro_server.py")
        let old = directory.appendingPathComponent("kokoro_server.py")
        guard files.fileExists(atPath: old.path), files.fileExists(atPath: new.path) else { return }
        try Data(contentsOf: new).write(to: old, options: .atomic)
    }
}

public struct UpdateError: LocalizedError {
    public let message: String
    public init(message: String) { self.message = message }
    public var errorDescription: String? { message }
}
