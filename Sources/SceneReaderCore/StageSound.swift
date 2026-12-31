import Foundation

/// A sound effect that comes with the app, cued by the stage directions. The
/// raw value names its file in `effects`.
public enum StageSound: String, CaseIterable, Identifiable {
    case plane, whistle, departing, train, siren, marching, trucks, slam, open, close, knock, lock, doorbell,
         phone, glass, footsteps, bell, thunder, rain, wind, gunshot, explosion, dog, applause, clock
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .plane: return "Plane overhead"
        case .whistle: return "Train whistle"
        case .departing: return "Train leaving"
        case .train: return "Train passing"
        case .siren: return "Siren"
        case .marching: return "Marching boots"
        case .trucks: return "Army trucks"
        case .slam: return "Door slam"
        case .open: return "Door opening"
        case .close: return "Door closing"
        case .knock: return "Knock at the door"
        case .lock: return "Key in a lock"
        case .doorbell: return "Doorbell"
        case .phone: return "Telephone"
        case .glass: return "Breaking glass"
        case .footsteps: return "Footsteps"
        case .bell: return "Church bell"
        case .thunder: return "Thunder"
        case .rain: return "Rain"
        case .wind: return "Wind"
        case .gunshot: return "Gunshot"
        case .explosion: return "Explosion"
        case .dog: return "Dog barking"
        case .applause: return "Applause"
        case .clock: return "Ticking clock"
        }
    }

    /// Words that make a train, a storm or a phone something to hear, and not
    /// something to look at or talk about.
    private static let audible = #"\b(sounds?|nois\w*|hears?|heard|rumbl\w*|roar\w*|whistl\w*|approach\w*|arriv\w*|depart\w*|pass\w*|clatter\w*)\b"#

    /// What a sentence has to match, all of it. The first sound of a group
    /// that fits is the one meant.
    private static let cues: [[(StageSound, [String])]] = [
        [(.plane, [#"\b(air)?planes?\b|\baircraft\b|\bbombers?\b"#])],
        [(.whistle, [#"\btrain\b.*\bwhistl|\bwhistl\w* of (a|the) train"#]),
         (.departing, [#"\btrain\b"#, #"\bdepart\w*|\bleav(es|ing)\b|\bpull\w* (out|away)|\bstart\w*\b|\baccelerat"#, audible]),
         (.train, [#"\btrains?\b"#, audible])],
        [(.siren, [#"\bsirens?\b"#])],
        [(.marching, [#"\bmarching\b"#, #"\b(feet|boots|soldiers|troops|sounds?|nois\w*|hears?|heard)\b"#])],
        [(.trucks, [#"\b(tanks|trucks|convoy)\b"#])],
        [(.doorbell, [#"\bdoor ?bell\b"#]),
         (.knock, [#"\bknock(s|ing)? (at|on)\b|\b(a|loud|the|of) knock(s|ing)?\b"#]),
         (.slam, [#"\bdoor\b.*\bslam|\bslam\w*\b.*\bdoor\b"#]),
         (.lock, [#"\b(un)?lock(s|ing)\b.*\bdoor\b|\bunlock\b.*\bdoor\b|\bkey\b.*\block\b"#]),
         (.open, [#"\bopen(s|ed|ing)? (the|a|her|his|their) (\w+ )?door\b|\bdoor\b( \w+)? opens\b"#]),
         (.close, [#"\b(clos|shut)(es|e|s|ed|ing|ting)? (the|a|her|his|their) (\w+ )?door\b|\bdoor\b( \w+)? (closes|shuts)\b"#])],
        [(.phone, [#"\b(tele)?phone\b"#, #"\brings?\b|\bringing\b"#])],
        [(.glass, [#"\bglass\b|\bwindow\b|\bbottle\b"#, #"\bbreak(s|ing)?\b|\bshatter\w*|\bsmash\w*|\bsteps? on\b"#])],
        [(.footsteps, [#"\bfootsteps\b"#])],
        [(.bell, [#"(?<!door)(?<!door )\bbells?\b"#, #"\brings?\b|\bringing\b|\btoll\w*|\bchim\w*|\bstrik\w*|\bsounds?\b"#])],
        [(.thunder, [#"\bthunder"#])],
        [(.rain, [#"\brain(s|ing|storm)?\b"#])],
        [(.wind, [#"\bwind\b (howl|blow|whistl|rise|moan|is heard)|\bsounds? of (the )?wind\b|\bhowling wind\b"#])],
        [(.gunshot, [#"\bgun ?(shots?|fire)\b|\bshots? (is|are|rings?|fired|heard)\b|\bsounds? of (a )?shots?\b"#])],
        [(.explosion, [#"\bexplosions?\b|\bexplodes\b|\bbombs? (fall|drop|go)"#])],
        [(.dog, [#"\bdogs?\b.*\bbark|\bbark\w* of\b.*\bdogs?\b"#])],
        [(.applause, [#"\bapplau(se|ds?)\b"#])],
        [(.clock, [#"\bclock\b.*\btick|\bticking\b.*\bclock\b"#])],
    ]
    /// A sound that ends, or that isn't there, isn't started.
    private static let ending = #"\b(fade|fades|fading|die|dies|dying)\b(?! in)|\bstops?\b|\bceases?\b|\bno (sound|noise|answer)|\bsilent\b|\bas if\b|\bwithout\b"#

    /// Doors that don't sound like the door of a room.
    private static let otherDoor = #"\b(refrigerator|fridge|closet|washer|cupboard|cabinet|oven|car|swinging)\b.*\bdoor"#
    private static let doors: Set<StageSound> = [.open, .close, .slam, .lock]

    /// The sounds that a stage direction asks for, in the order it does.
    public static func heard(in direction: String) -> [StageSound] {
        var found: [StageSound] = []
        for sentence in direction.lowercased().components(separatedBy: CharacterSet(charactersIn: ".;!?\n")) {
            guard sentence.range(of: ending, options: .regularExpression) == nil else { continue }
            let isOtherDoor = sentence.range(of: otherDoor, options: .regularExpression) != nil
            let sounds = cues.compactMap { group -> (StageSound, String.Index)? in
                for (sound, patterns) in group {
                    let places = patterns.compactMap { sentence.range(of: $0, options: .regularExpression) }
                    if places.count == patterns.count { return (sound, places[0].lowerBound) }
                }
                return nil
            }
            for (sound, _) in sounds.sorted(by: { $0.1 < $1.1 })
            where !found.contains(sound) && !(isOtherDoor && doors.contains(sound)) { found.append(sound) }
        }
        return found
    }

    /// The sentence of a direction that asks for this sound.
    private func sentence(in direction: String) -> String {
        let text = direction.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let sentences = text.components(separatedBy: CharacterSet(charactersIn: ".;!?"))
        let found = sentences.first { Self.heard(in: $0).contains(self) } ?? text
        return found.trimmingCharacters(in: CharacterSet(charactersIn: " ()[]/"))
    }

    /// A sound where the script asks for it.
    public struct Cue: Equatable, Identifiable {
        public let sound: StageSound
        /// The line or direction it is in, by element id.
        public let element: Int
        /// The sentence that asks for it.
        public let direction: String
        /// Whether it comes after everything that is said there.
        public let comesAfter: Bool
        public var id: String { "\(element)|\(sound.rawValue)" }
    }

    public static func cues(in scene: ScriptScene) -> [Cue] {
        scene.elements.flatMap { element -> [Cue] in
            guard element.kind == .dialogue else {
                return heard(in: element.text).map { Cue(sound: $0, element: element.id, direction: $0.sentence(in: element.text), comesAfter: false) }
            }
            var result: [Cue] = []
            for aside in Delivery.asides(in: element.text) {
                let last = element.text.lowercased().range(of: aside.lowercased(), options: .backwards)
                let isLast = last.map { !element.text.lowercased()[$0.upperBound...].contains(where: \.isLetter) } ?? false
                for sound in heard(in: aside) where !result.contains(where: { $0.sound == sound }) {
                    result.append(Cue(sound: sound, element: element.id, direction: sound.sentence(in: aside), comesAfter: isLast && !element.spoken.isEmpty))
                }
            }
            return result
        }
    }

    /// Which sounds start as each element's turn comes, by its position in
    /// the scene. One position further is the end of the scene. Directions
    /// that nobody reads pass their sounds on to the next line.
    public static func schedule(_ cues: [Cue], in scene: ScriptScene, readsDirections: Bool) -> [Int: [StageSound]] {
        let byElement = Dictionary(grouping: cues, by: \.element)
        var result: [Int: [StageSound]] = [:]
        var waiting: [StageSound] = []
        for (i, element) in scene.elements.enumerated() {
            let mine = byElement[element.id] ?? []
            waiting += mine.filter { !$0.comesAfter }.map(\.sound)
            guard element.kind == .dialogue || readsDirections else { continue }
            if !waiting.isEmpty { result[i] = waiting }
            waiting = mine.filter(\.comesAfter).map(\.sound)
        }
        if !waiting.isEmpty { result[scene.elements.count] = waiting }
        return result.mapValues { sounds in sounds.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    }
}
