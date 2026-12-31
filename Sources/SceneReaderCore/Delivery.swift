import Foundation

/// How a line should be spoken, as told to a voice that takes direction.
public enum Emotion: String, CaseIterable {
    case happy, sad, angry, afraid, disgusted, surprised, neutral

    /// Beginnings of words that point to each feeling.
    private static let stems: [(Emotion, [String])] = [
        (.angry, ["ang", "furious", "fury", "rage", "sharp", "arrogan", "bitter", "exasperat", "irritat",
                  "annoy", "snap", "harsh", "rough", "shout", "yell", "indignant", "hostile", "stern",
                  "command", "accus", "threat", "cold", "outrag", "frustrat"]),
        (.afraid, ["afraid", "fear", "fright", "terrif", "terror", "panic", "nervous", "anxious", "worr",
                   "uneas", "tense", "alarm", "scared", "trembl", "desperat", "frantic", "horrif", "horror", "dread"]),
        (.sad, ["sad", "weep", "cry", "crying", "tear", "sob", "griev", "grief", "wear", "tired", "asham",
                "resign", "vanquish", "wistful", "exhaust", "hurt", "sorrow", "mourn", "despair",
                "dazed", "lonel", "defeat", "sigh", "regret", "hopeless", "heartbr", "devastat", "humiliat", "helpless"]),
        (.disgusted, ["disgust", "contempt", "scorn", "sneer", "revuls"]),
        (.surprised, ["surpris", "astonish", "amaz", "unbeliev", "disbelie", "incredul", "shock",
                      "startl", "puzzl", "stunned", "bewilder"]),
        (.happy, ["happ", "joy", "laugh", "smil", "cheer", "excit", "delight", "eager", "glad", "elat",
                  "encourag", "playful", "amus", "proud", "grin", "giggl", "teas"]),
    ]
    /// Beginnings of words for a feeling at full strength.
    private static let strong: [(Emotion, [String])] = [
        (.angry, ["angr", "anger", "furious", "fury", "rage", "raging", "enrag", "outrag", "shout", "yell", "harsh",
                  "bitter", "hostile", "accus", "frustrat"]),
        (.afraid, ["afraid", "fear", "fright", "terrif", "terror", "panic", "scared", "trembl", "desperat", "alarm",
                   "frantic", "horrif", "horror", "dread"]),
        (.sad, ["sad", "weep", "cry", "tear", "sob", "griev", "grief", "despair", "heartbr", "mourn", "devastat",
                "hopeless", "hurt", "sorrow", "asham", "humiliat", "helpless"]),
        (.happy, ["happ", "joy", "overjoy", "laugh", "delight", "excit", "elat", "thrill", "ecsta", "cheer"]),
    ]
    private static let softeners = ["a little", "a bit", "slight", "mild", "faint", "calm", "holding back", "hiding",
                                    "suppress", "trying not", "controlled", "restrained", "subdued", "wry"]

    /// The feeling an actor should be full of from the start of the line, if
    /// a note asks for one that strongly. A quiet or mixed note doesn't.
    public static func mood(in note: String) -> Emotion? {
        // What the other person feels is not what the speaker feels.
        let own = (note.range(of: "responding to ").map { String(note[..<$0.lowerBound]) } ?? note).lowercased()
        guard !softeners.contains(where: own.contains) else { return nil }
        // "taken aback by Ann's anger" isn't angry.
        let felt = own.components(separatedBy: ",").map { $0.components(separatedBy: " by ")[0] }.joined(separator: ", ")
        for word in words(in: felt).reversed() {
            if let match = strong.first(where: { $0.1.contains(where: word.hasPrefix) }) { return match.0 }
        }
        return nil
    }

    /// Words that describe a voice without naming one of the feelings above.
    private static let manner = ["whisper", "soft", "quiet", "loud", "gentl", "tender", "calm", "warm",
        "kind", "affection", "slow", "quick", "fast", "urgent", "hurried", "intens", "intent", "halting",
        "hesita", "reluctan", "embarrass", "firm", "determin", "bravado", "breathless", "plead", "beg",
        "voice", "interrupt", "authorit", "serious", "dry", "wry", "sarcas", "ironic", "flat", "attentive",
        "understanding", "realiz", "realis", "thoughtful", "matter-of-fact", "composure", "recover",
        "formal", "murmur", "mutter", "calling", "ease", "optimis", "simpl", "sincer", "impatien"]

    static func words(in text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0 == "-") }.map(String.init)
    }

    /// The feeling named last wins: "ashamed, but angry" is anger.
    public static func named(in text: String) -> Emotion? {
        for word in words(in: text).reversed() {
            if let match = stems.first(where: { $0.1.contains(where: word.hasPrefix) }) { return match.0 }
        }
        return nil
    }

    public static func describesVoice(_ text: String) -> Bool {
        named(in: text) != nil || words(in: text).contains { word in manner.contains(where: word.hasPrefix) }
    }
}

public enum Delivery {
    /// How many lines a feeling lasts when the script doesn't mention it again.
    private static let lasting = 6
    private static let longest = 160

    /// A short acting note for each spoken line that has something to go on,
    /// by element id: the script's own directions, or how the speaker felt
    /// moments ago, and what the punctuation suggests.
    ///
    /// My marks add how a character is from some line on. With `reactions`,
    /// whoever speaks to that character is told about it as well.
    /// `readings` are the feelings found by reading the whole scene. They fill
    /// in where neither the script nor a mark says anything.
    /// Without `guesses`, only what the script or a mark asks of that very line.
    public static func notes(for scene: ScriptScene, marks: [ScriptMark] = [], reactions: Bool = true,
                             readings: [Int: String] = [:], guesses: Bool = true) -> [Int: String] {
        let placed = ScriptMark.placed(marks.filter { $0.about != nil && !$0.text.isEmpty }, in: scene)
        var state: [String: String] = [:]
        var result: [Int: String] = [:]
        var mood: [String: (note: String, at: Int)] = [:]
        for (i, element) in scene.elements.enumerated() {
            var now = state
            for mark in placed[element.id] ?? [] {
                guard let name = mark.about else { continue }
                now[name] = mark.text
                if mark.lasts {
                    state[name] = mark.text
                    mood[name] = nil
                }
            }
            guard element.kind == .dialogue, let speaker = element.speaker else { continue }
            var parts: [String] = []
            var isHushed = false
            // The script's own direction comes last, as it is about this line.
            if let mine = now[speaker] { parts.append(mine) }
            let directions = asides(in: element.text).filter(isDirection)
            if !directions.isEmpty {
                let note = directions.joined(separator: ", then ")
                parts.append(note)
                if Emotion.named(in: note) != nil { mood[speaker] = (directions.last!, i) }
            } else if guesses, now[speaker] == nil, let reading = readings[element.id], !reading.isEmpty {
                parts.append(reading)
                isHushed = ["quiet", "calm", "soft", "gentl", "whisper"].contains(where: reading.contains)
            } else if guesses, let last = mood[speaker], i - last.at <= lasting {
                parts.append("still " + last.note)
            }
            if guesses, !isHushed, let hint = punctuation(element.spoken) { parts.append(hint) }
            if reactions, !now.isEmpty, let other = listener(at: i, in: scene), let theirs = now[other] {
                parts.append("responding to \(other)'s mood (\(theirs))")
            }
            if !parts.isEmpty { result[element.id] = parts.joined(separator: ", ") }
        }
        return result
    }

    /// How to answer me if I sound a certain way.
    private static func answer(to me: String, sounding feeling: Emotion) -> String? {
        switch feeling {
        case .angry: return "taken aback by \(me)'s anger, tense"
        case .sad: return "gently, moved by \(me)'s sadness"
        case .happy: return "brightening, warmed by \(me)'s happiness"
        case .afraid: return "concerned, alarmed by \(me)'s fear"
        default: return nil
        }
    }

    /// Other ways to say each line that answers one of mine, by how I sound.
    /// The speaker's own directions still come first.
    public static func reactions(to me: String, in scene: ScriptScene, marks: [ScriptMark] = [],
                                 readings: [Int: String] = [:]) -> [Int: [Emotion: String]] {
        let own = notes(for: scene, marks: marks, reactions: false, readings: readings)
        var result: [Int: [Emotion: String]] = [:]
        var previous: String?
        for element in scene.elements where element.kind == .dialogue {
            if previous == me, let speaker = element.speaker, speaker != me {
                for feeling in Emotion.allCases {
                    guard let answer = answer(to: me, sounding: feeling) else { continue }
                    result[element.id, default: [:]][feeling] = [own[element.id], answer].compactMap { $0 }.joined(separator: ", ")
                }
            }
            previous = element.speaker
        }
        return result
    }

    /// Whom a line is probably said to: the last other person who spoke, or
    /// at the start of a scene, the next.
    private static func listener(at i: Int, in scene: ScriptScene) -> String? {
        let speaker = scene.elements[i].speaker
        func isOther(_ element: ScriptElement) -> Bool {
            element.kind == .dialogue && element.speaker != nil && element.speaker != speaker
        }
        return (scene.elements[..<i].last(where: isOther) ?? scene.elements[(i + 1)...].first(where: isOther))?.speaker
    }

    /// Whether an aside says how to speak rather than where to walk.
    private static func isDirection(_ aside: String) -> Bool {
        // Full sentences ("She walks to the door.", "NORA turns.") describe the stage.
        let word = aside.split(separator: " ").first.map(String.init) ?? ""
        if word.count > 2, word == word.prefix(1) + word.dropFirst().uppercased() { return false }
        if aside.contains(". ") || aside.contains(";") { return false }
        let first = word.lowercased()
        let subjects = ["she", "he", "who", "as", "they", "the", "it", "there", "lights", "music", "sound", "sounds"]
        return aside.count <= longest && !subjects.contains(first) && Emotion.describesVoice(aside)
    }

    /// The bracketed parts of a speech.
    static func asides(in text: String) -> [String] {
        var found: [String] = []
        var current = "", depth = 0
        for c in text {
            if c == "(" || c == "[" {
                depth += 1
            } else if c == ")" || c == "]" {
                if depth == 1 {
                    var trimmed = current.trimmingCharacters(in: CharacterSet(charactersIn: " .;,"))
                    if trimmed.lowercased().hasPrefix("then ") { trimmed = String(trimmed.dropFirst(5)) }
                    if !trimmed.isEmpty { found.append(trimmed.prefix(1).lowercased() + trimmed.dropFirst()) }
                    current = ""
                }
                depth = max(0, depth - 1)
            } else if depth > 0 {
                current.append(c)
            }
        }
        return found
    }

    private static func punctuation(_ spoken: String) -> String? {
        let ends = spoken.filter { ".!?".contains($0) }
        let marks = spoken.filter { $0 == "!" }.count
        if marks >= 2 || (marks == 1 && ends.count == 1) { return "raising the voice" }
        return nil
    }
}
