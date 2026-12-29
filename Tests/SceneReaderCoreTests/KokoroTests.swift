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
        let client = try XCTUnwrap(KokoroClient.installed(in: URL(fileURLWithPath: dir), cache: cache))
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

    func testBrokenInstallReportsFailure() {
        let nowhere = URL(fileURLWithPath: "/usr/bin/false")
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("kokoro-none")
        let client = KokoroClient(python: nowhere, script: nowhere, models: nowhere, cache: cache)
        let failed = expectation(description: "failure")
        client.synthesize(SpeechRequest(text: "x", voice: "af_heart", speed: 1)) {
            if case .success = $0 { XCTFail("expected a failure") }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 10)
    }
}
