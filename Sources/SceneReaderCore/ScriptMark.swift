import Foundation

/// Something I wrote in the margin of the script.
public struct ScriptMark: Codable, Equatable, Identifiable {
    public var id = UUID()
    /// The line it is next to. A script may be read a little differently after
    /// an update, so the words are kept too.
    public private(set) var line: Int
    public private(set) var key: String
    /// Whom it directs, or nil if it is only for me.
    public var about: String?
    /// Empty for a line that is only highlighted.
    public var text: String
    /// Whether it holds from here to the end of the scene, or for this line.
    public var lasts: Bool

    public init(at element: ScriptElement, about: String? = nil, text: String = "", lasts: Bool = true) {
        line = element.id
        key = Self.key(element)
        self.about = about
        self.text = text
        self.lasts = lasts
    }

    public static func key(_ element: ScriptElement) -> String { loosened("\(element.speaker ?? "")|\(element.spoken)") }

    /// Only the letters and digits of what is said, so that a line is still
    /// itself after its spaces and dashes change. Older keys had it all.
    public static func loosened(_ key: String) -> String {
        guard let bar = key.firstIndex(of: "|") else { return key }
        return key[...bar] + key[bar...].lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public mutating func loosenKey() { key = Self.loosened(key) }

    /// Stays with a line whose words have changed.
    public mutating func move(to element: ScriptElement) {
        line = element.id
        key = Self.key(element)
    }

    /// The marks in a scene, by the id of the line they are next to now.
    public static func placed(_ marks: [ScriptMark], in scene: ScriptScene) -> [Int: [ScriptMark]] {
        guard !marks.isEmpty, let first = scene.elements.first?.line, let last = scene.elements.last?.line, first <= last else { return [:] }
        var lines: [String: [Int]] = [:]
        for element in scene.elements { lines[key(element), default: []].append(element.id) }
        var result: [Int: [ScriptMark]] = [:]
        for mark in marks {
            // Pieces of one line are equally near, so the very one goes first.
            let near = ScriptElement.line(of: mark.line)
            func distance(_ id: Int) -> (Int, Int) { (abs(ScriptElement.line(of: id) - near), abs(id - mark.line)) }
            guard let line = lines[mark.key]?.min(by: { distance($0) < distance($1) }) else { continue }
            // "Yes." in another scene is not the "Yes." that was marked.
            guard distance(line).0 <= 40 || (first...last).contains(near) else { continue }
            result[line, default: []].append(mark)
        }
        return result
    }

    /// The same, where characters may go by other names: "Josef is resigned".
    public static func subject(of text: String, among names: [String], called others: [String: [String]]) -> (name: String, note: String)? {
        var owner: [String: String] = [:]
        for name in names { for other in others[name] ?? [] { owner[other] = name } }
        for name in names { owner[name] = name }
        return subject(of: text, among: Array(owner.keys)).map { (owner[$0.name]!, $0.note) }
    }

    /// Splits "Father is resigned" into whom it is about and what to play.
    public static func subject(of text: String, among names: [String]) -> (name: String, note: String)? {
        for name in names.sorted(by: { $0.count > $1.count }) {
            for link in [" is ", " seems ", " feels ", " sounds ", " looks ", "'s ", "’s ", ": "] {
                let start = name + link
                if text.lowercased().hasPrefix(start.lowercased()) {
                    let note = text.dropFirst(start.count).trimmingCharacters(in: .whitespaces)
                    // "Father's coat" is about a coat.
                    if note.isEmpty || (link.hasSuffix("s ") && link.count == 3 && !Emotion.describesVoice(note)) { continue }
                    return (name, note)
                }
            }
        }
        return nil
    }
}
