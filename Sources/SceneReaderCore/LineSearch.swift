import Foundation

/// Finds what is said, however it is capitalised or punctuated.
public struct LineSearch: Equatable, Sendable {
    private let wanted: [Swift.Character]

    public init(_ query: String) {
        wanted = Self.plain(query).map(\.0)
    }

    public var isEmpty: Bool { wanted.isEmpty }

    /// Where the words are in a text.
    public func ranges(in text: String) -> [Range<String.Index>] {
        guard !isEmpty else { return [] }
        let plain = Self.plain(text)
        var found: [Range<String.Index>] = [], i = 0
        while i + wanted.count <= plain.count {
            if (0..<wanted.count).allSatisfy({ plain[i + $0].0 == wanted[$0] }) {
                found.append(plain[i].1..<text.index(after: plain[i + wanted.count - 1].1))
                i += wanted.count
            } else {
                i += 1
            }
        }
        return found
    }

    /// The lines of a play that match, in order.
    public func lines(in script: Script) -> [(scene: Int, line: Int)] {
        guard !isEmpty else { return [] }
        return script.scenes.enumerated().flatMap { i, scene in
            scene.elements.filter { !ranges(in: $0.text).isEmpty }.map { (i, $0.id) }
        }
    }

    /// Lowercase letters and digits, with single spaces between words, and
    /// where each one came from. "Don't" is one word, "wait—no" is two.
    private static func plain(_ text: String) -> [(Swift.Character, String.Index)] {
        var result: [(Swift.Character, String.Index)] = []
        var gap: String.Index?
        for i in text.indices {
            let c = text[i]
            if c.isLetter || c.isNumber {
                if let space = gap, !result.isEmpty { result.append((" ", space)) }
                gap = nil
                for simple in String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) {
                    result.append((simple, i))
                }
            } else if !"'’‘".contains(c) {
                gap = gap ?? i
            }
        }
        return result
    }
}
