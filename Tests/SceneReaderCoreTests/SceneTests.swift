import XCTest
@testable import SceneReaderCore

/// Finding acts and scenes, with and without headings.
final class SceneTests: XCTestCase {

    func testHeadingStyles() {
        typealias H = ScriptParser.Heading
        XCTAssertEqual(ScriptParser.headingParts("ACT ONE / SCENE TWO"), H(act: "1", scene: "2"))
        XCTAssertEqual(ScriptParser.headingParts("SCENE 3 The garden"), H(scene: "3"))
        XCTAssertEqual(ScriptParser.headingParts("Scene Fourteen"), H(scene: "14"))
        XCTAssertEqual(ScriptParser.headingParts("Second Scene"), H(scene: "2"))
        XCTAssertEqual(ScriptParser.headingParts("ACT THE FIRST"), H(act: "1"))
        XCTAssertEqual(ScriptParser.headingParts("PART TWO"), H(act: "2", division: "Part"))
        XCTAssertNil(ScriptParser.headingParts("Part of me would always be waiting."))
        XCTAssertNil(ScriptParser.headingParts("Scene two of us arguing again."))
    }

    private func talk(_ a: String, _ b: String) -> String {
        (1...5).map { "\(a). Here is thought \($0).\n\(b). And an answer to it." }.joined(separator: "\n")
    }

    func testPlayWithoutHeadingsIsDividedAtLightingChanges() {
        let script = ScriptParser.parse("""
        \(talk("ANNA", "BEN"))
        ANNA. Good night. (Lights down on scene.)
        \(talk("CARL", "ANNA"))
        (Lights come up on BEN, alone.)
        BEN. A short word before we go on.
        \(talk("BEN", "CARL"))
        """)
        XCTAssertEqual(script.scenes.map(\.title), ["Part 1", "Part 2", "Part 3"])
        XCTAssertEqual(script.scenes.map(\.speakersInOrder),
                       [["Anna", "Ben"], ["Carl", "Anna"], ["Ben", "Carl"]])
        let ids = script.scenes.flatMap(\.elements).map(\.id)
        XCTAssertEqual(ids, ids.sorted())
    }

    func testHeadingsWinOverLightingChanges() {
        let script = ScriptParser.parse("""
        ACT I
        \(talk("ANNA", "BEN"))
        (Lights come up on BEN.)
        \(talk("ANNA", "BEN"))
        """)
        XCTAssertEqual(script.scenes.map(\.title), ["Act 1"])
    }

    func testWordsBrokenAcrossLinesAreMended() {
        let lines = ScriptParser.clean([
            "ANNA. A line of communi-", "cation, always there.", "BEN. Her well-known smile is well-",
            "known. (He is so pleas-", "ed.) Yes- -quite.", "Eva, 9 years old-", "perished here. She was old and perished."].map { SourceLine($0) })
        XCTAssertEqual(lines.map(\.text), [
            "ANNA. A line of communication,", "always there.", "BEN. Her well-known smile is well-known.",
            "(He is so pleased.)", "Yes--quite.", "Eva, 9 years old-perished", "here. She was old and perished."])
    }

    func testWordsAfterAMisreadDashAreNotJoinedOn() {
        let lines = ScriptParser.clean(["ANNA. The job is done-", "it's over. Get ready-", "it saves time. Are you ready for it?"]
            .map { SourceLine($0) })
        XCTAssertEqual(lines.map(\.text).joined(separator: " "),
                       "ANNA. The job is done-- it's over. Get ready-it saves time. Are you ready for it?")
    }

    func testCueWhoseDirectionWrapsOntoTheNextLine() {
        let script = ScriptParser.parse("""
        ANNA. Have they arrived?
        BEN (coming into the light, followed by a
        small group). Yes, all of them.
        ANNA. Good.
        (When he is silent, she sits
        down. ) Come here.
        BEN. No.
        """)
        let lines = script.scenes.flatMap(\.elements).filter { $0.kind == .dialogue }
            .map { "\($0.speaker!)|\($0.spoken)" }
        XCTAssertEqual(lines, ["Anna|Have they arrived?", "Ben|Yes, all of them.", "Anna|Good.",
                               "Anna|Come here.", "Ben|No."])
    }

    private func spoken(_ text: String) -> [String] {
        ScriptParser.parse(text).scenes.flatMap(\.elements).filter { $0.kind == .dialogue }
            .map { "\($0.speaker!)|\($0.spoken)" }
    }

    func testNameInCapitalsUsedOnceIsASpeaker() {
        XCTAssertEqual(spoken("""
        FATHER. I was delayed by your Aunt Vera.
        AUNT VERA. I knew I would be blamed.
        VERA. It's true.
        FATHER. Quite.
        OH NO. The bread!
        VERA. Burnt.
        PORTER. Sixpence.
        """), ["Father|I was delayed by your Aunt Vera.", "Vera|I knew I would be blamed.", "Vera|It's true.",
               "Father|Quite. OH NO. The bread!", "Vera|Burnt.", "Porter|Sixpence."])
    }

    func testScanDamagedNames() {
        XCTAssertEqual(spoken("""
        IRENA. Come in.
        PAVEL. Thank you.
        IRENA, You must go along now.
        PAVE L   . Must I?
        IRENA0 We'll find a place.
        PAVEL (calling out
        across the dark. ) Where?
        IRENA. Here, by
        Pavel, I think.
        PAVEL. Good.
        IRENA (turning away. )
        Come along.
        """), ["Irena|Come in.", "Pavel|Thank you.", "Irena|You must go along now.", "Pavel|Must I?",
               "Irena|We'll find a place.", "Pavel|Where?", "Irena|Here, by Pavel, I think.", "Pavel|Good.",
               "Irena|Come along."])
    }

    func testScanDamagedNumbers() {
        XCTAssertEqual(spoken("""
        CHILD I. One.
        CHILD n. Two.
        "CHILD EH. Three!
        CHILD IVc I'm four.
        CHILD II. Two again.
        CHILD m.
        Three again.
        CHILD IV. Four again.
        """), ["Child I|One.", "Child II|Two.", "Child III|Three!", "Child IV|I'm four.",
               "Child II|Two again.", "Child III|Three again.", "Child IV|Four again."])
    }

    func testFrontAndBackMatterAndAlternatingHeadersAreDropped() {
        var lines = [SourceLine("All rights reserved."), SourceLine("CHARACTERS"),
                     SourceLine("ANNA a baker"), SourceLine("BEN her brother")]
        let goods = ["rye", "oat", "bun", "pie", "roll", "tart", "cake", "loaf"]
        for (page, item) in zip(1...8, goods) {
            lines.append(SourceLine(page % 2 == 0 ? "Page \(page) Bread" : "Bread Page \(page)", page: page))
            lines.append(SourceLine("ANNA. The \(item) is done.", page: page))
            lines.append(SourceLine("BEN. Then the \(item)", page: page))
            lines.append(SourceLine("should cool, \(item) and all.", page: page))
        }
        lines += [SourceLine("THE END", page: 9), SourceLine("PROPERTIES", page: 10),
                  SourceLine("ANNA: Apron, flour.", page: 10)]
        let script = ScriptParser.parse(lines)
        let text = script.scenes.flatMap(\.elements).map(\.text).joined(separator: "\n")
        for stray in ["rights", "Page", "Bread", "Apron"] { XCTAssertFalse(text.contains(stray), stray) }
        XCTAssertEqual(script.characters.map(\.lineCount), [8, 8])
        XCTAssertEqual(script.scenes.first?.page, 1)
    }
}
