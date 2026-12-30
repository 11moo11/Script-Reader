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

    /// `text` as the voices should read it, with each name written the way
    /// it sounds. `sounds` is keyed by the name as it appears in the script.
    public static func apply(_ sounds: [String: String], to text: String) -> String {
        var respelled: [String: String] = [:]
        for (name, sound) in sounds {
            let sound = readable(sound), name = name.trimmingCharacters(in: .whitespaces)
            if !sound.isEmpty, !name.isEmpty { respelled[name.lowercased()] = sound }
        }
        guard !respelled.isEmpty else { return text }
        // All at once, so that one respelling can't change another. Longer
        // names come first: "Anna Maria" before "Anna".
        let names = respelled.keys.sorted { ($1.count, $0) < ($0.count, $1) }
            .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let pattern = try? NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{M}])(?:\(names))(?![\\p{L}\\p{M}])", options: .caseInsensitive) else { return text }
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
