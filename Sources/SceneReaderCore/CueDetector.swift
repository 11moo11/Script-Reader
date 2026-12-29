import Foundation

/// Finds the lines that say who is speaking.
struct CueDetector {
    enum Style: CaseIterable {
        case standalone  // HAMLET            (speech on following lines)
        case colon       // Hamlet: To be...
        case period      // HAMLET. To be...
        case spaced      // HAMLET    To be...
        case abbreviated // Ham. To be...
    }

    struct Cue {
        var name: String
        var rest: String
        var style: Style
        var raw: String
    }

    private static let honorific = #"(?:(?:MR|MRS|MS|DR|ST|SGT|LT|CAPT|COL|REV|PROF|Mr|Mrs|Ms|Dr|St)\.\s*)?"#
    private static let capsWord = #"\p{Lu}[\p{Lu}'\-]+"#
    private static let caps = honorific + capsWord
        + #"(?:\s+(?:&\s+)?(?:"# + capsWord + #"|\d{1,2}|#\d|[A-Z](?![\p{L}])))*"#
    private static let title = honorific + #"\p{Lu}[\p{Ll}'\-]+(?:\s+\p{Lu}[\p{Ll}'\-]+){0,2}"#
    /// "(aside)", "(CONT'D)", "[to Nora]"
    private static let paren = #"(?:\s*(\([^)]*\)|\[[^\]]*\]))?"#

    private static let patterns: [(Style, Pattern)] = [
        (.standalone, Pattern("^(\(caps))\(paren)\\s*[.:]?$")),
        (.colon, Pattern("^(\(caps)|\(title))\(paren)\\s*:\\s*(.*)$")),
        (.period, Pattern("^(\(caps))\(paren)\\s*\\.\\s*(.*)$")),
        (.spaced, Pattern("^(\(caps))\(paren)(?:\\s{2,}|\\t)(.+)$")),
        // "HAMLET (aside) words" with no other separator.
        (.spaced, Pattern("^(\(caps))\\s*(\\([^)]*\\)|\\[[^\\]]*\\])\\s+(.+)$")),
        (.abbreviated, Pattern("^(\(title))\(paren)\\.\\s+(.*)$")),
    ]

    private static let neverNames: Set<String> = [
        "ACT", "SCENE", "CURTAIN", "END", "THE END", "BLACKOUT", "LIGHTS", "INTERMISSION",
        "CONTENTS", "CHARACTERS", "CAST", "SETTING", "TIME", "PLACE", "NOTE", "PROLOGUE",
        "EPILOGUE", "PAUSE", "SILENCE", "BEAT", "SOUND", "MUSIC", "SONG", "SYNOPSIS",
        "THE CURTAIN", "END OF PLAY", "FADE OUT", "INDUCTION", "FINIS",
    ]
    /// Words that often open a sentence and end in a period.
    private static let sentenceWords: Set<String> = [
        "YES", "NO", "OH", "WELL", "WHAT", "WHY", "HOW", "NOW", "ME", "IT", "SO", "SIR",
        "MADAM", "HERE", "THERE", "GOOD", "NOT", "BUT", "AND", "YOU", "HIM", "HER", "THEM",
        "THAT", "THIS", "DONE", "TRUE", "NEVER", "PLEASE", "THANKS", "INDEED", "COME", "GO",
        "STOP", "RIGHT", "NOTHING", "LORD", "AY", "FAREWELL", "ADIEU", "SURE", "FINE",
    ]

    private var accepted: Set<Style> = []
    private var names: [String: String] = [:]  // raw key -> display name

    static func key(_ raw: String) -> String {
        var s = raw.uppercased().trimmingCharacters(in: .whitespaces)
        while let last = s.last, ".:".contains(last) { s.removeLast() }
        return s.split(separator: " ").joined(separator: " ")
    }

    static func displayName(_ key: String) -> String {
        key.lowercased().split(separator: " ").map { word in
            word.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: "-")
        }.joined(separator: " ")
    }

    private static func candidates(_ line: String) -> [Cue] {
        patterns.compactMap { style, pattern in
            guard let g = pattern.groups(line) else { return nil }
            let name = key(g[1])
            guard name.count >= 2, name.count <= 30, !neverNames.contains(name),
                  !name.hasPrefix("END OF"), !name.hasPrefix("ACT "), !name.hasPrefix("SCENE ")
            else { return nil }
            var rest = g.count > 3 ? g[3] : ""
            let aside = g.count > 2 ? g[2] : ""
            if !aside.isEmpty, !aside.uppercased().contains("CONT") {
                rest = rest.isEmpty ? aside : aside + " " + rest
            }
            return Cue(name: name, rest: rest, style: style, raw: line)
        }
    }

    init(body: [SourceLine], cast: [ScriptParser.CastMember]) {
        let castKeys = Set(cast.map(\.name))
        let castWords = Set(cast.flatMap { $0.name.split(separator: " ").map(String.init) })
        func inCast(_ n: String) -> Bool { castKeys.contains(n) || castWords.contains(n) }

        var tally: [Style: [String: Int]] = [:]
        for line in body where !line.isItalic {
            guard ScriptParser.headingParts(line.text) == nil else { continue }
            for c in Self.candidates(line.text) {
                tally[c.style, default: [:]][c.name, default: 0] += 1
            }
        }

        // Score each style by how many lines it explains with recurring names.
        func score(_ style: Style) -> Int {
            (tally[style] ?? [:]).reduce(0) { total, entry in
                let (name, n) = entry
                if style == .abbreviated {
                    let known = inCast(name) || castKeys.contains { $0.hasPrefix(name) }
                    if Self.sentenceWords.contains(name), !known { return total }
                    return total + (n >= 3 ? n : 0)
                }
                return total + (n >= 2 || inCast(name) ? n : 0)
            }
        }
        let scores = Dictionary(uniqueKeysWithValues: Style.allCases.map { ($0, score($0)) })
        let best = scores.values.max() ?? 0
        guard best > 0 else { return }
        for style in Style.allCases {
            let s = scores[style] ?? 0
            let needed = style == .abbreviated ? Double(best) * 0.6 : Double(best) * 0.15
            if s > 0, Double(s) >= needed { accepted.insert(style) }
        }

        for style in accepted {
            for (name, n) in tally[style] ?? [:] {
                let known = inCast(name)
                switch style {
                case .abbreviated:
                    let full = cast.filter { $0.name.hasPrefix(name) }
                    if Self.sentenceWords.contains(name), !known { continue }
                    if !cast.isEmpty, full.isEmpty, !known { continue }
                    if n < 3, !known { continue }
                    let target = known ? name : (full.count == 1 ? full[0].name : name)
                    names[name] = Self.displayName(target)
                case .period:
                    // A single "OK." is more likely speech than a character.
                    if n >= 2 || known { names[name] = Self.displayName(name) }
                default:
                    if n >= 2 || known || name.split(separator: " ").count <= 2 {
                        names[name] = Self.displayName(name)
                    }
                }
            }
        }
    }

    func cue(for line: String) -> Cue? {
        for var c in Self.candidates(line) where accepted.contains(c.style) {
            if let display = names[c.name] {
                c.name = display
                return c
            }
        }
        return nil
    }

    func castMember(for display: String, in cast: [ScriptParser.CastMember]) -> ScriptParser.CastMember? {
        let k = Self.key(display)
        if let exact = cast.first(where: { $0.name == k }) { return exact }
        let words = Set(k.split(separator: " ").map(String.init))
        return cast.first { words.isSubset(of: Set($0.name.split(separator: " ").map(String.init))) }
    }
}
