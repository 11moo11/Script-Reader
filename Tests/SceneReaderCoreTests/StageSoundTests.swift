import XCTest
@testable import SceneReaderCore

final class StageSoundTests: XCTestCase {
    func testDirectionsThatAskForASound() {
        let asked: [(String, [StageSound])] = [
            ("Suddenly the room is filled with the sounds of low flying planes. PAVEL runs to the window.", [.plane]),
            ("The outside is alive with the sounds of tanks, marching feet.", [.trucks, .marching]),
            ("There is a shrill, siren- like sound.", [.siren]),
            ("The music grows until a train whistle in the distance drowns it out", [.whistle]),
            ("Train sounds start and accelerate. Train sounds.", [.departing, .train]),
            ("Distant train noises.", [.train]),
            ("(Sound of train departing is heard. RAJA follows the sound as it leaves.", [.departing]),
            ("At the moment PAVEL breaks the glass, the sound of an approaching train is heard.", [.train, .glass]),
            ("They sing. Bells ring.", [.bell]),
            ("There is a knock at the door.", [.knock]),
            ("She opens the front door.", [.open]),
            ("He goes out, slamming the door", [.slam]),
            ("The doorbell rings", [.doorbell]),
            ("The telephone rings.", [.phone]),
            ("A shot rings out. Thunder.", [.gunshot, .thunder]),
        ]
        for (direction, sounds) in asked {
            XCTAssertEqual(Set(StageSound.heard(in: direction)), Set(sounds), direction)
        }
    }

    func testDirectionsThatDont() {
        for direction in ["As the train sound fades, lights come up on RAJA", "Train noises die down as light flashes",
                          "staring after the train", "PAVEL runs to the window to look.", "He walks to the door.",
                          "AUNT VERA steps forward and presents PAVEL with a glass and a kerchief.",
                          "The final notes wind down to silence.", "She is trained to wait", "He knocks over a chair",
                          "She crosses to the refrigerator and slams the door hard", "Susy is about to explode", "leaving the hall door open",
                          "Music, creating the determined, strong mood", "She is watching from the distance, steps out"] {
            XCTAssertEqual(StageSound.heard(in: direction), [], direction)
        }
    }

    func testSoundsStartWithTheNextLine() {
        let scene = ScriptScene(id: 0, title: "", elements: [
            ScriptElement(id: 10, kind: .direction, speaker: nil, text: "A knock at the door.", spoken: "A knock at the door."),
            ScriptElement(id: 11, kind: .dialogue, speaker: "Ann", text: "Who is it? (Thunder.)", spoken: "Who is it?"),
            ScriptElement(id: 12, kind: .dialogue, speaker: "Bob", text: "(The telephone rings.) Me.", spoken: "Me."),
            ScriptElement(id: 13, kind: .direction, speaker: nil, text: "Bells toll.", spoken: "Bells toll."),
        ])
        let cues = StageSound.cues(in: scene)
        XCTAssertEqual(cues.map(\.sound), [.knock, .thunder, .phone, .bell])
        XCTAssertEqual(cues[0].direction, "A knock at the door")
        XCTAssertEqual(StageSound.schedule(cues, in: scene, readsDirections: false),
                       [1: [.knock], 2: [.thunder, .phone], 4: [.bell]])
        XCTAssertEqual(StageSound.schedule(cues, in: scene, readsDirections: true),
                       [0: [.knock], 2: [.thunder, .phone], 3: [.bell]])
    }
}
