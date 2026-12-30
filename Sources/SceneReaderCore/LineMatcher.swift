import Foundation

/// Compares what the actor has said so far with the line in the script.
public struct LineMatcher {

    public struct Result: Equatable {
        /// Indices into `words` that have been heard.
        public var heard: Set<Int>
        /// Share of the line heard, 0...1.
        public var coverage: Double
        /// The end of the line has been heard.
        public var reachedEnd: Bool
        public var spokeAnything: Bool

        public static let empty = Result(heard: [], coverage: 0, reachedEnd: false, spokeAnything: false)
    }

    /// The line split for display, one entry per printed word.
    public let words: [String]
    private let tokens: [String]
    private let owner: [Int]  // token index -> word index

    public init(line: String) {
        words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        var tokens: [String] = []
        var owner: [Int] = []
        for (i, word) in words.enumerated() {
            for t in Self.tokenize(word) {
                tokens.append(t)
                owner.append(i)
            }
        }
        self.tokens = tokens
        self.owner = owner
    }

    private static let aliases: [String: String] = [
        "o": "oh", "ok": "okay", "mr": "mister", "mrs": "missus", "dr": "doctor", "st": "saint",
    ]
    private static let homophones: [Set<String>] = [
        ["there", "their", "theyre"], ["to", "too", "two"], ["your", "youre"], ["its", "tis"],
        ["here", "hear"], ["no", "know"], ["right", "write"], ["ay", "aye", "i", "eye"],
        ["thee", "the"], ["by", "buy", "bye"], ["for", "four"], ["our", "hour", "are"],
    ]

    static func tokenize(_ s: String) -> [String] {
        let separated = s.lowercased()
            .replacingOccurrences(of: "--", with: " ")
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: "…", with: " ")
            .replacingOccurrences(of: "...", with: " ")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        return separated.split(whereSeparator: \.isWhitespace).compactMap { raw in
            var t = String(raw.filter { $0.isLetter || $0.isNumber })
            if t.isEmpty { return nil }
            // The recognizer writes "2" where the script says "two".
            if let n = Int(t) { t = spellOut(n) }
            return aliases[t] ?? t
        }
    }

    private static func spellOut(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .spellOut
        let s = f.string(from: NSNumber(value: n)) ?? String(n)
        return String(s.filter { $0.isLetter || $0.isNumber })
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        if homophones.contains(where: { $0.contains(a) && $0.contains(b) }) { return 0.9 }
        let longest = max(a.count, b.count)
        guard min(a.count, b.count) >= 3, longest >= 4 else { return 0 }
        let d = editDistance(Array(a), Array(b))
        if d <= 1 { return 0.8 }
        if d <= 2, longest >= 7 { return 0.7 }
        return 0
    }

    private static func editDistance(_ a: [Swift.Character], _ b: [Swift.Character]) -> Int {
        if abs(a.count - b.count) > 2 { return 3 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    /// How many words two transcripts have in common, in the same order.
    static func sharedWords(_ a: [String], _ b: [String]) -> Int {
        var row = Array(repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = similarity(x, y) > 0 ? diagonal + 1 : max(above, row[j])
                diagonal = above
            }
        }
        return row[b.count]
    }

    public func match(_ transcript: String) -> Result {
        let said = Self.tokenize(transcript)
        let n = tokens.count, m = said.count
        guard n > 0, m > 0 else {
            var r = Result.empty
            r.spokeAnything = m > 0
            return r
        }

        // Order-preserving alignment. Unsaid words after the last match are
        // free, so a partly spoken line lines up with its beginning.
        enum Step { case match, joinExpected, joinSaid, skipExpected, skipSaid, start }
        var score = Array(repeating: Array(repeating: -Double.infinity, count: m + 1), count: n + 1)
        var step = Array(repeating: Array(repeating: Step.start, count: m + 1), count: n + 1)
        score[0][0] = 0
        for i in 0...n {
            for j in 0...m where i > 0 || j > 0 {
                var best = -Double.infinity
                var how = Step.start
                func consider(_ value: Double, _ s: Step) {
                    if value > best { best = value; how = s }
                }
                if i > 0, j > 0 {
                    let sim = Self.similarity(tokens[i - 1], said[j - 1])
                    if sim > 0 { consider(score[i - 1][j - 1] + sim, .match) }
                }
                // "to-morrow" against "to morrow", and the reverse.
                if i > 1, j > 0, tokens[i - 2] + tokens[i - 1] == said[j - 1] {
                    consider(score[i - 2][j - 1] + 2, .joinExpected)
                }
                if i > 0, j > 1, said[j - 2] + said[j - 1] == tokens[i - 1] {
                    consider(score[i - 1][j - 2] + 1, .joinSaid)
                }
                if i > 0 { consider(score[i - 1][j] - 0.15, .skipExpected) }
                if j > 0 { consider(score[i][j - 1] - 0.1, .skipSaid) }
                score[i][j] = best
                step[i][j] = how
            }
        }

        var i = (0...n).max { score[$0][m] < score[$1][m] } ?? 0
        var j = m
        var matched = Set<Int>()
        while i > 0 || j > 0 {
            switch step[i][j] {
            case .match: matched.insert(i - 1); i -= 1; j -= 1
            case .joinExpected: matched.insert(i - 1); matched.insert(i - 2); i -= 2; j -= 1
            case .joinSaid: matched.insert(i - 1); i -= 1; j -= 2
            case .skipExpected: i -= 1
            case .skipSaid: j -= 1
            case .start: i = 0; j = 0
            }
        }

        // A printed word counts once all of its tokens are heard.
        var heard = Set(matched.map { owner[$0] })
        for (t, w) in owner.enumerated() where !matched.contains(t) { heard.remove(w) }

        let tail = n >= 4 ? 2 : 1
        return Result(
            heard: heard,
            coverage: Double(matched.count) / Double(n),
            reachedEnd: matched.contains { $0 >= n - tail },
            spokeAnything: true)
    }

    /// `result` with these words heard as well.
    fileprivate func adding(_ words: Set<Int>, to result: Result) -> Result {
        guard !words.isSubset(of: result.heard) else { return result }
        var all = result
        all.heard.formUnion(words)
        let n = tokens.count, tail = n >= 4 ? 2 : 1
        all.coverage = max(result.coverage, Double(owner.filter(all.heard.contains).count) / Double(max(1, n)))
        all.reachedEnd = result.reachedEnd || owner.suffix(tail).contains(where: all.heard.contains)
        return all
    }

    // MARK: - Cutting in

    /// What the actor has said of this line while `cue` was still being
    /// spoken, or nil if they haven't started. The microphone may also pick up
    /// the cue itself, so only the opening words of this line count, and only
    /// where the cue doesn't contain them too.
    public func entrance(in transcript: String, over cue: String) -> String? {
        let words = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
        var said: [(token: String, word: Int)] = []
        for (i, word) in words.enumerated() { said += Self.tokenize(word).map { ($0, i) } }
        let cueTokens = Self.tokenize(cue)
        guard !tokens.isEmpty else { return nil }

        /// Length of the run of `list` from `at` that follows the line from `from`.
        func run(_ list: [String], _ at: Int, from: Int) -> Int {
            var n = 0
            while at + n < list.count, from + n < tokens.count,
                  Self.similarity(tokens[from + n], list[at + n]) >= 0.8 { n += 1 }
            return n
        }
        let heard = said.map(\.token)
        for from in 0..<min(2, tokens.count) {  // the first word is easily missed
            let inCue = cueTokens.indices.map { run(cueTokens, $0, from: from) }.max() ?? 0
            // Two words, or more if the cue has the same ones. A line of one
            // word has only that to go by.
            let needed = max(min(2, tokens.count), inCue + 1)
            guard from == 0 || tokens.count > 2 else { continue }
            for at in heard.indices where run(heard, at, from: from) >= needed {
                return words[said[at].word...].joined(separator: " ")
            }
        }
        return nil
    }

    /// `transcript` without the end of the cue, where the microphone caught it.
    public func removing(cue: String, from transcript: String) -> String {
        if let mine = entrance(in: transcript, over: cue) { return mine }
        let cueTokens = Set(Self.tokenize(cue))
        return transcript.split(whereSeparator: \.isWhitespace).drop { word in
            let t = Self.tokenize(String(word))
            return t.allSatisfy(cueTokens.contains) && t.first != tokens.first
        }.joined(separator: " ")
    }

    /// Whether `transcript` contains some of the cue: the partner's voice is
    /// reaching the microphone.
    public static func isEcho(_ transcript: String, of cue: String) -> Bool {
        let said = tokenize(transcript), cue = tokenize(cue)
        guard said.count > 1, cue.count > 1 else { return !said.isEmpty && said == cue }
        let pairs = Set(zip(cue, cue.dropFirst()).map { $0 + " " + $1 })
        return zip(said, said.dropFirst()).contains { pairs.contains($0 + " " + $1) }
    }

    /// How long the actor must be quiet before moving on, or nil to keep waiting.
    /// `threshold` is the share of words that must be heard.
    public func quietNeeded(_ r: Result, threshold: Double) -> TimeInterval? {
        if r.coverage >= threshold, r.reachedEnd { return r.coverage >= 0.999 ? 0.45 : 0.9 }
        if r.coverage >= threshold { return 2.5 }
        if r.reachedEnd, r.coverage >= threshold * 0.7 { return 3.0 }
        // "Ay." and "O!" are often misheard, so any sound will do.
        if tokens.count <= 2, r.spokeAnything { return 2.0 }
        return nil
    }
}

/// Follows a line as it is spoken. The recognizer changes its mind about words
/// it has already heard, so a word that was there for a moment stays.
public struct LineProgress {
    /// Shorter than this, a word was a wrong guess.
    static let settling: TimeInterval = 0.5

    public let matcher: LineMatcher
    private var since: [Int: TimeInterval] = [:]
    /// Words that would have gone out again after settling.
    public private(set) var rescued: Set<Int> = []

    public init(line: String) { matcher = LineMatcher(line: line) }

    /// `time` in seconds, from any starting point.
    public mutating func hear(_ transcript: String, at time: TimeInterval) -> LineMatcher.Result {
        let result = matcher.match(transcript)
        // A lone word in the middle of nothing may have matched by accident.
        let kept = Set(since.filter { word, start in
            time - start >= Self.settling && (word == 0 || since[word - 1] != nil || since[word + 1] != nil)
        }.keys)
        rescued.formUnion(kept.subtracting(result.heard))
        let all = matcher.adding(kept, to: result)
        since = Dictionary(uniqueKeysWithValues: all.heard.map { ($0, since[$0] ?? time) })
        return all
    }
}

/// The speech recognizer often restarts its transcript after a pause. This
/// keeps the earlier part so the line is still matched as a whole.
public struct TranscriptAccumulator {
    private var committed: [String] = []
    private var current = ""
    /// The recognizer said that what comes next is a new utterance.
    private var hasEnded = false

    public init() {}

    public var text: String {
        (committed + [current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// `ends` when the recognizer marks this as the end of an utterance.
    public mutating func update(_ partial: String, ends: Bool = false) {
        if partial.isEmpty { return }
        if partial != current {
            let old = LineMatcher.tokenize(current), new = LineMatcher.tokenize(partial)
            if hasEnded || Self.isRestart(new, after: old) { commit() }
            // It was no restart after all if the earlier words come back. Not
            // for a few words, which the actor may well say twice.
            if let last = committed.last.map(LineMatcher.tokenize), last.count >= 4, new.starts(with: last) {
                committed.removeLast()
            }
            current = partial
            hasEnded = false
        }
        if ends { hasEnded = true }
    }

    /// For a recognizer that never restarts by itself: `text` is all it heard
    /// since the last `commit`.
    public mutating func replace(_ text: String) { current = text }

    /// Whether `new` can't be `old` with some words added or heard better.
    private static func isRestart(_ new: [String], after old: [String]) -> Bool {
        if old.count >= 3, new.count * 2 < old.count { return true }
        return LineMatcher.sharedWords(old, new) * 2 < min(old.count, new.count)
    }

    /// Call when one recognition request ends and another begins.
    public mutating func commit() {
        if !current.isEmpty { committed.append(current) }
        current = ""
        hasEnded = false
    }

    public mutating func reset() { self = TranscriptAccumulator() }
}
