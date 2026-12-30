import XCTest
@testable import SceneReaderCore

final class DeliveryTests: XCTestCase {

    private func notes(_ text: String) -> [String?] {
        let scene = ScriptParser.parse(text).scenes[0]
        let notes = Delivery.notes(for: scene)
        return scene.elements.filter { $0.kind == .dialogue }.map { notes[$0.id] }
    }

    func testDirectionsBecomeNotes() {
        let found = notes("""
        FATHER: (near weeping with hurt anger) You will do as I say.
        PAVEL: (walking to her) I am going out.
        FATHER: Then go.
        PAVEL: (She turns to the angry crowd.) Goodbye.
        """)
        XCTAssertEqual(found, ["near weeping with hurt anger", nil, "still near weeping with hurt anger", nil])
    }

    func testPunctuationHints() {
        XCTAssertEqual(notes("ANN: Get out! Get out!\nBOB: I thought . . .\nANN: (NORA turns, frightened) Fine."),
                       ["raising the voice", nil, nil])
    }

    func testMoodFades() {
        let talk = (0..<4).map { "BOB: Line \($0).\nANN: Reply \($0)." }.joined(separator: "\n")
        let found = notes("ANN: (angrily) No.\n" + talk)
        XCTAssertEqual(found[2], "still angrily")
        XCTAssertNil(found.last!)
    }

    func testEmotions() {
        XCTAssertEqual(Emotion.named(in: "ashamed, but angry"), .angry)
        XCTAssertEqual(Emotion.named(in: "pulling away, frightened"), .afraid)
        XCTAssertEqual(Emotion.named(in: "wearily"), .sad)
        XCTAssertEqual(Emotion.named(in: "smiling encouragingly"), .happy)
        XCTAssertNil(Emotion.named(in: "walking to the edge of the stage"))
    }
}
