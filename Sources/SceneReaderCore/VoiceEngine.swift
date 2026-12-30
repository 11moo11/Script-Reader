import Foundation

/// What speaks the partners' lines.
public enum VoiceEngine: String, CaseIterable, Identifiable {
    /// From the plainest to the most expressive.
    case mac, kokoro, ming, qwen
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .mac: return "Mac (Built-in)"
        case .kokoro: return "Kokoro (Fastest)"
        case .qwen: return "Qwen (Most Expressive)"
        case .ming: return "Ming"
        }
    }

    public var summary: String {
        switch self {
        case .mac: return "The voices built into macOS. Nothing to install."
        case .kokoro: return "Clear and quick, but every line has the same even tone."
        case .qwen: return "Acts each line from the script's directions, with twelve voices of different ages. Lines take about half as long to record as to say."
        case .ming: return "Steady and restrained, with a lighter touch of emotion."
        }
    }

    /// What installing it downloads.
    public var download: String? {
        switch self {
        case .mac: return nil
        case .kokoro: return "450 MB"
        case .qwen: return "3.1 GB"
        case .ming: return "3 GB"
        }
    }

    public var gigabytes: Double {
        switch self {
        case .mac: return 0
        case .kokoro: return 0.45
        case .ming: return 3
        case .qwen: return 3.1
        }
    }

    /// Qwen and Ming need Apple silicon.
    public var canRunHere: Bool {
        #if arch(arm64)
        return true
        #else
        return !takesDirection
        #endif
    }

    /// The most expressive of these.
    public static func best(of engines: [VoiceEngine]) -> VoiceEngine {
        allCases.last(where: engines.contains) ?? .mac
    }

    /// Whether it can be told how to say a line.
    public var takesDirection: Bool { self == .qwen || self == .ming }

    /// Reads the stage directions.
    public var narrator: String? {
        switch self {
        case .mac: return nil
        case .kokoro: return "bm_george"
        case .qwen: return "arthur"
        case .ming: return "UK_George"
        }
    }

    public var voices: [EngineVoice] {
        switch self {
        case .mac: return []
        case .kokoro:
            return KokoroVoice.all.map {
                EngineVoice(id: $0.id, name: $0.name, gender: $0.gender, isBritish: $0.isBritish)
            }
        case .qwen: return EngineVoice.qwen
        case .ming: return EngineVoice.ming
        }
    }
}

public struct EngineVoice: Equatable {
    public let id: String
    public let name: String
    public let gender: Gender
    public var isBritish = false
    public var isChild = false
    /// Describes the voice to a model that invents it from words.
    public var description = ""

    /// Best all-round voices first: they are handed out in this order.
    static let qwen: [EngineVoice] = [
        .init(id: "grace", name: "Grace, 40s", gender: .female,
              description: "A woman in her forties with a warm, low, expressive voice and a clear American accent."),
        .init(id: "walter", name: "Walter, 40s", gender: .male,
              description: "A man in his forties with a deep, warm baritone and a clear American accent."),
        .init(id: "nora", name: "Nora, 20s", gender: .female,
              description: "A woman in her early twenties with a bright, clear, lively voice and an American accent."),
        .init(id: "daniel", name: "Daniel, 20s", gender: .male,
              description: "A man in his early twenties with a light, energetic tenor voice and an American accent."),
        .init(id: "edith", name: "Edith, 60s", gender: .female,
              description: "A woman in her late sixties with a slightly husky, weathered, kind voice and an American accent."),
        .init(id: "arthur", name: "Arthur, 50s", gender: .male, isBritish: true,
              description: "A man in his fifties with a rich, measured voice and a refined British accent."),
        .init(id: "claire", name: "Claire, 30s", gender: .female, isBritish: true,
              description: "A woman in her thirties with a crisp, elegant voice and a British accent."),
        .init(id: "samuel", name: "Samuel, 70s", gender: .male,
              description: "A man in his seventies with a gravelly, slow, gentle voice and an American accent."),
        .init(id: "ruth", name: "Ruth, teens", gender: .female,
              description: "A sixteen-year-old girl with a soft, sincere, youthful voice and an American accent."),
        .init(id: "victor", name: "Victor, 30s", gender: .male,
              description: "A man in his thirties with a hard, commanding, resonant voice and an American accent."),
        .init(id: "lily", name: "Lily, child", gender: .female, isChild: true,
              description: "A nine-year-old girl with a high, clear, innocent voice and an American accent."),
        .init(id: "toby", name: "Toby, child", gender: .male, isChild: true,
              description: "A ten-year-old boy with a high, bright, unbroken voice and an American accent."),
    ]

    /// Ming's own English voices need no description.
    static let ming: [EngineVoice] = [
        .init(id: "US_Emma", name: "Emma", gender: .female),
        .init(id: "UK_George", name: "George", gender: .male, isBritish: true),
        .init(id: "UK_Charlotte", name: "Charlotte", gender: .female, isBritish: true),
        .init(id: "US_James", name: "James", gender: .male),
        .init(id: "US_Stella", name: "Stella", gender: .female),
    ]
}
