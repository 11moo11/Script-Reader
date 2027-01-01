import XCTest
@testable import SceneReaderCore

final class SplitTests: XCTestCase {
    private typealias Piece = Correction.Piece

    private let script = ScriptParser.parse("""
    ANN: Hello there.
    BOB: One for you. (He sits down.) Two for me. Three for all.
    ANN: Well.
    BOB: Fine.
    CAT: Nobody asked.
    ANN: Quite.
    CAT: Two for me.
    """)

    private var split: Correction {
        Correction(of: script.scenes[0].elements[1], pieces: [
            Piece(speaker: "Bob", text: "One for you."),
            Piece(speaker: "Cat", text: "(He sits down.) Two for me."),
            Piece(speaker: "Dora", text: "Three for all.")])
    }

    func testSplitsALine() throws {
        let fixed = Correction.apply([split], to: script)
        let lines = fixed.scenes[0].elements
        XCTAssertEqual(lines.map(\.speaker), ["Ann", "Bob", "Cat", "Dora", "Ann", "Bob", "Cat", "Ann", "Cat"])
        XCTAssertEqual(lines[2].spoken, "Two for me.")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
        XCTAssertEqual(lines[1...3].map(\.line), [1, 1, 1])
        XCTAssertEqual(lines[1].id, 1)
        // Someone new joins the cast.
        XCTAssertEqual(fixed.characters.first { $0.name == "Dora" }?.lineCount, 1)
        XCTAssertEqual(fixed.characters.first { $0.name == "Cat" }?.lineCount, 3)
        XCTAssertEqual(fixed.charactersByName.map(\.name), ["Ann", "Bob", "Cat", "Dora"])
        XCTAssertEqual(try JSONDecoder().decode([Correction].self, from: JSONEncoder().encode([split])), [split])
    }

    func testOpensCorrectionsSavedBefore() throws {
        let saved = #"[{"line":2,"key":"Ann|well","speaker":"Bob","text":"Well, well."}]"#
        let old = try JSONDecoder().decode([Correction].self, from: Data(saved.utf8))
        XCTAssertEqual(old[0].pieces, [Piece(speaker: "Bob", text: "Well, well.")])
        XCTAssertEqual(Correction.apply(old, to: script).scenes[0].elements[2].speaker, "Bob")
    }

    func testMarksStayWithTheirPiece() {
        let scene = Correction.apply([split], to: script).scenes[0]
        let piece = scene.elements[2], later = scene.elements[8]
        XCTAssertEqual(ScriptMark.key(piece), ScriptMark.key(later))
        let marks = [ScriptMark(at: piece, text: "a"), ScriptMark(at: later, text: "b")]
        let placed = ScriptMark.placed(marks, in: scene)
        XCTAssertEqual(placed[piece.id]?.map(\.text), ["a"])
        XCTAssertEqual(placed[later.id]?.map(\.text), ["b"])
        // A scene that ends with a piece doesn't claim the marks of others.
        var short = scene
        short.elements = Array(scene.elements[...3])
        XCTAssertEqual(ScriptMark.placed([ScriptMark(at: short.elements[3], text: "c")], in: short).count, 1)
    }

    func testWordsKeepDirectionsWhole() {
        XCTAssertEqual(Correction.words(of: "One (He sits down.) two."), ["One", "(He sits down.)", "two."])
        XCTAssertEqual(Correction.words(of: "One (two three"), ["One", "(two", "three"])
    }

    func testMatchesPieces() {
        let whole = [Piece(speaker: "Bob", text: "a b c d e")]
        let two = [Piece(speaker: "Bob", text: "a b"), Piece(speaker: "Cat", text: "c d e")]
        let three = [Piece(speaker: "Bob", text: "a"), Piece(speaker: "Cat", text: "b c"), Piece(speaker: "Ann", text: "d e")]
        XCTAssertEqual(Correction.matches(of: two, in: whole), [0, 0])
        XCTAssertEqual(Correction.matches(of: two, in: three), [0, 1])
        XCTAssertEqual(Correction.matches(of: three, in: two), [0, 0, 1])
    }

    func testJustMyLines() {
        let scene = script.scenes[0]
        XCTAssertEqual(scene.myLines(as: "Bob", replies: false), [0, 1, 2, 3])
        XCTAssertEqual(scene.myLines(as: "Bob", replies: true), [0, 1, 2, 3, 4])
        XCTAssertEqual(scene.ending(for: "Bob").words, "End of your part in")
        XCTAssertEqual(scene.ending(for: "Cat").words, "End of")
        XCTAssertEqual(scene.myLines(as: "Nobody", replies: true), [])
        XCTAssertTrue(scene.hasLines(between: 1, and: 3))
        XCTAssertFalse(scene.hasLines(between: 1, and: 2))
    }
}
