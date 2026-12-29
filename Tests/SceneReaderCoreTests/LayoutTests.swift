import XCTest
@testable import SceneReaderCore

/// Messier layouts, closer to what real PDFs produce.
final class LayoutTests: XCTestCase {

    func speeches(_ script: Script) -> [String] {
        script.scenes.flatMap(\.elements).filter { $0.kind == .dialogue }
            .map { "\($0.speaker!)|\($0.spoken)" }
    }

    func testContentsPageHonorificsAndWrappedDirections() {
        let script = ScriptParser.parse("""
        CONTENTS
        ACT I
        ACT II
        CAST OF CHARACTERS
        MRS. GIBBS – the doctor's wife
        DR. GIBBS – a physician
        EMILY WEBB – a schoolgirl
        SETTING: A small town.
        ACT I
        MRS. GIBBS: (crossing to the
        stove and lifting the lid,
        then turning) Breakfast!
        DR. GIBBS: Coming.
        EMILY: Good morning.
        MRS. GIBBS: Sit down. (She pours.)
        And eat.
        ACT II
        DR. GIBBS: Three years have gone by.
        EMILY: So they have.
        """)
        XCTAssertEqual(script.scenes.map(\.title), ["Act 1", "Act 2"])
        XCTAssertEqual(speeches(script), [
            "Mrs. Gibbs|Breakfast!", "Dr. Gibbs|Coming.", "Emily|Good morning.",
            "Mrs. Gibbs|Sit down. And eat.", "Dr. Gibbs|Three years have gone by.",
            "Emily|So they have.",
        ])
        let byName = Dictionary(uniqueKeysWithValues: script.characters.map { ($0.name, $0.gender) })
        XCTAssertEqual(byName, ["Mrs. Gibbs": .female, "Dr. Gibbs": .unknown, "Emily": .female])
    }

    func testNameColumnSeparatedBySpaces() {
        let script = ScriptParser.parse("""
        ACT 1
        Scene 1
        BARNARDO    Who's there?
        FRANCISCO    Nay, answer me. Stand and unfold
        yourself.
        BARNARDO    Long live the King!
        FRANCISCO    Barnardo?
        BARNARDO    He.
        """)
        XCTAssertEqual(speeches(script).count, 5)
        XCTAssertEqual(speeches(script)[1], "Francisco|Nay, answer me. Stand and unfold yourself.")
    }

    func testNameWithPeriodOnItsOwnLine() {
        let script = ScriptParser.parse("""
        SCENE I.
        HAMLET.
        Where wilt thou lead me? Speak, I'll go no further.
        GHOST.
        Mark me.
        HAMLET.
        I will.
        GHOST.
        My hour is almost come,
        When I to sulph'rous and tormenting flames
        Must render up myself.
        """)
        XCTAssertEqual(speeches(script).count, 4)
        XCTAssertEqual(script.scenes[0].title, "Scene 1")
    }

    func testDialogueThatStartsWithActOrSceneIsNotAHeading() {
        let script = ScriptParser.parse("""
        ANN: Listen.
        BOB: I am.
        ANN: You never
        Act one way for long.
        BOB: Scene two of us arguing again.
        """)
        XCTAssertEqual(script.scenes.count, 1)
        XCTAssertEqual(speeches(script)[2], "Ann|You never Act one way for long.")
    }
}
