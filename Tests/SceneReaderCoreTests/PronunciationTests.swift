import XCTest
@testable import SceneReaderCore

final class PronunciationTests: XCTestCase {

    func testFindsNames() {
        let script = ScriptParser.parse("""
        RAJA: Penned in Prague, on Tuesday. Honza's here!
        FATHER: I'll ask Honza. The HeTs came to Prague.
        AUNT VERA: Raja, wait. God knows.
        RAJA: The hats are wet.
        FATHER: So are we.
        AUNT VERA: Come in, then.
        """)
        let ordinary: Set<String> = ["penned", "the", "raja", "wait", "come"]
        let names = Pronunciation.names(in: script) { ordinary.contains($0) }
        XCTAssertEqual(Set(names.filter(\.isCharacter).map(\.word)), ["Raja", "Vera"])
        XCTAssertEqual(names.filter { !$0.isCharacter }.map(\.word), ["Honza", "Prague"])
        XCTAssertEqual(names.first { $0.word == "Honza" }?.count, 2)
        XCTAssertEqual(names.first { $0.word == "Raja" }?.count, 1)
    }

    func testWordsToRespell() {
        XCTAssertEqual(["Father", "Aunt Vera", "Child III", "First Man", "Irena Synkova", "Rabbi"].map(Pronunciation.spokenWords),
                       [["Father"], ["Vera"], ["Child"], ["Man"], ["Irena", "Synkova"], ["Rabbi"]])
    }

    func testNoticesWhatPeopleAreCalled() {
        let script = ScriptParser.parse("""
        MOTHER: Josef, what do you mean?
        FATHER: Now, Anna, I'm here. Prague, they say.
        VERA: Anna, wait.
        MOTHER: Josef, it can't be true.
        FATHER: We knew, Honza.
        VERA: Please, Anna!
        MOTHER: Not Prague.
        """)
        let names = Pronunciation.names(in: script) { ["now", "please", "not", "we"].contains($0) }
        XCTAssertEqual(Pronunciation.otherNames(in: script, names: names), ["Father": ["Josef"], "Mother": ["Anna"]])
    }

    func testNotesUseOtherNames() {
        let called = ["Father": ["Josef"], "Mother": ["Anna"]]
        let found = ScriptMark.subject(of: "Josef is resigned", among: ["Father", "Mother"], called: called)
        XCTAssertEqual(found?.name, "Father")
        XCTAssertEqual(found?.note, "resigned")
        XCTAssertEqual(ScriptMark.subject(of: "Mother is tired", among: ["Mother"], called: called)?.name, "Mother")
        // Not in this scene.
        XCTAssertNil(ScriptMark.subject(of: "Josef is resigned", among: ["Mother"], called: called))
    }

    func testRespellsWholeNames() {
        let sounds = ["Raja": "RYE-ah", "Irca": "eer-tsah", "Will": "Vill", "Anna": " ", "Anna Maria": "AH-nah mah-REE-ah"]
        func say(_ text: String) -> String { Pronunciation.apply(sounds, to: text) }
        XCTAssertEqual(say("Raja, where is Irca's hat?"), "Rye-ah, where is Eer-tsah's hat?")
        XCTAssertEqual(say("RAJA! Rajas and Irca--Irena."), "Rye-ah! Rajas and Eer-tsah--Irena.")
        XCTAssertEqual(say("Will, you will go."), "Vill, you will go.")
        XCTAssertEqual(say("Anna and Anna Maria."), "Anna and Ah-nah mah-ree-ah.")
        XCTAssertEqual(Pronunciation.apply([:], to: "Raja"), "Raja")
    }

    func testCountsLinesThatSayAName() {
        let script = ScriptParser.parse("""
        PAVEL: Why Hanus? Hanus wasn't there.
        FATHER: (looking for Hanus) HANUS's number was called.
        PAVEL: Will you go? I will.
        FATHER: Hanuska.
        """)
        XCTAssertEqual(["Hanus", "hanus", "Will", "Jan"].map { Pronunciation.lines(saying: $0, in: script) }, [2, 2, 1, 0])
    }

    func testOneRespellingDoesNotChangeAnother() {
        XCTAssertEqual(Pronunciation.apply(["Jan": "Yan", "Yan": "Zhan"], to: "Jan and Yan"), "Yan and Zhan")
    }
}
