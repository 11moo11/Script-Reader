import Foundation

/// A line I corrected, because it was scanned or read wrong.
public struct Correction: Codable, Equatable {
    /// Which line it replaces, found again the way a `ScriptMark` is.
    public let line: Int
    public let key: String
    /// Who says it, or nil for a stage direction.
    public let speaker: String?
    public let text: String

    public init(of original: ScriptElement, speaker: String?, text: String) {
        line = original.id
        key = ScriptMark.key(original)
        self.speaker = speaker
        self.text = text
    }

    /// The corrections by the id of the line they are for, in the script as read.
    public static func placed(_ corrections: [Correction], in script: Script) -> [Int: Correction] {
        guard !corrections.isEmpty else { return [:] }
        var lines: [String: [Int]] = [:]
        for element in script.scenes.flatMap(\.elements) { lines[ScriptMark.key(element), default: []].append(element.id) }
        var result: [Int: Correction] = [:]
        for correction in corrections {
            guard let id = lines[correction.key]?.min(by: { abs($0 - correction.line) < abs($1 - correction.line) }),
                  abs(id - correction.line) <= 40 else { continue }
            result[id] = correction
        }
        return result
    }

    /// The script with my corrections. Characters without lines are left out:
    /// they were usually a name that was read wrong.
    public static func apply(_ corrections: [Correction], to script: Script) -> Script {
        let placed = placed(corrections, in: script)
        guard !placed.isEmpty else { return script }
        var script = script
        for scene in script.scenes.indices {
            for i in script.scenes[scene].elements.indices {
                let old = script.scenes[scene].elements[i]
                guard let new = placed[old.id] else { continue }
                script.scenes[scene].elements[i] = ScriptElement(
                    id: old.id, kind: old.kind, speaker: new.speaker, text: new.text,
                    spoken: ScriptParser.spoken(new.text, kind: old.kind))
            }
        }
        script.characters = script.characters.compactMap { character in
            let lines = script.scenes.reduce(0) { $0 + $1.lineCount(for: character.name) }
            return lines == 0 ? nil : Character(name: character.name, about: character.about,
                                                gender: character.gender, lineCount: lines)
        }.sorted { $0.lineCount > $1.lineCount }
        return script
    }
}
