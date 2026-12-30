import XCTest
@testable import SceneReaderCore

final class CorrectionTests: XCTestCase {

    func testTidiesDashesAndSpaces() {
        for (from, to) in [
            ("Pavel, Irca--Irena", "Pavel, Irca—Irena"),
            ("Think- -wait", "Think- -wait"),
            ("them --in the barracks", "them—in the barracks"),
            ("My name — is Raja", "My name — is Raja"),
            ("no -- wait", "no — wait"),
            ("together —this war", "together—this war"),
            ("one-- --two---three", "one—two—three"),
            ("Better than hiding !", "Better than hiding!"),
            ("find  forms , paper", "find forms, paper"),
            ("( angry. ) Jews . . . well-known", "(angry.) Jews . . . well-known"),
            ("Raja--", "Raja—"),
        ] { XCTAssertEqual(ScriptParser.tidy(from), to) }
        let line = ScriptParser.parse("ANN: Raja--wait--  (She stops. ) you - -are only afraid !\nBOB: No.\nANN: Well.\nBOB: Fine.").scenes[0].elements[0]
        XCTAssertFalse(line.text.contains("--"))
        XCTAssertEqual(line.spoken, "Raja—wait— you—are only afraid!")
        XCTAssertEqual(LineMatcher(line: line.spoken).match("raja wait you are only afraid").coverage, 1)
    }

    private let script = ScriptParser.parse("""
    ANN: Hello there.
    BOB: Yes.
    ANN: Sit d own.
    BOB: Yes.
    ANN: Tea?
    BOB: Please.
    """)

    func testCorrectsALine() throws {
        let lines = script.scenes[0].elements
        let fixes = [Correction(of: lines[2], speaker: "Ann", text: "(kindly) Sit down."),
                     Correction(of: lines[3], speaker: "Ann", text: "Yes, do.")]
        let fixed = Correction.apply(fixes, to: script).scenes[0].elements
        XCTAssertEqual(fixed[2].spoken, "Sit down.")
        XCTAssertEqual(fixed[1], lines[1])
        XCTAssertEqual(fixed[3].speaker, "Ann")
        XCTAssertEqual(fixed.map(\.id), lines.map(\.id))
        XCTAssertEqual(Correction.apply(fixes, to: script).characters.first { $0.name == "Ann" }?.lineCount, 4)
        XCTAssertEqual(try JSONDecoder().decode([Correction].self, from: JSONEncoder().encode(fixes)), fixes)
        XCTAssertEqual(Correction.apply([], to: script), script)
    }

    func testCharacterWithoutLinesIsGone() {
        let bobs = script.scenes[0].elements.filter { $0.speaker == "Bob" }
        let fixed = Correction.apply(bobs.map { Correction(of: $0, speaker: "Ann", text: $0.text) }, to: script)
        XCTAssertFalse(fixed.characters.contains { $0.name == "Bob" })
    }

    func testMarksSavedBeforeStayWithTheirLine() throws {
        let line = ScriptParser.parse("ANN: Raja--wait !\nBOB: No.\nANN: Well.\nBOB: Fine.").scenes[0].elements[0]
        var mark = ScriptMark(at: line, text: "x")
        let saved = String(decoding: try JSONEncoder().encode(mark), as: UTF8.self).replacingOccurrences(of: mark.key, with: "Ann|Raja--wait !")
        mark = try JSONDecoder().decode(ScriptMark.self, from: Data(saved.utf8))
        XCTAssertEqual(mark.key, "Ann|Raja--wait !")
        mark.loosenKey()
        XCTAssertEqual(mark.key, ScriptMark.key(line))
        XCTAssertEqual(ScriptMark.loosened(mark.key), mark.key)
    }
}
