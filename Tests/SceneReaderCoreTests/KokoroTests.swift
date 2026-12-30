import XCTest
@testable import SceneReaderCore

final class KokoroTests: XCTestCase {

    func testLongSpeechesAreSplitAtSentences() {
        XCTAssertEqual(SpeechRequest.chunks("Yes. No! Why?"), ["Yes. No! Why?"])
        let speech = String(repeating: "This sentence is here to fill up the speech. ", count: 12)
        let chunks = SpeechRequest.chunks(speech)
        XCTAssertGreaterThan(chunks.count, 2)
        XCTAssertLessThan(chunks[0].count, 111)
        XCTAssertEqual(chunks.joined(separator: " "), speech.trimmingCharacters(in: .whitespaces))
    }

    func testVoiceList() {
        XCTAssertEqual(KokoroVoice.all.filter { $0.gender == .male }.count, 12)
        XCTAssertEqual(KokoroVoice.all.filter { $0.gender == .female }.count, 15)
    }

    /// Runs against the real model when KOKORO_DIR points at an installation.
    func testRealHelper() throws {
        guard let dir = ProcessInfo.processInfo.environment["KOKORO_DIR"] else {
            throw XCTSkip("KOKORO_DIR is not set")
        }
        let cache = FileManager.default.temporaryDirectory
            .appendingPathComponent("kokoro-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        let client = try XCTUnwrap(VoiceClient.installed(in: URL(fileURLWithPath: dir), cache: cache))
        defer { client.shutDown() }

        client.prefetch((0..<4).map {
            SpeechRequest(text: "Background line number \($0).", voice: "af_bella", speed: 1)
        })
        var order: [String] = []
        let good = expectation(description: "urgent line")
        let bad = expectation(description: "unknown voice")
        client.synthesize(SpeechRequest(text: "I couldn't sleep.", voice: "am_michael", speed: 1.1)) {
            let url = try? $0.get()
            XCTAssertGreaterThan((try? Data(contentsOf: url!))?.count ?? 0, 10_000)
            order.append("good")
            good.fulfill()
        }
        client.synthesize(SpeechRequest(text: "Hello.", voice: "zz_nobody", speed: 1)) {
            if case .success = $0 { XCTFail("expected a failure") }
            order.append("bad")
            bad.fulfill()
        }
        wait(for: [good, bad], timeout: 60)
        XCTAssertEqual(order, ["good", "bad"])

        // A cached line comes straight back.
        let cached = expectation(description: "cached")
        client.synthesize(SpeechRequest(text: "I couldn't sleep.", voice: "am_michael", speed: 1.1)) {
            XCTAssertNotNil(try? $0.get())
            cached.fulfill()
        }
        wait(for: [cached], timeout: 1)
    }

    func testNotesGetTheirOwnRecordings() {
        let plain = SpeechRequest(text: "Go.", voice: "walter", speed: 1)
        var angry = plain
        angry.note = "angrily"
        XCTAssertNotEqual(plain.fileName, angry.fileName)
        // Lines recorded before notes existed are still found.
        XCTAssertEqual(SpeechRequest(text: "Go.", voice: "af_heart", speed: 1).fileName, "af_heart-a022fdddd5a0b18-3.wav")
    }

    func testEnginesAreComplete() {
        for engine in VoiceEngine.allCases where engine != .mac {
            XCTAssertTrue(engine.voices.contains { $0.id == engine.narrator })
            XCTAssertEqual(Set(engine.voices.map(\.id)).count, engine.voices.count)
            XCTAssertNil(VoiceClient.installed(engine, in: URL(fileURLWithPath: "/nowhere"), helper: nil,
                                               cache: FileManager.default.temporaryDirectory))
        }
        XCTAssertTrue(VoiceEngine.qwen.voices.allSatisfy { !$0.description.isEmpty })
    }

    /// Runs against a real expressive model: EXPRESSIVE_DIR is the SceneReader
    /// folder it is installed in.
    func testRealExpressiveHelpers() throws {
        guard let dir = ProcessInfo.processInfo.environment["EXPRESSIVE_DIR"] else {
            throw XCTSkip("EXPRESSIVE_DIR is not set")
        }
        let helper = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("voices/expressive_server.py")
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("expressive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        for engine in [VoiceEngine.qwen, .ming] {
            guard let client = VoiceClient.installed(engine, in: URL(fileURLWithPath: dir), helper: helper, cache: cache)
            else { continue }
            let voice = engine.voices[1]
            let request = SpeechRequest(text: "You will do as I say.", voice: voice.id, speed: 1,
                                        note: "near weeping with hurt anger", description: voice.description)
            XCTAssertEqual(client.missing([request]), 1)
            let spoken = expectation(description: engine.rawValue)
            client.synthesize(request) {
                switch $0 {
                case .success(let url): XCTAssertGreaterThan((try? Data(contentsOf: url))?.count ?? 0, 40_000)
                case .failure(let error): XCTFail("\(engine): \(error)")
                }
                spoken.fulfill()
            }
            wait(for: [spoken], timeout: 90)
            XCTAssertEqual(client.missing([request]), 0)
            client.shutDown()
        }
    }

    func testBrokenInstallReportsFailure() {
        let nowhere = URL(fileURLWithPath: "/usr/bin/false")
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("kokoro-none")
        let client = VoiceClient(python: nowhere, script: nowhere, arguments: [], cache: cache)
        let failed = expectation(description: "failure")
        client.synthesize(SpeechRequest(text: "x", voice: "af_heart", speed: 1)) {
            if case .success = $0 { XCTFail("expected a failure") }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 10)
    }
}
