import XCTest
@testable import SceneReaderCore

final class ToneTests: XCTestCase {
    private let usual = TakeSound(level: -30, pace: 2.5)

    private func review(_ note: String, _ heard: Emotion?, level: Double = -30, pace: Double = 2.5,
                        usual: TakeSound? = TakeSound(level: -30, pace: 2.5)) -> ToneReview {
        ToneReview(note: note, heard: heard.map { HeardTone(scores: [$0: 0.9]) },
                   sound: TakeSound(level: level, pace: pace), usual: usual)
    }

    func testFeelings() {
        XCTAssertEqual(review("resigned", .sad), ToneReview(note: "sad", heard: HeardTone(scores: [.sad: 1]), sound: usual, usual: usual))
        XCTAssertEqual(review("resigned", .sad).verdict, .match)
        XCTAssertEqual(review("resigned", .angry).verdict, .different)
        XCTAssertEqual(review("resigned", .angry).remark, "Came across as angry.")
        // Restraint is not failure, and neither is a feeling nobody could name.
        XCTAssertEqual(review("resigned", .neutral).verdict, .unsure)
        XCTAssertEqual(review("resigned", nil).verdict, .unsure)
        XCTAssertEqual(review("hiding something", .sad).verdict, .unsure)
        XCTAssertNil(HeardTone(scores: [.sad: 0.4, .angry: 0.3]).feeling)
    }

    func testLiveToneSettles() {
        var live = LiveTone()
        XCTAssertEqual(live.words, "Listening…")
        live.add(HeardTone(scores: [.neutral: 1]))
        XCTAssertEqual(live.words, "Even")
        // One stray reading is only a hint, and a lasting one is a feeling.
        live.add(HeardTone(scores: [.sad: 0.9, .neutral: 0.1]))
        XCTAssertEqual(live.words, "Slightly sad")
        live.add(HeardTone(scores: [.sad: 0.9, .neutral: 0.1]))
        XCTAssertEqual(live.words, "Sad")
        XCTAssertEqual(live.feeling, .sad)
        // Mostly "unknown" and "other".
        for _ in 0..<4 { live.add(HeardTone(scores: [.sad: 0.05, .neutral: 0.1])) }
        XCTAssertEqual(live.words, "Hard to read")
        XCTAssertNil(live.feeling)
    }

    func testLoudnessAndPaceAreRelative() {
        XCTAssertEqual(review("whispering", .neutral, level: -36).verdict, .match)
        XCTAssertEqual(review("whispering", .neutral).verdict, .different)
        XCTAssertEqual(review("raising the voice", nil, level: -25).verdict, .match)
        XCTAssertEqual(review("slowly", nil, pace: 1.8).verdict, .match)
        XCTAssertEqual(review("hurried", nil, pace: 1.8).verdict, .different)
        XCTAssertEqual(review("whispering", nil, usual: nil).verdict, .unsure)
        XCTAssertNil(TakeSound.usual([usual, usual]))
    }

    func testMeasuring() throws {
        // A second of silence, two of tone, one of silence.
        let samples = (0..<64000).map { i in (16000..<48000).contains(i) ? Float(sin(Double(i) * 0.1)) * 0.1 : 0 }
        let found = try XCTUnwrap(TakeSound.measure(samples, rate: 16000, words: 6))
        XCTAssertEqual(found.sound.pace, 3, accuracy: 0.1)
        XCTAssertEqual(found.sound.level, -23, accuracy: 0.5)
        XCTAssertEqual(Double(found.speech.count), 35200, accuracy: 800)
        XCTAssertNil(TakeSound.measure([Float](repeating: 0, count: 16000), rate: 16000, words: 3))
        XCTAssertNil(TakeSound.measure([], rate: 16000, words: 3))
        XCTAssertEqual(TakeSound.wav(samples[...], rate: 16000).count, 44 + 128000)
    }

    func testReactions() {
        let scene = ScriptParser.parse("""
        ANN: I am leaving.
        BOB: (coldly) Then go.
        CARL: Wait.
        ANN: No.
        ANN: Goodbye.
        BOB: Fine.
        """).scenes[0]
        let found = Delivery.reactions(to: "Ann", in: scene)
        XCTAssertEqual(found.keys.sorted(), [scene.elements[1].id, scene.elements[5].id])
        XCTAssertEqual(found[scene.elements[1].id]?[.angry], "coldly, taken aback by Ann's anger, tense")
        XCTAssertNil(found[scene.elements[1].id]?[.neutral])
    }

    func testAimsLeaveOutGuesses() {
        let scene = ScriptParser.parse("""
        ANN: (sadly) Go away.
        BOB: No.
        ANN: Go away!
        """).scenes[0]
        XCTAssertEqual(Delivery.notes(for: scene)[scene.elements[2].id], "still sadly, raising the voice")
        XCTAssertEqual(Delivery.notes(for: scene, reactions: false, guesses: false), [scene.elements[0].id: "sadly"])
    }

    /// Runs the real model when EXPRESSIVE_DIR holds the listener.
    func testRealListener() throws {
        guard let dir = ProcessInfo.processInfo.environment["EXPRESSIVE_DIR"] else { throw XCTSkip("EXPRESSIVE_DIR is not set") }
        let helper = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("voices/tone_server.py")
        guard let client = ToneClient.installed(in: URL(fileURLWithPath: dir), helper: helper) else { throw XCTSkip("No listener installed") }
        defer { client.shutDown() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let samples = (0..<48000).map { Float(sin(Double($0) * 0.05)) * 0.1 }
        try TakeSound.wav(samples[...], rate: 48000).write(to: file)
        let heard = expectation(description: "heard"), missing = expectation(description: "missing")
        client.listen(to: file) { XCTAssertEqual($0?.scores.count, 7); heard.fulfill() }
        client.listen(to: file.appendingPathExtension("gone")) { XCTAssertNil($0); missing.fulfill() }
        wait(for: [heard, missing], timeout: 60)
    }

    func testWholeLineIsNamedLikeLive() {
        XCTAssertEqual(LiveTone(HeardTone(scores: [.sad: 0.45, .neutral: 0.3])).words, "Slightly sad")
        XCTAssertEqual(LiveTone(HeardTone(scores: [.neutral: 0.9])).words, "Even")
        XCTAssertEqual(LiveTone(nil).words, "Hard to read")
    }
}
