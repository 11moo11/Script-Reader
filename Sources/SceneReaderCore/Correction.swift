import Foundation

/// A line I corrected, because it was scanned or read wrong, or because our
/// production gives it to someone else or shares it out.
public struct Correction: Codable, Equatable {
    /// Some of a line, said by one person.
    public struct Piece: Codable, Equatable {
        /// Who says it, or nil for a stage direction.
        public var speaker: String?
        public var text: String

        public init(speaker: String?, text: String) {
            self.speaker = speaker
            self.text = text
        }

        public init(_ element: ScriptElement) { self.init(speaker: element.speaker, text: element.text) }
    }

    /// Which line it replaces, found again the way a `ScriptMark` is.
    public let line: Int
    public let key: String
    private let speaker: String?
    private let text: String
    /// The pieces after the first. Optional so that corrections saved before
    /// lines could be split still open.
    private let rest: [Piece]?

    /// `pieces` can't be empty.
    public init(of original: ScriptElement, pieces: [Piece]) {
        line = original.id
        key = ScriptMark.key(original)
        speaker = pieces[0].speaker
        text = pieces[0].text
        rest = pieces.count > 1 ? Array(pieces.dropFirst()) : nil
    }

    public init(of original: ScriptElement, speaker: String?, text: String) {
        self.init(of: original, pieces: [Piece(speaker: speaker, text: text)])
    }

    /// What it says now: one piece, unless the line was split.
    public var pieces: [Piece] { [Piece(speaker: speaker, text: text)] + (rest ?? []) }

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
    /// they were usually a name that was read wrong. Anyone I made up is added.
    public static func apply(_ corrections: [Correction], to script: Script) -> Script {
        let placed = placed(corrections, in: script)
        guard !placed.isEmpty else { return script }
        var script = script
        for scene in script.scenes.indices {
            script.scenes[scene].elements = script.scenes[scene].elements.flatMap { old -> [ScriptElement] in
                guard let new = placed[old.id] else { return [old] }
                return new.pieces.enumerated().map { i, piece in
                    ScriptElement(id: ScriptElement.id(ofPiece: i, of: old.id), kind: old.kind, speaker: piece.speaker,
                                  text: piece.text, spoken: ScriptParser.spoken(piece.text, kind: old.kind))
                }
            }
        }
        var counts: [String: Int] = [:], order: [String] = []
        for name in script.scenes.flatMap(\.elements).compactMap(\.speaker) {
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        let known = Set(script.characters.map(\.name))
        script.characters = (script.characters + order.filter { !known.contains($0) }.map {
            Character(name: $0, about: "", gender: GenderGuesser.guess(name: $0), lineCount: 0)
        }).compactMap { character in
            counts[character.name].map {
                Character(name: character.name, about: character.about, gender: character.gender, lineCount: $0)
            }
        }.sorted { $0.lineCount > $1.lineCount }
        return script
    }

    /// The words of a line where it can be split. What is in brackets stays
    /// in one piece, so that no half of a stage direction is spoken.
    public static func words(of text: String) -> [String] {
        var words: [String] = []
        var depth = 0
        for word in text.split(whereSeparator: \.isWhitespace) {
            if depth > 0 { words[words.count - 1] += " " + word } else { words.append(String(word)) }
            for c in word {
                if c == "(" || c == "[" { depth += 1 } else if c == ")" || c == "]" { depth = max(0, depth - 1) }
            }
        }
        // A bracket that never closes holds nothing together.
        return depth > 0 ? text.split(whereSeparator: \.isWhitespace).map(String.init) : words
    }

    /// For each of `pieces`, which of `others` has the word it begins with,
    /// when both are the same line split in different places.
    public static func matches(of pieces: [Piece], in others: [Piece]) -> [Int] {
        func starts(_ pieces: [Piece]) -> [Int] {
            var next = 0
            return pieces.map { piece in
                defer { next += piece.text.split(whereSeparator: \.isWhitespace).count }
                return next
            }
        }
        let theirs = starts(others)
        return starts(pieces).map { start in theirs.lastIndex { $0 <= start } ?? 0 }
    }
}
