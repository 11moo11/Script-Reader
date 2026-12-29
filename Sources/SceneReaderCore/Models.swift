import Foundation

/// One visual line of text as it came out of the PDF.
public struct SourceLine: Equatable {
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
}

public struct ScriptScene: Identifiable, Equatable {
    public let id: Int
    public let title: String
    public var elements: [ScriptElement]

    public var speakers: Set<String> { Set(elements.compactMap(\.speaker)) }
    public func lineCount(for name: String) -> Int {
        elements.filter { $0.speaker == name }.count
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
