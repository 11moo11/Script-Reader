import Foundation

/// A name in the script that a voice might say wrong.
public struct ScriptName: Identifiable, Equatable {
    public var id: String { word }
    public let word: String
    public let isCharacter: Bool
    /// How many lines say it.
    public let count: Int
    /// The scenes it is said in, by id.
    public let scenes: Set<Int>

    public init(word: String, isCharacter: Bool, count: Int, scenes: Set<Int>) {
        self.word = word
        self.isCharacter = isCharacter
        self.count = count
        self.scenes = scenes
    }
}

public enum Pronunciation {

    /// Character names, then the other names said aloud, most frequent first.
    /// `isOrdinary` says whether a lowercase word is in the dictionary, which
    /// tells "Prague" from a sentence that starts with "Penned".
    public static func names(in script: Script, isOrdinary: (String) -> Bool) -> [ScriptName] {
        var spelling: [String: String] = [:]
        var count: [String: Int] = [:]
        var scenes: [String: Set<Int>] = [:]
        for scene in script.scenes {
            for element in scene.elements where element.kind == .dialogue {
                var seen = Set<String>()
                for word in words(in: element.spoken) where looksLikeName(word) {
                    let key = word.lowercased()
                    guard seen.insert(key).inserted else { continue }
                    // Prefer "Raja" to "RAJA".
                    if spelling[key] == nil || spelling[key] == spelling[key]?.uppercased() { spelling[key] = word }
                    count[key, default: 0] += 1
                    scenes[key, default: []].insert(scene.id)
                }
            }
        }

        var result: [ScriptName] = []
        var taken = Set<String>()
        func add(_ word: String, isCharacter: Bool) {
            let key = word.lowercased()
            guard taken.insert(key).inserted else { return }
            result.append(ScriptName(word: word, isCharacter: isCharacter,
                                     count: count[key] ?? 0, scenes: scenes[key] ?? []))
        }
        for character in script.characters {
            for word in words(in: character.name) where word.count > 1 && !roles.contains(word.lowercased()) {
                add(word, isCharacter: true)
            }
        }
        for key in count.keys.sorted(by: { (count[$1]!, $0) < (count[$0]!, $1) })
            where !roles.contains(key) && !everyday.contains(key) && !isOrdinary(key) {
            add(spelling[key]!, isCharacter: false)
        }
        return result
    }

    /// The words of a character's name worth respelling: "Vera" of "Aunt
    /// Vera", or "Father" when a role is all there is.
    public static func spokenWords(of character: String) -> [String] {
        let all = words(in: character).filter { $0.count > 1 && !numerals.contains($0.lowercased()) }
        let names = all.filter { !roles.contains($0.lowercased()) }
        return names.isEmpty ? Array(all.suffix(1)) : names
    }

    /// What characters known only by a role seem to be called: "Josef" for
    /// Father, if people say "Josef, wait" when they talk with him. `names` are
    /// the ones found in the script.
    public static func otherNames(in script: Script, names: [ScriptName]) -> [String: [String]] {
        let unnamed = Set(script.characters.map(\.name).filter { name in
            spokenWords(of: name).allSatisfy { roles.contains($0.lowercased()) }
        })
        let candidates = Dictionary(names.filter { !$0.isCharacter }.map { ($0.word.lowercased(), $0.word) },
                                    uniquingKeysWith: { first, _ in first })
        guard !unnamed.isEmpty, !candidates.isEmpty else { return [:] }
        var votes: [String: [String: Int]] = [:]
        var callers: [String: Set<String>] = [:]
        for scene in script.scenes {
            let lines = scene.elements.filter { $0.kind == .dialogue && $0.speaker != nil }
            for (i, line) in lines.enumerated() {
                for name in addressed(in: line.spoken) where candidates[name] != nil {
                    callers[name, default: []].insert(line.speaker!)
                    let before = lines[..<i].last { $0.speaker != line.speaker }?.speaker
                    let after = lines[(i + 1)...].first { $0.speaker != line.speaker }?.speaker
                    for other in Set([before, after].compactMap { $0 }) { votes[name, default: [:]][other, default: 0] += 1 }
                }
            }
        }
        var result: [String: [String]] = [:]
        for (name, all) in votes {
            // Nobody calls out their own name.
            let ranked = all.filter { !callers[name]!.contains($0.key) }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            guard let best = ranked.first, best.value >= 2, unnamed.contains(best.key),
                  ranked.count == 1 || ranked[1].value < best.value else { continue }
            result[best.key, default: []].append(candidates[name]!)
        }
        return result.mapValues { $0.sorted() }
    }

    /// Lowercase names that someone is called by: "Josef, wait", "Now, Anna, I'm here", "Come here, Pavel!"
    private static func addressed(in text: String) -> Set<String> {
        let pattern = #"(?:^|[.!?,—-])\s*(\p{Lu}\p{L}+)\s*(?=[,!?.]|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { text[$0].lowercased() }
        })
    }

    /// Words without a possessive ending. Contractions are left out.
    private static func words(in text: String) -> [String] {
        text.split { !($0.isLetter || $0 == "'" || $0 == "’") }.compactMap { raw in
            var word = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
            for ending in ["'s", "’s", "'S", "’S"] where word.hasSuffix(ending) { word.removeLast(2) }
            return word.contains(where: { !$0.isLetter }) ? nil : word
        }
    }

    private static func looksLikeName(_ word: String) -> Bool {
        guard word.count > 2, word.first!.isUppercase else { return false }
        // "HeTs" is a scanning mistake.
        return word == word.uppercased() || word.dropFirst().allSatisfy(\.isLowercase)
    }

    private static let numerals: Set<String> = ["ii", "iii", "iv", "vi", "vii", "viii", "ix"]
    private static let roles: Set<String> = [
        "father", "mother", "child", "children", "man", "woman", "boy", "girl", "rabbi", "priest",
        "loudspeaker", "voice", "narrator", "chorus", "guard", "soldier", "doctor", "nurse", "teacher",
        "king", "queen", "first", "second", "third", "ii", "iii", "iv", "vi", "vii", "viii", "the", "of",
        "mr", "mrs", "ms", "miss", "dr", "sir", "lady", "lord", "aunt", "uncle", "old", "young", "all",
        "both", "everyone", "mama", "papa", "mom", "dad", "mum", "daddy", "mommy",
    ]
    private static let everyday: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
        "november", "december", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "god", "bible", "christmas", "easter", "english", "american", "british", "french", "german", "polish",
        "russian", "jew", "jews", "jewish", "christian", "nazi", "nazis", "england", "america", "france",
        "germany", "russia", "london", "paris",
    ]

    /// How many spoken lines say a name, by the same rules as `apply`.
    public static func lines(saying name: String, in script: Script) -> Int {
        let lines = script.scenes.flatMap(\.elements).filter { $0.kind == .dialogue }
        guard let pattern = pattern(for: [name.lowercased()]) else { return 0 }
        return lines.filter { line in
            let text = line.spoken
            return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains {
                Range($0.range, in: text).map { text[$0].first?.isUppercase == true } ?? false
            }
        }.count
    }

    /// Finds whole names. Longer ones come first: "Anna Maria" before "Anna".
    private static func pattern(for names: [String]) -> NSRegularExpression? {
        let names = names.sorted { ($1.count, $0) < ($0.count, $1) }
            .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{M}])(?:\(names))(?![\\p{L}\\p{M}])", options: .caseInsensitive)
    }

    /// `text` as the voices should read it, with each name written the way
    /// it sounds. `sounds` is keyed by the name as it appears in the script.
    public static func apply(_ sounds: [String: String], to text: String) -> String {
        var respelled: [String: String] = [:]
        for (name, sound) in sounds {
            let sound = readable(sound), name = name.trimmingCharacters(in: .whitespaces)
            if !sound.isEmpty, !name.isEmpty { respelled[name.lowercased()] = sound }
        }
        guard !respelled.isEmpty else { return text }
        // All at once, so that one respelling can't change another.
        guard let pattern = pattern(for: Array(respelled.keys)) else { return text }
        var result = text
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text), let place = Range(match.range, in: result),
                  // "Will" is a name, "will" isn't.
                  text[range].first?.isUppercase == true,
                  let sound = respelled[text[range].lowercased()] else { continue }
            result.replaceSubrange(place, with: sound)
        }
        return result
    }

    /// "RYE-ah" as "Rye-ah": the voices spell out capitals letter by letter.
    static func readable(_ sound: String) -> String {
        let quiet = sound.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .filter { $0.isLetter || $0 == "-" || $0 == " " || $0 == "'" || $0 == "’" }
        return quiet.prefix(1).uppercased() + quiet.dropFirst()
    }
}
