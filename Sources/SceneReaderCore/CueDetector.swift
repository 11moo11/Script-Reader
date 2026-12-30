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
        "STOP", "RIGHT", "NOTHING", "OK", "OKAY", "YEAH", "HELP", "FIRE", "WAIT", "LOOK", "HEY", "HELLO",
        "QUIET", "ENOUGH", "GOD", "DAMN", "IS", "ARE", "MY", "GET", "OUT", "LET", "EVERYBODY", "ALWAYS", "LORD", "AY", "FAREWELL", "ADIEU", "SURE", "FINE",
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
            // "Child II", not "Child Ii".
            if ["ii", "iii", "iv", "vi", "vii", "viii", "ix"].contains(word) { return word.uppercased() }
            return word.split(separator: "-", omittingEmptySubsequences: false)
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
                    // Capitals mark a speaker even if they speak only once,
                    // but a single "OH, NO." is more likely a shout.
                    let words = name.split(separator: " ").map(String.init)
                    if n >= 2 || known || (words.count <= 3 && !words.contains(where: Self.sentenceWords.contains)) {
                        names[name] = Self.displayName(name)
                    }
                default:
                    if n >= 2 || known || name.split(separator: " ").count <= 2 {
                        names[name] = Self.displayName(name)
                    }
                }
            }
        }
        mergeVariants(count: { name in tally.values.reduce(0) { $0 + ($1[name] ?? 0) } },
                      inCast: { castKeys.contains($0) })
    }

    private static let relations: Set<String> = [
        "AUNT", "UNCLE", "COUSIN", "GRANDMA", "GRANDPA", "SISTER", "BROTHER", "MISS", "MISTER",
        "SIR", "LADY", "LORD", "KING", "QUEEN", "PRINCE", "PRINCESS", "CAPTAIN", "DOCTOR", "FATHER", "MOTHER",
    ]

    /// Treats a rare variant of a common name as the same person:
    /// "PAVE L" is PAVEL, and "AUNT VERA" is VERA.
    private mutating func mergeVariants(count: (String) -> Int, inCast: (String) -> Bool) {
        for name in names.keys where name.contains(" ") && !inCast(name) {
            let n = count(name)
            let joined = name.replacingOccurrences(of: " ", with: "")
            if let display = names[joined], count(joined) > n { names[name] = display; continue }
            let words = name.split(separator: " ").map(String.init)
            guard words.count == 2, Self.relations.contains(words[0]),
                  let display = names[words[1]], count(words[1]) > n else { continue }
            // "UNCLE TOM" and "COUSIN TOM" could be two people.
            let titled = names.keys.filter { $0.hasSuffix(" " + words[1]) }
            if titled.count == 1 { names[name] = display }
        }
    }

    private static let damaged = Pattern(
        #"^[^\p{L}(\[]{0,3}(\p{Lu}[\p{Lu}'\-]+(?:\s\p{Lu}+)?)(?:\s?[,;„"°*^_0-9•]{1,2}\s*|\s*(\([^)]*\))\s*(?=$|["'\p{Lu}]))((?:["']?\p{Lu}(?![\p{Lu}]).*)?)$"#)

    /// A known name in capitals whose period was misread: "IRENA, You must go",
    /// "IRENA0 We'll find a place", or "ERIKA (calling) Raja!".
    private func damagedCue(for line: String) -> Cue? {
        guard accepted.contains(.period) || accepted.contains(.colon),
              let g = Self.damaged.groups(line), let name = names[Self.key(g[1])],
              !g[2].isEmpty || !g[3].isEmpty else { return nil }
        return Cue(name: name, rest: (g[2] + " " + g[3]).trimmingCharacters(in: .whitespaces), style: .period, raw: line)
    }

    /// `strict` ignores damaged names, for text inside a stage direction.
    func cue(for line: String, strict: Bool = false) -> Cue? {
        for var c in Self.candidates(line) where accepted.contains(c.style) {
            if let display = names[c.name] {
                c.name = display
                return c
            }
        }
        return strict ? nil : damagedCue(for: line)
    }

    func castMember(for display: String, in cast: [ScriptParser.CastMember]) -> ScriptParser.CastMember? {
        let k = Self.key(display)
        if let exact = cast.first(where: { $0.name == k }) { return exact }
        let words = Set(k.split(separator: " ").map(String.init))
        return cast.first { words.isSubset(of: Set($0.name.split(separator: " ").map(String.init))) }
    }
}
