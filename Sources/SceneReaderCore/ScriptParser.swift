import Foundation

/// Turns lines of a play script into acts, scenes, speeches and characters.
///
/// Scripts are laid out in many ways, so parsing runs in passes: clean page
/// furniture, read the cast list, work out which speaker-name style the script
/// uses, then walk the body.
public enum ScriptParser {

    public static func parse(_ text: String) -> Script {
        parse(text.components(separatedBy: .newlines).map { SourceLine($0) })
    }

    public static func parse(_ input: [SourceLine]) -> Script {
        let cleaned = clean(input)
        let (cast, body) = extractCast(cleaned)
        let cues = CueDetector(body: body, cast: cast)
        return assemble(body: body, cues: cues, cast: cast)
    }

    // MARK: - Cleaning

    private static let ftln = Pattern(#"\bFTLN\s*\d+\b"#)
    private static let pageNumber = Pattern(#"^(?:page\s+)?[-–—]?\s*\d{1,4}\s*[-–—]?\.?$"#, caseInsensitive: true)
    private static let runningHead = Pattern(#"\S.*\bACT\s+[0-9IVX]+\.?\s+SC\.\s*[0-9IVX]+"#)
    private static let spacedLineNumber = Pattern(#"(?:\s{2,}|\t)\d{1,4}\s*$"#)
    private static let fiveLineNumber = Pattern(#"(?<=\D)\s+\d{0,3}[05]\s*$"#)
    private static let spaces = Pattern(#"[ \u00A0]{3,}"#)

    static func clean(_ input: [SourceLine]) -> [SourceLine] {
        var lines: [SourceLine] = input.map { line in
            var l = line
            var t = l.text.precomposedStringWithCompatibilityMapping
                .replacingOccurrences(of: "\u{00AD}", with: "")
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "‘", with: "'")
            t = ftln.replace(t, with: "")
            t = spaces.replace(t, with: "  ")
            l.text = t.trimmingCharacters(in: .whitespaces)
            return l
        }
        lines.removeAll { $0.text.isEmpty }
        lines = removeFurniture(lines)
        lines.removeAll { pageNumber.matches($0.text) || runningHead.matches($0.text) }

        // Verse editions print a line number every five lines.
        let numbered = lines.filter { fiveLineNumber.matches($0.text) }.count
        let hasMarginNumbers = numbered >= 10 && numbered * 50 >= lines.count
        for i in lines.indices {
            var t = spacedLineNumber.replace(lines[i].text, with: "")
            if hasMarginNumbers, headingParts(t) == nil {
                t = fiveLineNumber.replace(t, with: "")
            }
            lines[i].text = t.trimmingCharacters(in: .whitespaces)
        }
        lines.removeAll { $0.text.isEmpty }
        return lines
    }

    /// Drops running headers and footers that repeat across pages.
    private static func removeFurniture(_ lines: [SourceLine]) -> [SourceLine] {
        var byPage: [Int: [Int]] = [:]
        for (i, l) in lines.enumerated() { byPage[l.page, default: []].append(i) }
        guard byPage.count >= 4 else { return lines }

        func key(_ s: String) -> String {
            s.lowercased().filter { !$0.isNumber && !$0.isWhitespace }
        }
        var pagesWithKey: [String: Set<Int>] = [:]
        var edges: [Int] = []
        for (page, idx) in byPage {
            for i in Set(idx.prefix(2) + idx.suffix(2)) {
                edges.append(i)
                pagesWithKey[key(lines[i].text), default: []].insert(page)
            }
        }
        let threshold = max(3, Int(Double(byPage.count) * 0.35))
        var drop = Set<Int>()
        for i in edges {
            let t = lines[i].text
            guard t.count < 70, !t.hasSuffix(":"), headingParts(t) == nil else { continue }
            if (pagesWithKey[key(t)]?.count ?? 0) >= threshold { drop.insert(i) }
        }
        return lines.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }

    // MARK: - Headings

    private static let number =
        #"(?:[IVXL]+|\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|first|second|third|fourth|fifth)"#
    private static let actHeading = Pattern(
        #"^(act)\s+("# + number + #")\b(?:[\s,.:;|\-–—]*(?:scene|sc\.)\s*("# + number + #")\b)?(.*)$"#,
        caseInsensitive: true)
    private static let sceneHeading = Pattern(
        #"^(scene)\s+("# + number + #")\b(.*)$"#, caseInsensitive: true)
    private static let ordinalAct = Pattern(
        #"^(first|second|third|fourth|fifth)\s+act[.:]?$"#, caseInsensitive: true)
    private static let namedPart = Pattern(
        #"^(prologue|epilogue|induction)[.:]?$"#, caseInsensitive: true)

    struct Heading: Equatable {
        var act: String?
        var scene: String?
        var named: String?
    }

    static func headingParts(_ line: String) -> Heading? {
        guard let first = line.first, first.isUppercase, line.count <= 90 else { return nil }
        if let g = namedPart.groups(line) {
            return Heading(named: g[1].capitalized)
        }
        if let g = ordinalAct.groups(line) {
            return Heading(act: canonicalNumber(g[1]))
        }
        // After the number only punctuation-led subtitles are allowed, so
        // that dialogue such as "Act one of us will" is not a heading.
        func tailIsSubtitle(_ tail: String) -> Bool {
            let t = tail.trimmingCharacters(in: .whitespaces)
            guard let c = t.first else { return true }
            return ".:,;-–—|(".contains(c)
        }
        if let g = actHeading.groups(line), tailIsSubtitle(g[4]) {
            return Heading(act: canonicalNumber(g[2]),
                           scene: g[3].isEmpty ? nil : canonicalNumber(g[3]))
        }
        if let g = sceneHeading.groups(line), tailIsSubtitle(g[3]) {
            return Heading(scene: canonicalNumber(g[2]))
        }
        return nil
    }

    private static func canonicalNumber(_ raw: String) -> String {
        let s = raw.lowercased()
        let words = ["one", "two", "three", "four", "five", "six", "seven",
                     "eight", "nine", "ten", "eleven", "twelve"]
        let ordinals = ["first", "second", "third", "fourth", "fifth"]
        if let i = words.firstIndex(of: s) { return String(i + 1) }
        if let i = ordinals.firstIndex(of: s) { return String(i + 1) }
        if Int(s) != nil { return s }
        let values: [Swift.Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50]
        var total = 0, previous = 0
        for c in s.reversed() {
            let v = values[c] ?? 0
            total += v < previous ? -v : v
            previous = max(previous, v)
        }
        return String(total)
    }

    // MARK: - Cast list

    private static let castHeader = Pattern(
        #"^(?:the\s+)?(?:characters(?:\s+(?:in|of)\s+the\s+play)?|cast(?:\s+of\s+characters)?|dramatis\s+person(?:ae|æ)|persons(?:\s+(?:of\s+the\s+play|in\s+the\s+play|represented))?|the\s+people(?:\s+of\s+the\s+play)?)\s*[:.]?$"#,
        caseInsensitive: true)
    private static let castEnd = Pattern(
        #"^(?:setting|place|time|scene|synopsis|act)\b"#, caseInsensitive: true)
    private static let castEntry = Pattern(
        #"^((?:(?:Mr|Mrs|Ms|Dr|St|Rev|MR|MRS|MS|DR|ST|REV)\.\s+)?\p{Lu}[\p{L}'\-]*(?:\s+(?:of\s+|the\s+)?\p{Lu}[\p{L}'\-]*){0,3})\s*(?:(?:[,:(]|\s[-–—]|[–—]|\.{2,})\s*(.*?)\)?)?\.?$"#)

    struct CastMember { var name: String; var about: String }

    static func extractCast(_ lines: [SourceLine]) -> ([CastMember], [SourceLine]) {
        guard let start = lines.firstIndex(where: { castHeader.matches($0.text) }) else {
            return ([], lines)
        }
        var cast: [CastMember] = []
        var end = start + 1
        var seen = Set<String>()
        while end < lines.count, end - start < 80 {
            let t = lines[end].text
            if headingParts(t) != nil || castEnd.matches(t) { break }
            if let g = castEntry.groups(t) {
                let key = CueDetector.key(g[1])
                // A repeated bare name means the dialogue has started.
                if seen.contains(key), g[2].isEmpty { break }
                seen.insert(key)
                cast.append(CastMember(name: key, about: g[2]))
            } else if t.contains(":") || t.count > 90 {
                break
            } else if !cast.isEmpty {
                cast[cast.count - 1].about += " " + t
            }
            end += 1
        }
        var body = lines
        body.removeSubrange(start..<end)
        return (cast, body)
    }

    // MARK: - Assembly

    private static let bracketed = Pattern(#"\([^()]*\)|\[[^\[\]]*\]"#)
    private static let stageLine = Pattern(
        #"^(?:(?:Enter|Re-enter|Exit|Exeunt)\b(?!\s+(?:the|my|your)\b.*\?)|(?:CURTAIN|Curtain|BLACKOUT|Blackout|THE END|The End|END OF|End of (?:Act|Scene|Play))\b|Lights\s+(?:up|down|fade|dim|rise)\b|INTERMISSION|Intermission\b)"#)
    private static let doubleSpaces = Pattern(#"\s{2,}"#)
    private static let spaceBeforePunctuation = Pattern(#"\s+([,.;:!?])"#)

    static func spokenText(_ text: String) -> String {
        var t = text
        // Twice, to handle one level of nesting.
        t = bracketed.replace(bracketed.replace(t, with: " "), with: " ")
        t = doubleSpaces.replace(t, with: " ")
        t = spaceBeforePunctuation.replace(t, with: "$1")
        return t.trimmingCharacters(in: .whitespaces)
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if a.hasSuffix("-"), !a.hasSuffix("--"), b.first?.isLowercase == true { return a + b }
        return a + " " + b
    }

    private static func bracketBalance(_ s: String) -> Int {
        s.reduce(0) { n, c in
            if c == "(" || c == "[" { return n + 1 }
            if c == ")" || c == "]" { return n - 1 }
            return n
        }
    }

    private static func assemble(body: [SourceLine], cues: CueDetector, cast: [CastMember]) -> Script {
        var scenes: [ScriptScene] = []
        var elements: [ScriptElement] = []
        var act: String?, scene: String?, named: String?
        var speaker: String?
        var speech = ""
        var direction = ""
        var depth = 0
        var nextID = 0
        var order: [String] = []
        var counts: [String: Int] = [:]
        var directionText: [String] = []

        func emit(_ kind: ScriptElement.Kind, _ who: String?, _ text: String, _ spoken: String) {
            elements.append(ScriptElement(id: nextID, kind: kind, speaker: who, text: text, spoken: spoken))
            nextID += 1
        }
        func flushDirection() {
            guard !direction.isEmpty else { return }
            emit(.direction, nil, direction, direction.trimmingCharacters(in: CharacterSet(charactersIn: "()[] ")))
            directionText.append(direction)
            direction = ""
        }
        func flushSpeech() {
            guard !speech.isEmpty else { return }
            let spoken = spokenText(speech)
            if let who = speaker, spoken.contains(where: { $0.isLetter || $0.isNumber }) {
                if counts[who] == nil { order.append(who) }
                counts[who, default: 0] += 1
                emit(.dialogue, who, speech, spoken)
            } else {
                direction = join(direction, speech)
                flushDirection()
            }
            speech = ""
        }
        func addDirection(_ t: String) {
            flushSpeech()
            direction = join(direction, t)
        }
        func addSpeech(_ t: String) {
            flushDirection()
            speech = join(speech, t)
        }
        func closeScene() {
            flushSpeech()
            flushDirection()
            speaker = nil
            depth = 0
            if elements.contains(where: { $0.kind == .dialogue }) {
                var parts: [String] = []
                if let named { parts.append(named) }
                if let act { parts.append("Act \(act)") }
                if let scene { parts.append("Scene \(scene)") }
                var title = parts.joined(separator: ", ")
                if title.isEmpty { title = "Opening" }
                scenes.append(ScriptScene(id: scenes.count, title: title, elements: elements))
                elements = []
            }
            // Otherwise keep the directions: they belong to the next scene.
        }

        for line in body {
            let t = line.text
            if let h = headingParts(t) {
                // Repeats of the current heading are running headers.
                let newAct = h.act != nil && h.act != act
                let newScene = h.scene != nil && h.scene != scene
                if newAct || newScene || (h.named != nil && h.named != named) {
                    closeScene()
                    if newAct { act = h.act; scene = nil }
                    if let s = h.scene { scene = s }
                    named = h.named
                    if h.named != nil { act = nil; scene = nil }
                }
                continue
            }
            if depth > 0 {
                depth += bracketBalance(t)
                // Keep a parenthetical that sits inside a speech with it.
                if speech.isEmpty { direction = join(direction, t) } else { speech = join(speech, t) }
                if depth <= 0 { depth = 0; flushDirection() }
                // A runaway unclosed bracket must not swallow the script.
                if cues.cue(for: t) != nil { depth = 0 }
                continue
            }
            if let cue = cues.cue(for: t) {
                flushSpeech()
                flushDirection()
                speaker = cue.name
                if !cue.rest.isEmpty {
                    addSpeech(cue.rest)
                    depth = max(0, bracketBalance(cue.rest))
                }
                continue
            }
            let opens = t.hasPrefix("(") || t.hasPrefix("[")
            let balance = bracketBalance(t)
            if opens, balance > 0 {
                addDirection(t)
                depth = balance
            } else if opens, t.hasSuffix(")") || t.hasSuffix("]"), spokenText(t).isEmpty {
                addDirection(t)
                flushDirection()
            } else if stageLine.matches(t) {
                addDirection(t)
                flushDirection()
                speaker = nil
            } else if line.isItalic {
                addDirection(t)
            } else if speaker != nil {
                addSpeech(t)
                depth = max(0, balance)
            } else {
                addDirection(t)
            }
        }
        closeScene()

        if scenes.count == 1, scenes[0].title == "Opening" {
            scenes[0] = ScriptScene(id: 0, title: "Whole script", elements: scenes[0].elements)
        }

        let characters = order.map { name -> Character in
            let member = cues.castMember(for: name, in: cast)
            return Character(
                name: name,
                about: member?.about ?? "",
                gender: GenderGuesser.guess(name: name, about: member?.about ?? "",
                                            directions: directionText),
                lineCount: counts[name] ?? 0)
        }.sorted { $0.lineCount > $1.lineCount }
        return Script(scenes: scenes, characters: characters)
    }
}
