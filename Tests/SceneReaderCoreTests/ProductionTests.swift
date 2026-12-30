import XCTest
@testable import SceneReaderCore

final class ProductionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("productions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func make(_ path: String, bytes: Int = 1) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }

    func testTitles() {
        func title(_ file: String, _ embedded: String? = nil) -> String {
            Production.title(fileName: file, embedded: embedded)
        }
        XCTAssertEqual(title("Wait Until Dark", "Wait until dark"), "Wait Until Dark")
        XCTAssertEqual(title("ineversawanother00rasp_2", "I never saw another butterfly : a play"),
                       "I Never Saw Another Butterfly")
        XCTAssertEqual(title("WaitUntilDark"), "Wait Until Dark")
        XCTAssertEqual(title("death_of_a_salesman_script"), "Death of a Salesman")
        XCTAssertEqual(title("OUR TOWN (1)"), "Our Town")
        XCTAssertEqual(title("hamlet"), "Hamlet")
        XCTAssertEqual(title("12 Angry Men"), "12 Angry Men")
        XCTAssertEqual(title("Script"), "Script")
        XCTAssertEqual(title("scan0001x", "Microsoft Word - final.doc"), "Scan0001x")
    }

    func testFindsScriptsInSubfolders() throws {
        for path in ["Hamlet.pdf", "Shows/Our Town.PDF", "notes.txt", ".hidden.pdf", "a/b/c/Too Deep.pdf"] { try make(path) }
        XCTAssertEqual(Production.scripts(in: folder).map(\.lastPathComponent), ["Hamlet.pdf", "Our Town.PDF"])
        XCTAssertEqual(Production.scripts(in: folder, limit: 1).count, 1)
        XCTAssertEqual(Production.scripts(in: folder.appendingPathComponent("gone")), [])
    }

    func testRemovingEngines() throws {
        let cache = folder.appendingPathComponent("cache")
        for path in ["kokoro/model", "expressive/venv/python", "expressive/models/qwen/model",
                     "expressive/models/ming/model", "expressive/models/references/walter-1.wav",
                     "expressive/models/references/US_Emma-1.wav",
                     "cache/walter-1.wav", "cache/US_Emma-1.wav", "cache/af_heart-1.wav"] { try make(path, bytes: 50) }
        XCTAssertEqual(VoiceStorage.size(of: .qwen, in: folder), 50)
        XCTAssertNil(VoiceStorage.size(of: .mac, in: folder))

        try VoiceStorage.remove(.qwen, in: folder, cache: cache)
        XCTAssertNil(VoiceStorage.size(of: .qwen, in: folder))
        for gone in ["cache/walter-1.wav", "expressive/models/references/walter-1.wav"] { XCTAssertFalse(exists(gone)) }
        for kept in ["expressive/venv/python", "expressive/models/ming/model", "kokoro/model", "cache/US_Emma-1.wav",
                     "expressive/models/references/US_Emma-1.wav", "cache/af_heart-1.wav"] { XCTAssertTrue(exists(kept)) }

        try VoiceStorage.remove(.ming, in: folder, cache: cache)
        XCTAssertFalse(exists("expressive"))
        XCTAssertTrue(exists("kokoro/model"))
        try VoiceStorage.remove(.kokoro, in: folder, cache: cache)
        XCTAssertFalse(exists("kokoro"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path), [])
        // Removing what isn't there is fine.
        try VoiceStorage.remove(.kokoro, in: folder, cache: cache)
    }
}
