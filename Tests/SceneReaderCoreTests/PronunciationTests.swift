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

    func testRespellsWholeNames() {
        let sounds = ["Raja": "RYE-ah", "Irca": "eer-tsah", "Will": "Vill", "Anna": " ", "Anna Maria": "AH-nah mah-REE-ah"]
        func say(_ text: String) -> String { Pronunciation.apply(sounds, to: text) }
        XCTAssertEqual(say("Raja, where is Irca's hat?"), "Rye-ah, where is Eer-tsah's hat?")
        XCTAssertEqual(say("RAJA! Rajas and Irca--Irena."), "Rye-ah! Rajas and Eer-tsah--Irena.")
        XCTAssertEqual(say("Will, you will go."), "Vill, you will go.")
        XCTAssertEqual(say("Anna and Anna Maria."), "Anna and Ah-nah mah-ree-ah.")
        XCTAssertEqual(Pronunciation.apply([:], to: "Raja"), "Raja")
    }

    func testOneRespellingDoesNotChangeAnother() {
        XCTAssertEqual(Pronunciation.apply(["Jan": "Yan", "Yan": "Zhan"], to: "Jan and Yan"), "Yan and Zhan")
    }
}
