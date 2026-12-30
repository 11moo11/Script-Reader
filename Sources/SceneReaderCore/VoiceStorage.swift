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

    /// Bytes on disk, or nil if there is nothing. An unfinished download counts.
    public static func size(of engine: VoiceEngine, in root: URL) -> Int64? {
        guard let folder = folder(engine, in: root), FileManager.default.fileExists(atPath: folder.path),
              let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    /// Deletes the model and the lines recorded with it. The software that
    /// Qwen and Ming share goes with the last of them.
    public static func remove(_ engine: VoiceEngine, in root: URL, cache: URL) throws {
        guard let folder = folder(engine, in: root) else { return }
        let files = FileManager.default
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }

        var recordings = [cache]
        if engine.takesDirection {
            let models = root.appendingPathComponent("expressive/models")
            recordings.append(models.appendingPathComponent("references"))
            let others = VoiceEngine.allCases.filter { $0.takesDirection && $0 != engine }
            if !others.contains(where: { files.fileExists(atPath: models.appendingPathComponent($0.rawValue).path) }) {
                try? files.removeItem(at: root.appendingPathComponent("expressive"))
            }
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
