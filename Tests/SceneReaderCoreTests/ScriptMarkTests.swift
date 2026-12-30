import XCTest
@testable import SceneReaderCore

final class ScriptMarkTests: XCTestCase {

    private let scene = ScriptParser.parse("""
    FATHER: The train leaves at six.
    PAVEL: You can't go.
    FATHER: (sharply) Enough.
    PAVEL: Yes.
    MOTHER: Come and eat.
    PAVEL: Yes.
    FATHER: I will miss this table.
    """).scenes[0]

    private func notes(_ marks: [ScriptMark], reactions: Bool = true) -> [String?] {
        let notes = Delivery.notes(for: scene, marks: marks, reactions: reactions)
        return scene.elements.map { notes[$0.id] }
    }

    func testOthersKnowHowACharacterIs() {
        let mark = ScriptMark(at: scene.elements[0], about: "Father", text: "resigned")
        let answer = "responding to Father's mood (resigned)"
        XCTAssertEqual(notes([mark]), ["resigned", answer, "resigned, sharply", answer, nil, nil, "resigned, still sharply"])
        // Ming would take the other person's feeling for the speaker's.
        XCTAssertEqual(notes([mark], reactions: false),
                       ["resigned", nil, "resigned, sharply", nil, nil, nil, "resigned, still sharply"])
    }

    func testOneLineOnlyAndLaterNotes() {
        XCTAssertEqual(notes([ScriptMark(at: scene.elements[1], about: "Father", text: "resigned", lasts: false)])[...2],
                       [nil, "responding to Father's mood (resigned)", "sharply"])
        let changed = notes([ScriptMark(at: scene.elements[0], about: "Father", text: "resigned"),
                             ScriptMark(at: scene.elements[6], about: "Father", text: "at peace")])
        XCTAssertEqual(changed[0], "resigned")
        XCTAssertEqual(changed[6], "at peace")
    }

    func testPrivateNotesDirectNobody() {
        XCTAssertEqual(notes([ScriptMark(at: scene.elements[0], text: "Father is resigned")]), notes([]))
    }

    func testMarksFindTheirLineAgain() throws {
        // The second "Yes." stays the second, also when the lines have moved.
        let mark = ScriptMark(at: scene.elements[5], text: "softer")
        XCTAssertEqual(Array(ScriptMark.placed([mark], in: scene).keys), [scene.elements[5].id])
        let moved = ScriptScene(id: 0, title: "", elements: Array(ScriptParser.parse("""
        ANN: Hello.
        PAVEL: No.
        ANN: Well?
        PAVEL: Yes.
        ANN: Good.
        PAVEL: Enough.
        ANN: Really?
        """).scenes[0].elements))
        XCTAssertEqual(Array(ScriptMark.placed([mark], in: moved).keys), [moved.elements[3].id])
        let saved = try JSONDecoder().decode(ScriptMark.self, from: JSONEncoder().encode(mark))
        XCTAssertEqual(saved, mark)
    }

    func testSubject() {
        func subject(_ text: String) -> [String]? {
            ScriptMark.subject(of: text, among: ["Vera", "Aunt Vera", "Father"]).map { [$0.name, $0.note] }
        }
        XCTAssertEqual(subject("father is resigned"), ["Father", "resigned"])
        XCTAssertEqual(subject("Aunt Vera seems close to tears"), ["Aunt Vera", "close to tears"])
        XCTAssertEqual(subject("Father's angry"), ["Father", "angry"])
        XCTAssertNil(subject("Father's coat"))
        XCTAssertNil(subject("Breathe here"))
    }
}
