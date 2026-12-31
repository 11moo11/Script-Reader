import XCTest
@testable import SceneReaderCore

final class SceneReadingTests: XCTestCase {
    private let scene = ScriptParser.parse("""
    ANN: Where were you?
    BOB: (coldly) Out.
    ANN: All night?
    BOB: I lost my job.
    """).scenes[0]
    private var ids: [Int] { scene.elements.filter { $0.kind == .dialogue }.map(\.id) }

    func testQuestionsCoverEveryLineOnce() {
        let long = ScriptParser.parse((0..<24).map { "\($0 % 2 == 0 ? "ANN" : "BOB"): Line \($0)." }.joined(separator: "\n")).scenes[0]
        let questions = SceneReading.questions(for: long, summary: "They talk.")
        XCTAssertEqual(questions.flatMap(\.ids), long.elements.filter { $0.kind == .dialogue }.map(\.id))
        XCTAssertGreaterThan(questions.count, 2)
        XCTAssertTrue(questions[1].text.contains("They talk."))
        XCTAssertTrue(questions[0].text.contains("The scene begins."))
    }

    func testAnswersAreUnderstood() {
        let question = SceneReading.Question(text: "", ids: [4, 5, 6, 7, 8])
        let found = SceneReading.feelings(in: """
        4. relieved, playful
        5: FATHER: What should I have told him? Some say it is the last order.
        frustrated, desperate
        6. **resigned, resigned**
        7. I'm sorry, but I can't help with a request about this subject at all.
        99. happy
        joyful
        """, for: question)
        // The strongest comes last, where notes expect it.
        XCTAssertEqual(found, [4: "playful, relieved", 5: "desperate, frustrated", 6: "resigned"])
    }

    func testReadingsFillInWhatTheScriptLeavesOpen() {
        let readings = Dictionary(uniqueKeysWithValues: zip(ids, ["worried", "tired", "suspicious", "ashamed"]))
        let notes = Delivery.notes(for: scene, readings: readings)
        XCTAssertEqual(ids.map { notes[$0] }, ["worried", "coldly", "suspicious", "ashamed"])
        // What I said about a character holds.
        let mark = ScriptMark(at: scene.elements.first { $0.id == ids[0] }!, about: scene.elements.last!.speaker, text: "furious")
        XCTAssertEqual(Delivery.notes(for: scene, marks: [mark], readings: readings)[ids[3]], "furious, still coldly")
        // An exclamation mark doesn't argue with a quiet reading.
        let shout = ScriptParser.parse("ANN: Get out!\nBOB: Not yet!\nANN: Why?").scenes[0], lines = shout.elements.map(\.id)
        XCTAssertEqual(Delivery.notes(for: shout, readings: [lines[0]: "quietly resigned", lines[1]: "furious"]),
                       [lines[0]: "quietly resigned", lines[1]: "furious, raising the voice"])
        // And they are not asked of me.
        XCTAssertNil(Delivery.notes(for: scene, readings: readings, guesses: false)[ids[0]])
    }
}
