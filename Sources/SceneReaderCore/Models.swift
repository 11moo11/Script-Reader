import Foundation

/// One visual line of text as it came out of the PDF.
public struct SourceLine: Equatable, Codable {
    public var text: String
    public var page: Int
    public var isItalic: Bool

    public init(_ text: String, page: Int = 0, isItalic: Bool = false) {
        self.text = text
        self.page = page
        self.isItalic = isItalic
    }
}

public enum Gender: String, Codable, CaseIterable {
    case female, male, unknown
}

public struct ScriptElement: Identifiable, Equatable {
    public enum Kind: Equatable { case dialogue, direction }

    public let id: Int
    public let kind: Kind
    public let speaker: String?
    /// Everything as printed, including inline stage directions.
    public let text: String
    /// What an actor actually says (inline stage directions removed).
    public let spoken: String

    /// When a line is split, its pieces after the first get numbers that no
    /// line has, from which the line's own can be told.
    private static let pieceUnit = 1_000_000
    static func id(ofPiece piece: Int, of line: Int) -> Int { piece * pieceUnit + line }
    /// The number of the whole line in the script as read.
    public static func line(of id: Int) -> Int { id % pieceUnit }
    public var line: Int { Self.line(of: id) }
}

public struct ScriptScene: Identifiable, Equatable {
    public let id: Int
    public let title: String
    public var elements: [ScriptElement]
    /// Index of the PDF page it starts on.
    public var page: Int?

    public init(id: Int, title: String, elements: [ScriptElement], page: Int? = nil) {
        self.id = id
        self.title = title
        self.elements = elements
        self.page = page
    }

    public var speakers: Set<String> { Set(elements.compactMap(\.speaker)) }
    /// Speakers in the order they are first heard.
    public var speakersInOrder: [String] {
        var seen = Set<String>()
        return elements.compactMap(\.speaker).filter { seen.insert($0).inserted }
    }
    public func lineCount(for name: String) -> Int {
        elements.filter { $0.speaker == name }.count
    }

    /// Where in `elements` my lines are, each with the line before it and,
    /// with `replies`, the one after it.
    public func myLines(as me: String, replies: Bool) -> [Int] {
        let lines = elements.indices.filter { elements[$0].kind == .dialogue }
        var keep = Set<Int>()
        for (at, i) in lines.enumerated() where elements[i].speaker == me {
            keep.formUnion(lines[max(0, at - 1)...min(lines.count - 1, replies ? at + 1 : at)])
        }
        return keep.sorted()
    }

    /// Whether anyone speaks between two places in `elements`.
    public func hasLines(between first: Int, and second: Int) -> Bool {
        first + 1 < second && elements[(first + 1)..<second].contains { $0.kind == .dialogue }
    }

    /// What to say after the last of my lines: the scene may go on without me.
    public func ending(for me: String) -> (words: String, title: String) {
        let last = myLines(as: me, replies: true).last
        let goesOn = last.map { hasLines(between: $0, and: elements.count) } ?? false
        return (goesOn ? "End of your part in" : "End of", title)
    }
}

public struct Character: Identifiable, Equatable {
    public var id: String { name }
    public let name: String
    public let about: String
    public let gender: Gender
    public let lineCount: Int
}

public struct Script: Equatable {
    public var scenes: [ScriptScene]
    public var characters: [Character]
}

extension Script {
    /// From A to Z, for menus. "Child 2" comes before "Child 10".
    public var charactersByName: [Character] {
        characters.sorted { $0.name.compare($1.name, options: [.caseInsensitive, .numeric]) == .orderedAscending }
    }
}
