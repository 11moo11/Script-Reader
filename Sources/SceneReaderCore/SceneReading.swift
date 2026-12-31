import Foundation

/// How a language model is asked what everyone in a scene feels, line by
/// line, and how its answers are understood.
public enum SceneReading {
    /// Lines asked about at once. More and the answers grow alike.
    static let batch = 10
    /// Lines before those, so that the model knows what is being answered.
    static let before = 8
    /// What fits in the model's memory next to the question.
    static let longest = 18_000

    public static let summarizer = "You are a theatre director preparing a rehearsal. Be brief and concrete."

    public static let director = """
    You are a theatre director. For each numbered line, write how the character feels as they say it, given what was just said or done to them. Use 2 to 5 words, naming feelings an actor can play, and how strong they are. Let the feelings change from line to line as the scene changes. Everyday lines get everyday feelings. Never repeat the line.

    Examples of good answers:
    warm, quietly amused
    furious, close to shouting
    puzzled, a little worried
    frightened, urgent
    numb, exhausted
    matter-of-fact
    stunned, refusing to believe it
    """

    /// Asks what happens in the scene.
    public static func summaryQuestion(for scene: ScriptScene) -> String {
        var text = scene.elements.map(line).joined(separator: "\n")
        if text.count > longest {
            // How it begins and how it ends say the most.
            text = text.prefix(longest / 2) + "\n[...]\n" + text.suffix(longest / 2)
        }
        return """
        Read this scene from a play.

        \(text)

        In at most 90 words: what happens from beginning to end, who the characters are to each other, and what each one wants.
        """
    }

    public struct Question: Equatable {
        public let text: String
        /// The lines it asks about, by element id.
        public let ids: [Int]
    }

    /// The scene in short pieces, each with what comes right before it.
    public static func questions(for scene: ScriptScene, summary: String) -> [Question] {
        let elements = scene.elements
        return stride(from: 0, to: elements.count, by: batch).compactMap { start in
            let now = elements[start..<min(elements.count, start + batch)]
            let ids = now.filter { $0.kind == .dialogue }.map(\.id)
            guard !ids.isEmpty else { return nil }
            let earlier = elements[max(0, start - before)..<start].map(line).joined(separator: "\n")
            let lines = now.map { $0.kind == .dialogue ? "\($0.id). \(line($0))" : line($0) }.joined(separator: "\n")
            return Question(text: """
            The scene: \(summary)

            Just before:
            \(earlier.isEmpty ? "The scene begins." : earlier)

            The lines:
            \(lines)

            Write "number: feelings" for each numbered line, and nothing else.
            """, ids: ids)
        }
    }

    private static func line(_ element: ScriptElement) -> String {
        element.kind == .dialogue ? "\((element.speaker ?? "").uppercased()): \(element.text)" : "[\(element.text)]"
    }

    /// The feelings in an answer, by line. Now and then the model repeats a
    /// line and puts the feelings below it, or writes something else entirely.
    public static func feelings(in answer: String, for question: Question) -> [Int: String] {
        var result: [Int: String] = [:]
        var open: Int?
        for row in answer.split(whereSeparator: \.isNewline) {
            var text = row.trimmingCharacters(in: .whitespaces)
            let digits = text.prefix { $0.isNumber }
            if !digits.isEmpty {
                guard let id = Int(digits), question.ids.contains(id) else { open = nil; continue }
                open = id
                text = text.dropFirst(digits.count).trimmingCharacters(in: CharacterSet(charactersIn: " .:)-"))
            }
            guard let id = open, result[id] == nil, let feeling = feeling(text) else { continue }
            result[id] = feeling
        }
        return result
    }

    /// A few plain words, or nil. The strongest feeling comes first in an
    /// answer, but last in a note, where the last one counts.
    private static func feeling(_ text: String) -> String? {
        let text = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .*\"“”"))
        let words = text.split(separator: " ")
        guard (1...8).contains(words.count),
              text.allSatisfy({ $0.isLetter || " ,-'’".contains($0) }) else { return nil }
        var parts: [String] = []
        for part in text.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
        where !part.isEmpty && !parts.contains(part) { parts.append(part) }
        return parts.isEmpty ? nil : parts.reversed().joined(separator: ", ")
    }
}
