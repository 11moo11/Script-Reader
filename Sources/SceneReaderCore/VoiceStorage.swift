import Foundation

/// What an installed engine keeps on disk, and how to remove it.
public enum VoiceStorage {

    /// The folder that is only this engine's.
    private static func folder(_ engine: VoiceEngine, in root: URL) -> URL? {
        switch engine {
        case .mac: return nil
        case .kokoro: return root.appendingPathComponent("kokoro")
        case .qwen, .ming: return root.appendingPathComponent("expressive/models/\(engine.rawValue)")
        }
    }

    /// Where the model that hears my tone is kept.
    public static func listener(in root: URL) -> URL { root.appendingPathComponent("expressive/models/listener") }

    /// Deletes the listening model, and the software it runs on if no voice uses it.
    public static func removeListener(in root: URL) throws {
        let folder = listener(in: root)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        removeSharedSoftware(in: root)
    }

    /// Qwen, Ming and the listener share software, which goes with the last of them.
    private static func removeSharedSoftware(in root: URL) {
        let users = VoiceEngine.allCases.filter(\.takesDirection).compactMap { folder($0, in: root) } + [listener(in: root)]
        guard !users.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent("expressive"))
    }

    /// Bytes on disk, or nil if there is nothing. An unfinished download counts.
    public static func size(of engine: VoiceEngine, in root: URL) -> Int64? {
        folder(engine, in: root).flatMap(size)
    }

    public static func size(of folder: URL) -> Int64? {
        guard FileManager.default.fileExists(atPath: folder.path),
              let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    /// Deletes the model and the lines recorded with it.
    public static func remove(_ engine: VoiceEngine, in root: URL, cache: URL) throws {
        guard let folder = folder(engine, in: root) else { return }
        let files = FileManager.default
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }

        var recordings = [cache]
        if engine.takesDirection {
            recordings.append(root.appendingPathComponent("expressive/models/references"))
            removeSharedSoftware(in: root)
        }
        let voices = engine.voices.map { $0.id + "-" }
        for folder in recordings {
            for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
                where name.hasSuffix(".wav") && voices.contains(where: name.hasPrefix) {
                try? files.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }
}
