import Foundation

/// Corrects the text stored in a scanned PDF with a second reading of the page.
///
/// Both readings make mistakes, but different ones. The stored text wins
/// unless it isn't a real word and the second reading is.
public struct ScanRepair {
    private let isWord: (String) -> Bool
    /// Names and other words the script keeps using, which no dictionary has.
    private let familiar: Set<String>

    private static let lostApostrophe = Pattern(#"^(\p{L}+)[ftr](t|s|m|d|ll|re|ve)$"#)

    public init(document: [SourceLine], isWord: @escaping (String) -> Bool) {
        self.isWord = isWord
        var counts: [String: Int] = [:]
        for line in document {
            for token in Self.tokens(line.text) {
                for part in Self.parts(token) { counts[part.lowercased(), default: 0] += 1 }
            }
        }
        // The same slip can recur, so "canft" is not a name however often it
        // appears: with an apostrophe in place of the f, it is a word.
        func isContraction(_ word: String) -> Bool {
            guard let g = Self.lostApostrophe.groups(word) else { return false }
            return isWord(g[1] + "'" + g[2]) || isWord(g[1].capitalized + "'" + g[2])
        }
        familiar = Set(counts.filter {
            $0.value >= 3 && $0.key.allSatisfy(\.isLetter) && $0.key.count > 2 && !isContraction($0.key)
        }.keys)
    }

    /// Whether a page has anything worth a second look.
    public func isDoubtful(_ lines: [SourceLine]) -> Bool {
        lines.contains { Self.tokens($0.text).contains { !isGood($0) } }
    }

    public func repair(_ lines: [SourceLine], with reading: [String]) -> [SourceLine] {
        var old: [(line: Int, text: String)] = []
        for (i, line) in lines.enumerated() { old += Self.tokens(line.text).map { (i, $0) } }
        let new = reading.flatMap { Self.tokens(Self.plain($0)) }
        var result = old.map { Optional($0.text) }

        var i = 0, j = 0
        for (a, b) in Self.matches(old.map { Self.key($0.text) }, new.map(Self.key)) + [(old.count, new.count)] {
            fix(old, i..<a, new, j..<b, &result)
            if a < old.count {
                // "done-" is a broken word, but "done--" is a dash.
                let text = old[a].text
                if !isGood(text), isGood(new[b]), Self.balance([text]) == Self.balance([new[b]]) {
                    result[a] = new[b]
                } else if text.hasSuffix("-"), !text.hasSuffix("--"), new[b].hasSuffix("--") || new[b].hasSuffix("—") {
                    result[a] = text + "-"
                }
            }
            (i, j) = (a + 1, b + 1)
        }

        // The other half of a dash read as "- -".
        for x in old.indices.dropFirst() where old[x].text == "-" && !old[x - 1].text.hasSuffix("--") {
            if result[x - 1]?.hasSuffix("--") == true { result[x] = nil }
        }

        var fixed = lines
        let changed = Set(old.indices.filter { result[$0] != old[$0].text }.map { old[$0].line })
        for n in changed {
            fixed[n].text = old.indices.filter { old[$0].line == n }.compactMap { result[$0] }.joined(separator: " ")
        }
        return fixed
    }

    // MARK: - Choosing

    private func fix(_ old: [(line: Int, text: String)], _ a: Range<Int>, _ new: [String], _ b: Range<Int>,
                     _ result: inout [String?]) {
        // Loose dots and dashes would throw off the pairing.
        let spare = Array(b).filter { Self.key(new[$0]) != "" }
        if spare.count < b.count {
            fix(old, a, spare.map { new[$0] }, 0..<spare.count, &result)
            return
        }
        let words = Array(a).filter { Self.key(old[$0].text) != "" }
        if let first = words.first, let last = words.last, last - first + 1 < a.count {
            fix(old, first..<(last + 1), new, b, &result)
            return
        }
        guard !a.isEmpty, a.count <= 6, b.count <= 6 else { return }
        if a.count == b.count, a.count > 1 {
            for (x, y) in zip(a, b) { fix(old, x..<(x + 1), new, y..<(y + 1), &result) }
            return
        }
        let before = old[a].map(\.text)
        guard before.contains(where: { !isGood($0) }) else { return }
        // Specks: "_7", "^".
        if b.isEmpty {
            for x in a where !old[x].text.contains(where: \.isLetter) && !isGood(old[x].text) { result[x] = nil }
            return
        }
        var after = Array(new[b])
        guard after.allSatisfy({ isGood($0) && Self.key($0) != "" }) else { return }
        // Numbered names have their own repair, which knows the whole group.
        for word in after.map(Self.core) where word.allSatisfy({ "IVX".contains($0) }) {
            if word.count > 1 || !before.contains(where: { $0.contains(where: { "^|1l".contains($0) }) }) { return }
        }
        let was = before.map(Self.key).joined(), now = after.map(Self.key).joined()
        guard Self.distance(was, now) <= max(1, max(was.count, now.count) / 2) else { return }
        // A stray bracket could turn a speech into a stage direction.
        if Self.balance(before) != Self.balance(after) {
            after = after.map { $0.filter { !"()[]".contains($0) } }
            guard Self.balance(before) == 0 else { return }
        }
        result[a.lowerBound] = after.joined(separator: " ")
        for x in a.dropFirst() { result[x] = nil }
    }

    private static let endings: Set<String> = ["t", "s", "m", "d", "ll", "re", "ve", "em", "am", "clock", "er", "all"]

    func isGood(_ token: String) -> Bool {
        Self.parts(token).allSatisfy { part in
            if part.allSatisfy(\.isNumber) { return true }
            // Ordinals and decades: "14th", "1940s".
            if part.first!.isNumber { return ["st", "nd", "rd", "th", "s"].contains(String(part.drop(while: \.isNumber))) }
            guard part.allSatisfy({ $0.isLetter || $0 == "'" }) else { return false }
            let pieces = part.split(separator: "'", omittingEmptySubsequences: false).map { $0.lowercased() }
            if pieces.count == 2, !pieces[0].isEmpty, !Self.endings.contains(pieces[1]) { return false }
            // Spell checkers let capitals through unread, so "RABBT" is
            // looked up in lower case and "RajaTs" is never a word.
            let known = { (w: String) -> Bool in
                if familiar.contains(w.lowercased()) || isWord(w.lowercased()) { return true }
                return !w.dropFirst().contains(where: \.isUppercase) && isWord(w)
            }
            return known(part) || (pieces.count == 2 && pieces[1] == "s" && known(pieces[0]))
        }
    }

    // MARK: - Text

    private static func tokens(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map(String.init) }

    private static func plain(_ s: String) -> String {
        var s = s
        for (a, b) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("•", "."), ("…", "...")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s
    }

    private static func core(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"()[]-–—"))
    }

    /// The words in a token, without the punctuation around and between them.
    private static func parts(_ s: String) -> [String] {
        s.replacingOccurrences(of: "’", with: "'")
            .split { ".,;:!?\"()[]-–—…/*$&%“”".contains($0) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    private static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    private static func balance(_ words: [String]) -> Int {
        words.joined().reduce(0) { $0 + ("([".contains($1) ? 1 : ")]".contains($1) ? -1 : 0) }
    }

    /// Longest run of words the readings agree on, as pairs of indices.
    private static func matches(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        let width = b.count + 1
        var best = [Int32](repeating: 0, count: (a.count + 1) * width)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                best[i * width + j] = a[i] == b[j] && !a[i].isEmpty
                    ? best[(i + 1) * width + j + 1] + 1
                    : max(best[(i + 1) * width + j], best[i * width + j + 1])
            }
        }
        var pairs: [(Int, Int)] = [], i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j], !a[i].isEmpty { pairs.append((i, j)); i += 1; j += 1 }
            else if best[(i + 1) * width + j] >= best[i * width + j + 1] { i += 1 } else { j += 1 }
        }
        return pairs
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let b = Array(b)
        var row = Array(0...b.count)
        for (i, c) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (c == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
