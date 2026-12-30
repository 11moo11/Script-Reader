import XCTest
@testable import SceneReaderCore

final class ScanRepairTests: XCTestCase {
    private let words = Set("""
    of course not as long i am in sight i'm late you can't guess he's told her a the light coming into no they will \
    burn to work done it's some kind teacher child when go home members family yourself
    """.split(separator: " ").map(String.init))

    private func repair(_ stored: [String], _ reading: [String]) -> [String] {
        let lines = stored.map { SourceLine($0) }
        return ScanRepair(document: lines, isWord: words.contains).repair(lines, with: reading).map(\.text)
    }

    func testMisreadWordsAreCorrected() {
        XCTAssertEqual(
            repair(["Of course not, as long^s I am in", "sight. You canft guess. Hefs late.", "the light^ I'ma teacher"],
                   ["Of course not, as long as I am in", "sight. You can’t guess. He’s late.", "the light, I'm a teacher"]),
            ["Of course not, as long as I am in", "sight. You can't guess. He's late.", "the light, I'm a teacher"])
    }

    func testTheSecondReadingDoesNotSpoilGoodWords() {
        XCTAssertEqual(repair(["I told her yourself."], ["I tola her yoursel."]), ["I told her yourself."])
        // Neither reading is a word, so nothing is certain.
        XCTAssertEqual(repair(["You canft guess"], ["You cam't guess"]), ["You canft guess"])
    }

    func testNumberedNamesAreLeftToTheirOwnRepair() {
        XCTAssertEqual(repair(["CHILD m. When I go home"], ["CHILD II. When I go home"]), ["CHILD m. When I go home"])
    }

    func testDashAtTheEndOfALineIsNotABrokenWord() {
        XCTAssertEqual(repair(["to work done-", "it's some kind"], ["to work done--", "it's some kind"]),
                       ["to work done--", "it's some kind"])
    }

    func testARepeatedSlipIsNotMistakenForAName() {
        XCTAssertEqual(repair(["You canft go. I canft go. She canft- -", "I told her"], ["You can't go. I can't go. She can't--", "I told her"]),
                       ["You can't go. I can't go. She can't--", "I told her"])
    }

    func testCapitalsAndLooseDots() {
        // Like the system spell checker, which doesn't look at capitals.
        let lines = [SourceLine("home . . . Ifm late. Her RABBT")]
        let isWord = { (w: String) in w == w.uppercased() || self.words.contains(w) || ["rabbi", "I'm"].contains(w) }
        XCTAssertEqual(ScanRepair(document: lines, isWord: isWord)
            .repair(lines, with: ["home... I'm late. Her RABBI"]).map(\.text), ["home . . . I'm late. Her RABBI"])
    }

    func testBracketsStayBalanced() {
        XCTAssertEqual(repair(["members fthe family"], ["members (the family"]), ["members the family"])
    }
}
