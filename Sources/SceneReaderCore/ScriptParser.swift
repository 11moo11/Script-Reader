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
        let (cast, rest) = extractCast(repairNumberedNames(cleaned))
        let body = joinWrappedCues(dropBackMatter(rest))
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

    private static let splitDash = Pattern(#"- -(?=\S|$)"#)
    private static let brokenWord = Pattern(#"^(.*?)(\p{L}*\p{Ll})-$"#)
    private static let wordEnd = Pattern(#"^(\p{Ll}+)(.*)$"#)

    /// Words that begin longer ones: "any-" / "thing" is one word.
    private static let joiners: Set<String> = [
        "any", "every", "some", "out", "over", "under", "after", "for", "fore", "with", "down",
        "back", "him", "her", "them", "your", "through", "not", "when", "where", "how", "what", "who",
    ]

    /// Short words that rarely end a longer one.
    private static let shortWords: Set<String> = ["it", "he", "we", "you", "she", "and", "the", "but", "that", "was", "his"]

    /// Mends words split across lines ("communi-" / "cation"). The rest of the
    /// script shows whether the hyphen belongs, as in "well-" / "known".
    static func mendBrokenWords(_ input: [SourceLine]) -> [SourceLine] {
        var lines = input
        var vocabulary = Set<String>()
        for line in lines {
            for word in line.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "'" }) {
                // A piece of a broken word isn't evidence of anything.
                if !word.hasSuffix("-") { vocabulary.insert(String(word)) }
            }
        }
        for i in lines.indices.dropLast() {
            guard let a = brokenWord.groups(lines[i].text), let b = wordEnd.groups(lines[i + 1].text) else { continue }
            // "done-" / "it's": what follows is a word of its own.
            if b[2].hasPrefix("'"), ["it", "he", "she", "we", "you", "they", "that", "there", "what", "who"].contains(b[1]) {
                lines[i].text += "-"
                continue
            }
            let left = a[2].lowercased(), right = b[1]
            let keep = !vocabulary.contains(left + right)
                && (vocabulary.contains(left + "-" + right)
                    || (left.count > 2 && (right.count > 3 || (left.count > 3 && shortWords.contains(right))) && !joiners.contains(left) && vocabulary.contains(left) && vocabulary.contains(right)))
            lines[i].text = a[1] + a[2] + (keep ? "-" : "") + b[1]
            lines[i + 1].text = b[2]
            // Closing punctuation goes with the word.
            while let c = lines[i + 1].text.first, !c.isWhitespace {
                lines[i].text.append(c)
                lines[i + 1].text.removeFirst()
            }
            lines[i + 1].text = lines[i + 1].text.trimmingCharacters(in: .whitespaces)
        }
        lines.removeAll { $0.text.isEmpty }
        return lines
    }

    static func clean(_ input: [SourceLine]) -> [SourceLine] {
        var lines: [SourceLine] = input.map { line in
            var l = line
            var t = l.text.precomposedStringWithCompatibilityMapping
                .replacingOccurrences(of: "\u{00AD}", with: "")
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "‘", with: "'")
            t = ftln.replace(t, with: "")
            t = splitDash.replace(t, with: "--")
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
        return mendBrokenWords(lines)
    }

    private static let pageWord = Pattern(#"\bpage\b"#)

    /// Drops running headers and footers that repeat across pages.
    private static func removeFurniture(_ lines: [SourceLine]) -> [SourceLine] {
        var byPage: [Int: [Int]] = [:]
        for (i, l) in lines.enumerated() { byPage[l.page, default: []].append(i) }
        guard byPage.count >= 4 else { return lines }

        func key(_ s: String) -> String {
            // Left and right pages often read "Page 8 Title" and "Title Page 9".
            pageWord.replace(s.lowercased(), with: "").filter { !$0.isNumber && !$0.isWhitespace }
        }
        var pagesWithKey: [String: Set<Int>] = [:]
        var edges: [Int] = []
        for (page, idx) in byPage {
            for i in Set(idx.prefix(2) + idx.suffix(2)) {
                edges.append(i)
                pagesWithKey[key(lines[i].text), default: []].insert(page)
            }
        }
        let threshold = max(3, Int(Double(byPage.count) * 0.3))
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
        #"(?:[IVXL]+|\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|(?:the\s+)?(?:first|second|third|fourth|fifth))"#
    private static let actHeading = Pattern(
        #"^(act|part)\s+("# + number + #")\b(?:[\s,.:;|/\-–—]*(?:scene|sc\.)\s*("# + number + #")\b)?(.*)$"#,
        caseInsensitive: true)
    private static let sceneHeading = Pattern(
        #"^(scene)\s+("# + number + #")\b(.*)$"#, caseInsensitive: true)
    private static let ordinalAct = Pattern(
        #"^(?:the\s+)?(first|second|third|fourth|fifth)\s+(act|scene)[.:]?$"#, caseInsensitive: true)
    private static let namedPart = Pattern(
        #"^(prologue|epilogue|induction)[.:]?$"#, caseInsensitive: true)

    struct Heading: Equatable {
        var act: String?
        var scene: String?
        var named: String?
        /// "Act", or "Part" for plays divided that way.
        var division = "Act"
    }

    static func headingParts(_ line: String) -> Heading? {
        guard let first = line.first, first.isUppercase, line.count <= 90 else { return nil }
        if let g = namedPart.groups(line) {
            return Heading(named: g[1].capitalized)
        }
        if let g = ordinalAct.groups(line) {
            let n = canonicalNumber(g[1])
            return g[2].lowercased() == "act" ? Heading(act: n) : Heading(scene: n)
        }
        // After the number only punctuation-led subtitles are allowed, so
        // that dialogue such as "Act one of us will" is not a heading.
        // A keyword in capitals ("SCENE 2 The garden") is clear enough by itself.
        func tailIsSubtitle(_ tail: String, keyword: String) -> Bool {
            let t = tail.trimmingCharacters(in: .whitespaces)
            guard let c = t.first else { return true }
            if ".:,;-–—|/([".contains(c) || t.allSatisfy(\.isNumber) { return true }
            return keyword == keyword.uppercased() && (c.isUppercase || c.isNumber)
        }
        if let g = actHeading.groups(line), tailIsSubtitle(g[4], keyword: g[1]) {
            return Heading(act: canonicalNumber(g[2]),
                           scene: g[3].isEmpty ? nil : canonicalNumber(g[3]),
                           division: g[1].capitalized)
        }
        if let g = sceneHeading.groups(line), tailIsSubtitle(g[3], keyword: g[1]) {
            return Heading(scene: canonicalNumber(g[2]))
        }
        return nil
    }

    private static func canonicalNumber(_ raw: String) -> String {
        var s = raw.lowercased()
        if s.hasPrefix("the ") { s = s.dropFirst(4).trimmingCharacters(in: .whitespaces) }
        let words = ["one", "two", "three", "four", "five", "six", "seven",
                     "eight", "nine", "ten", "eleven", "twelve",
                     "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                     "eighteen", "nineteen", "twenty"]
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

    /// "ERIKA a neighbor", with only the capitals to mark the name.
    private static let capsEntry = Pattern(
        #"^(\p{Lu}[\p{Lu}'\-]+(?:\s+\p{Lu}[\p{Lu}'\-]+){0,3})\s+(?:[^\p{L}:.]*\s)?(\p{L}.*)$"#)
    private static let openingSpeech = Pattern(#"^(\p{Lu}[\p{Lu}'\- ]+)\.\s+\S"#)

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
            // An opening stage direction, or "NORA. Words" from someone listed.
            if t.hasPrefix("("), !cast.isEmpty { break }
            if let g = openingSpeech.groups(t), seen.contains(where: { $0 == g[1] || $0.hasPrefix(g[1] + " ") }) { break }
            if let g = castEntry.groups(t) ?? capsEntry.groups(t) {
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
        guard !cast.isEmpty else { return ([], lines) }
        var body = lines
        // Title page, copyright notice and introduction come before the cast.
        let isFrontMatter = cast.count >= 2 && start * 3 < lines.count
        body.removeSubrange((isFrontMatter ? 0 : start)..<end)
        return (cast, body)
    }

    // MARK: - Tidying the body

    private static let numberedName = Pattern(
        #"^[^\p{L}(\[]{0,3}(\p{Lu}[\p{Lu}'\-]+)\s+([IVXHETLl1nmiu]{1,4})c?(?=\s*(?:[.:,(\[]|$)|\s+I\b|\s+I')(.*)$"#)
    /// How text recognition misreads the serifs of II and III.
    private static let misreadNumerals: [String: String] = [
        "n": "II", "H": "II", "ii": "II", "ll": "II", "11": "II", "U": "II", "u": "II", "Il": "II", "lI": "II",
        "m": "III", "in": "III", "ni": "III", "iii": "III", "HI": "III", "IH": "III", "EH": "III", "IE": "III",
        "EI": "III", "ffl": "III", "Ill": "III", "111": "III", "l": "I", "1": "I", "i": "I",
    ]

    /// Mends scanned names in a numbered group, so that "CHILD n." and
    /// "CHILD HI." become "CHILD II." and "CHILD III.".
    static func repairNumberedNames(_ lines: [SourceLine]) -> [SourceLine] {
        let roman: Set<String> = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"]
        var found: [String: Set<String>] = [:]
        for line in lines {
            if let g = numberedName.groups(line.text), roman.contains(g[2]) { found[g[1], default: []].insert(g[2]) }
        }
        return lines.map { line in
            guard let g = numberedName.groups(line.text), (found[g[1]]?.count ?? 0) >= 2,
                  let numeral = roman.contains(g[2]) ? g[2] : misreadNumerals[g[2]] else { return line }
            var line = line
            let rest = g[3]
            let separated = rest.isEmpty || !rest.hasPrefix(" ") || rest.trimmingCharacters(in: .whitespaces).hasPrefix("(")
            line.text = g[1] + " " + numeral + (separated ? "" : ".") + rest
            return line
        }
    }

    private static let theEnd = Pattern(
        #"^[\W_]*(?:the\s+end|end\s+of\s+(?:the\s+)?play|finis)[\W_]*$"#, caseInsensitive: true)

    /// Production notes, property lists and the like follow "THE END".
    static func dropBackMatter(_ lines: [SourceLine]) -> [SourceLine] {
        guard let end = lines.lastIndex(where: { theEnd.matches($0.text) }), end * 2 > lines.count,
              !lines[end...].contains(where: { headingParts($0.text) != nil }) else { return lines }
        return Array(lines[...end])
    }

    private static let openCue = Pattern(#"^\p{Lu}[\p{Lu}'\-.]+(?:\s+[\p{Lu}\d][\p{Lu}'\-.]*){0,3}\s*\([^)]*$"#)
    private static let closedCue = Pattern(#"^[^(]*\([^)]*\)\s*(?:[.:]|$|["']?\p{Lu})"#)

    /// Rejoins "NORA (crossing to the" / "stove). Good morning." so that the
    /// speaker is recognised.
    static func joinWrappedCues(_ lines: [SourceLine]) -> [SourceLine] {
        var result: [SourceLine] = []
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if openCue.matches(line.text) {
                var text = line.text
                var j = i + 1
                while j < lines.count, j - i <= 12, !text.contains(")") {
                    text = join(text, lines[j].text)
                    j += 1
                }
                if closedCue.matches(text) {
                    line.text = text
                    line.isItalic = false
                    i = j - 1
                }
            }
            result.append(line)
            i += 1
        }
        return result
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

    /// Where the bracket that is already open at the start of `s` closes.
    private static func closingIndex(_ s: String, depth: Int) -> String.Index? {
        var depth = depth
        for i in s.indices {
            if "([".contains(s[i]) { depth += 1 }
            if ")]".contains(s[i]) {
                depth -= 1
                if depth == 0 { return i }
            }
        }
        return nil
    }

    private static let dash = Pattern(#"(\s*)(?:-{2,}|—)(?:\s*(?:-{2,}|—))*(\s*)"#)
    private static let evenDash = Pattern(#"\s+—\s+"#)
    private static let anyDash = Pattern(#"\s*—\s*"#)
    private static let spaceRun = Pattern(#"\s{2,}"#)
    private static let spaceBefore = Pattern(#"\s+([!?;,)\]])"#)
    private static let spaceAfter = Pattern(#"([(\[])\s+"#)

    /// Typewriter habits and scanning slips made easier to read: "--" becomes
    /// a dash, and stray spaces go.
    static func tidy(_ text: String) -> String {
        var t = dash.replace(text, with: "$1—$2")
        // A dash with a space on one side only is meant to have none.
        t = evenDash.replace(t, with: "\u{1}")
        t = anyDash.replace(t, with: "—").replacingOccurrences(of: "\u{1}", with: " — ")
        t = spaceRun.replace(t, with: " ")
        t = spaceBefore.replace(t, with: "$1")
        t = spaceAfter.replace(t, with: "$1")
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// The part of a line that is said, or a direction without its brackets.
    public static func spoken(_ text: String, kind: ScriptElement.Kind) -> String {
        kind == .dialogue ? spokenText(text) : text.trimmingCharacters(in: CharacterSet(charactersIn: "()[] "))
    }

    private static func assemble(body: [SourceLine], cues: CueDetector, cast: [CastMember]) -> Script {
        var scenes: [ScriptScene] = []
        var elements: [ScriptElement] = []
        var act: String?, scene: String?, named: String?
        var division = "Act"
        var page = 0
        var pages: [Int: Int] = [:]  // element id -> page
        var speaker: String?
        var speech = ""
        var direction = ""
        var depth = 0
        var nextID = 0
        var order: [String] = []
        var counts: [String: Int] = [:]
        var directionText: [String] = []

        func emit(_ kind: ScriptElement.Kind, _ who: String?, _ text: String) {
            let text = tidy(text)
            elements.append(ScriptElement(id: nextID, kind: kind, speaker: who, text: text, spoken: spoken(text, kind: kind)))
            pages[nextID] = page
            nextID += 1
        }
        func flushDirection() {
            guard !direction.isEmpty else { return }
            emit(.direction, nil, direction)
            directionText.append(direction)
            direction = ""
        }
        func flushSpeech() {
            guard !speech.isEmpty else { return }
            if let who = speaker, spokenText(speech).contains(where: { $0.isLetter || $0.isNumber }) {
                if counts[who] == nil { order.append(who) }
                counts[who, default: 0] += 1
                emit(.dialogue, who, speech)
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
                if let act { parts.append("\(division) \(act)") }
                if let scene { parts.append("Scene \(scene)") }
                var title = parts.joined(separator: ", ")
                if title.isEmpty { title = "Opening" }
                scenes.append(ScriptScene(id: scenes.count, title: title, elements: elements,
                                          page: elements.first.flatMap { pages[$0.id] }))
                elements = []
            }
            // Otherwise keep the directions: they belong to the next scene.
        }

        for line in body {
            let t = line.text
            defer { page = line.page }
            if let h = headingParts(t) {
                // Repeats of the current heading are running headers.
                let newAct = h.act != nil && (h.act != act || h.division != division)
                let newScene = h.scene != nil && h.scene != scene
                if newAct || newScene || (h.named != nil && h.named != named) {
                    closeScene()
                    if newAct { act = h.act; scene = nil; division = h.division }
                    if let s = h.scene { scene = s }
                    named = h.named
                    if h.named != nil { act = nil; scene = nil }
                }
                continue
            }
            if depth > 0 {
                // "(She sits.) Come here": the words after a direction that
                // interrupts a speech still belong to the speaker.
                if speech.isEmpty, speaker != nil, cues.cue(for: t, strict: true) == nil,
                   let close = closingIndex(t, depth: depth) {
                    let after = t[t.index(after: close)...].trimmingCharacters(in: .whitespaces)
                    if after.contains(where: \.isLetter) {
                        direction = join(direction, String(t[...close]))
                        addSpeech(after)
                        depth = max(0, bracketBalance(after))
                        continue
                    }
                }
                depth += bracketBalance(t)
                // Keep a parenthetical that sits inside a speech with it.
                if speech.isEmpty { direction = join(direction, t) } else { speech = join(speech, t) }
                if depth <= 0 { depth = 0; flushDirection() }
                // A runaway unclosed bracket must not swallow the script.
                if cues.cue(for: t, strict: true) != nil { depth = 0 }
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
            scenes = SceneSplitter.split(scenes[0].elements, pages: pages)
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
