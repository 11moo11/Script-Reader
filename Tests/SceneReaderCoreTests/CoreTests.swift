import XCTest
@testable import SceneReaderCore

final class ParserTests: XCTestCase {

    func speeches(_ scene: ScriptScene) -> [String] {
        scene.elements.filter { $0.kind == .dialogue }.map { "\($0.speaker!)|\($0.spoken)" }
    }

    func testColonStyleWithActsAndScenes() {
        let script = ScriptParser.parse("""
        THE VISIT
        CHARACTERS
        MOTHER, a widow in her sixties
        SAM, her son
        ACT I
        SCENE 1
        (A kitchen. Morning.)
        MOTHER: You're up early.
        SAM: (yawning) I couldn't sleep,
        not with all that noise.
        MOTHER: What noise?
        SAM: The birds.
        SCENE 2
        SAM: I'm leaving.
        MOTHER: So soon?
        ACT II
        SAM: I came back.
        MOTHER: I knew you would.
        """)
        XCTAssertEqual(script.scenes.map(\.title), ["Act 1, Scene 1", "Act 1, Scene 2", "Act 2"])
        XCTAssertEqual(speeches(script.scenes[0]), [
            "Mother|You're up early.",
            "Sam|I couldn't sleep, not with all that noise.",
            "Mother|What noise?",
            "Sam|The birds.",
        ])
        let byName = Dictionary(uniqueKeysWithValues: script.characters.map { ($0.name, $0.gender) })
        XCTAssertEqual(byName, ["Mother": .female, "Sam": .male])
    }

    func testNameOnItsOwnLine() {
        let script = ScriptParser.parse("""
        ACT ONE
        NORA
        Hide the tree carefully, Helen.
        HELEN
        (at the door)
        Yes, ma'am.
        NORA
        And be sure the children
        do not see it.
        PORTER
        Sixpence.
        NORA
        Here is a shilling.
        HELEN
        NO!
        (Exit Porter.)
        """)
        XCTAssertEqual(speeches(script.scenes[0]), [
            "Nora|Hide the tree carefully, Helen.",
            "Helen|Yes, ma'am.",
            "Nora|And be sure the children do not see it.",
            "Porter|Sixpence.",
            "Nora|Here is a shilling.",
            "Helen|NO!",
        ])
    }

    func testPeriodStyleVerseWithLineNumbersAndAsides() {
        let script = ScriptParser.parse("""
        Dramatis Personae
        CLAUDIUS, King of Denmark
        HAMLET, son to the former king
        GERTRUDE, Queen of Denmark, mother to Hamlet
        ACT I. SCENE II. A room of state in the castle.
        Enter the King, Queen, and Hamlet.
        CLAUDIUS. But now, my cousin Hamlet, and my son—
        HAMLET. [aside] A little more than kin, and less than kind.
        CLAUDIUS. How is it that the clouds still hang on you?
        HAMLET. Not so, my lord; I am too much i' the sun.
        GERTRUDE. Good Hamlet, cast thy nighted colour off,
        And let thine eye look like a friend on Denmark.    70
        HAMLET. Ay, madam, it is common.
        GERTRUDE. If it be,
        Why seems it so particular with thee?
        """)
        XCTAssertEqual(script.scenes.map(\.title), ["Act 1, Scene 2"])
        XCTAssertEqual(speeches(script.scenes[0])[1], "Hamlet|A little more than kin, and less than kind.")
        XCTAssertEqual(speeches(script.scenes[0])[4],
                       "Gertrude|Good Hamlet, cast thy nighted colour off, And let thine eye look like a friend on Denmark.")
        let byName = Dictionary(uniqueKeysWithValues: script.characters.map { ($0.name, $0.gender) })
        XCTAssertEqual(byName, ["Claudius": .male, "Hamlet": .male, "Gertrude": .female])
    }

    func testAbbreviatedTitleCaseNames() {
        var text = "ACT I\n"
        for _ in 0..<4 {
            text += "Jack. Is that clever?\nAlgernon. It is perfectly phrased!\nYes. Quite true.\n"
        }
        let script = ScriptParser.parse(text)
        XCTAssertEqual(Set(script.characters.map(\.name)), ["Jack", "Algernon"])
    }

    func testRunningHeadersAndPageNumbersAreRemoved() {
        var lines: [SourceLine] = []
        for page in 0..<6 {
            lines.append(SourceLine("The Long Night — \(page + 3)", page: page))
            if page == 0 { lines.append(SourceLine("ACT 1", page: page)) }
            lines.append(SourceLine("ANNA: This is speech number one on page.", page: page))
            lines.append(SourceLine("BEN: And this answers it, which", page: page))
            lines.append(SourceLine("carries on to here.", page: page))
            lines.append(SourceLine("\(page + 3)", page: page))
        }
        let script = ScriptParser.parse(lines)
        XCTAssertEqual(script.scenes.count, 1)
        XCTAssertFalse(script.scenes[0].elements.contains { $0.text.contains("Long Night") })
        XCTAssertEqual(script.scenes[0].lineCount(for: "Ben"), 6)
    }

    func testItalicLinesAreStageDirections() {
        let script = ScriptParser.parse([
            SourceLine("ROSA: Wait."),
            SourceLine("She crosses to the window and looks out.", isItalic: true),
            SourceLine("TOM: For what?"),
            SourceLine("ROSA: For him."),
            SourceLine("TOM: He is not coming."),
        ])
        XCTAssertEqual(speeches(script.scenes[0]).first, "Rosa|Wait.")
        XCTAssertEqual(script.scenes[0].title, "Whole script")
    }

    func testNoDialogueGivesEmptyScript() {
        XCTAssertTrue(ScriptParser.parse("Just some prose.\nMore prose.").scenes.isEmpty)
    }
}

final class GenderTests: XCTestCase {
    func testClues() {
        XCTAssertEqual(GenderGuesser.guess(name: "Father"), .male)
        XCTAssertEqual(GenderGuesser.guess(name: "Mrs. Webb"), .female)
        XCTAssertEqual(GenderGuesser.guess(name: "Robin", about: "a young man"), .male)
        XCTAssertEqual(GenderGuesser.guess(name: "Kit", about: "friend to the Queen"), .unknown)
        XCTAssertEqual(GenderGuesser.guess(name: "Zed", directions: ["(Zed removes her hat.)"]), .female)
    }
}

final class MatcherTests: XCTestCase {
    let line = LineMatcher(line: "To be, or not to be, that is the question:")

    func testPartialLineMatchesTheBeginning() {
        let r = line.match("to be")
        XCTAssertEqual(r.heard, [0, 1])
        XCTAssertFalse(r.reachedEnd)
        XCTAssertNil(line.quietNeeded(r, threshold: 0.7))
    }

    func testFullLine() {
        let r = line.match("to be or not to be that is the question")
        XCTAssertEqual(r.coverage, 1)
        XCTAssertTrue(r.reachedEnd)
        XCTAssertEqual(line.quietNeeded(r, threshold: 0.7), 0.45)
    }

    func testToleratesMistakesAndExtraWords() {
        let r = line.match("um to be or not to bee that's the questions")
        XCTAssertGreaterThan(r.coverage, 0.7)
        XCTAssertTrue(r.reachedEnd)
    }

    func testWrongLineDoesNotPass() {
        let r = line.match("my kingdom for a horse")
        XCTAssertNil(line.quietNeeded(r, threshold: 0.7))
    }

    func testNumbersCompoundsAndShortLines() {
        XCTAssertEqual(LineMatcher(line: "Room twenty-five.").match("room 25").coverage, 1)
        XCTAssertEqual(LineMatcher(line: "Until to-morrow—then.").match("until tomorrow then").coverage, 1)
        XCTAssertEqual(LineMatcher(line: "Every-thing!").match("every thing").coverage, 1)
        let short = LineMatcher(line: "Ay.")
        XCTAssertNotNil(short.quietNeeded(short.match("hey"), threshold: 0.7))
    }

    func testCuttingIn() {
        let mine = LineMatcher(line: "I told you to wait here!")
        let cue = "I told them that you would never come back again"
        XCTAssertNil(mine.entrance(in: "", over: cue))
        // The partner's voice through the speakers, even where the lines agree.
        XCTAssertNil(mine.entrance(in: "I told them that you would never", over: cue))
        XCTAssertNil(mine.entrance(in: "uh hmm", over: cue))
        XCTAssertEqual(mine.entrance(in: "I told you to", over: cue), "I told you to")
        XCTAssertEqual(mine.entrance(in: "would never I told you to wait", over: cue), "I told you to wait")
        // The first word went unheard.
        XCTAssertEqual(mine.entrance(in: "never told you", over: cue), "told you")
    }

    func testCuttingInWithOneWord() {
        let mine = LineMatcher(line: "No!")
        XCTAssertEqual(mine.entrance(in: "no", over: "You will do as I say"), "no")
        XCTAssertNil(mine.entrance(in: "say no", over: "Don't you dare say no to me"))
    }

    func testCueIsRemovedFromWhatWasHeard() {
        let mine = LineMatcher(line: "Never.")
        XCTAssertEqual(mine.removing(cue: "Will you go home?", from: "you go home"), "")
        XCTAssertEqual(mine.removing(cue: "Will you go home?", from: "go home never"), "never")
        XCTAssertTrue(LineMatcher.isEcho("will you go", of: "Will you go home?"))
        XCTAssertFalse(LineMatcher.isEcho("never", of: "Will you go home?"))
    }

    func testAccumulatorSurvivesRecognizerRestart() {
        var a = TranscriptAccumulator()
        a.update("to be or not")
        a.update("to be or not to be")
        a.update("that is")
        XCTAssertEqual(a.text, "to be or not to be that is")
        a.commit()
        a.update("the question")
        XCTAssertEqual(a.text, "to be or not to be that is the question")
    }

    /// Feeds in what the recognizer reports, and checks that no word of the
    /// line is forgotten once a pause has passed.
    private func hears(_ line: String, _ partials: [String], ends: Set<Int> = [], file: StaticString = #filePath, at: UInt = #line) {
        let matcher = LineMatcher(line: line)
        var a = TranscriptAccumulator(), before = Set<Int>()
        for (i, partial) in partials.enumerated() {
            a.update(partial, ends: ends.contains(i))
            let heard = matcher.match(a.text).heard
            XCTAssertTrue(before.isSubset(of: heard), "\"\(partial)\" lost words: \(a.text)", file: file, line: at)
            before = heard
        }
        XCTAssertEqual(before.count, matcher.words.count, a.text, file: file, line: at)
    }

    func testPauseKeepsFirstHalf() {
        // The rest arrives several words at once.
        hears("I have not seen her. Nobody came to the gate.",
              ["I have", "I have not seen her", "nobody came to", "nobody came to the gate"])
        // Only a word or two came before the pause.
        hears("Father, nobody came to the gate.", ["Father", "nobody", "nobody came to the gate"])
        hears("Go away. Nobody came.", ["Go", "Go away", "nobody", "nobody came"])
        // Both halves begin with the same word.
        hears("I told her to wait. I never saw her.",
              ["I told her", "I told her to wait", "I", "I never", "I never saw her"])
        // Two pauses.
        hears("Wait here. Say nothing. Trust me now.",
              ["Wait here", "say", "say nothing", "trust me", "trust me now"])
        // Only the recognizer can tell these apart.
        hears("No. No, I will not.", ["No", "No I", "No I will not"], ends: [0])
    }

    func testAccumulatorFollowsRevisions() {
        var a = TranscriptAccumulator()
        for partial in ["I", "I half", "I have knots", "I have not seen", "I have not seen her"] { a.update(partial) }
        XCTAssertEqual(a.text, "I have not seen her")
        // The whole transcript comes back after a restart.
        a.update("nobody")
        a.update("I have not seen her nobody came")
        XCTAssertEqual(a.text, "I have not seen her nobody came")
        // The same result again after its end isn't something new.
        a.update("I have not seen her nobody came", ends: true)
        a.update("I have not seen her nobody came", ends: true)
        XCTAssertEqual(a.text, "I have not seen her nobody came")
        a.reset()
        XCTAssertEqual(a.text, "")
    }

    func testSaidWordsStayHeard() {
        var line = LineProgress(line: "I told her to wait by the gate")
        XCTAssertEqual(line.hear("I told her to wait", at: 0).heard, [0, 1, 2, 3, 4])
        // Changed its mind about the middle, and then the beginning.
        XCTAssertEqual(line.hear("I told him to wait by", at: 1).heard, [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(line.hear("sold her to wait by the", at: 2).heard, [0, 1, 2, 3, 4, 5, 6])
        let end = line.hear("sold him two weight by the gate", at: 3)
        XCTAssertEqual(end.coverage, 1)
        XCTAssertTrue(end.reachedEnd)
        XCTAssertEqual(line.rescued, [0, 2, 4])
    }

    func testBriefWrongGuessGoesOut() {
        var line = LineProgress(line: "I told her to wait by the gate")
        XCTAssertEqual(line.hear("I told her", at: 0).heard, [0, 1, 2])
        XCTAssertEqual(line.hear("I told him", at: 0.2).heard, [0, 1])
        // Words I never said don't count, however long I wait.
        XCTAssertEqual(line.hear("I told him", at: 9).heard, [0, 1])
    }
}
