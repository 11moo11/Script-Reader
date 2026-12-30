import XCTest
@testable import SceneReaderCore

final class CoverPaletteTests: XCTestCase {
    private func cover(_ parts: [([UInt8], Int)]) -> [UInt8] {
        parts.flatMap { colour, count in Array(repeating: colour + [255], count: count).flatMap { $0 } }
    }

    func testFindsThreeColours() throws {
        let palette = try XCTUnwrap(CoverPalette(pixels: cover([([20, 30, 80], 700), ([240, 235, 220], 250), ([220, 40, 30], 50)])))
        XCTAssertLessThan(palette.primary.distance(to: RGB(20 / 255, 30 / 255, 80 / 255)), 0.01)
        XCTAssertLessThan(palette.secondary.distance(to: RGB(240 / 255, 235 / 255, 220 / 255)), 0.01)
        XCTAssertLessThan(try XCTUnwrap(palette.accent).distance(to: RGB(220 / 255, 40 / 255, 30 / 255)), 0.01)
    }

    func testGreyCoversHaveNoAccent() throws {
        XCTAssertNil(try XCTUnwrap(CoverPalette(pixels: cover([([255, 255, 255], 900), ([10, 10, 10], 100)]))).accent)
        XCTAssertNil(CoverPalette(pixels: []))
    }

    func testReachesALuminance() {
        for colour in [RGB(0, 0, 0), RGB(1, 1, 1), RGB(0, 0, 1), RGB(0.9, 0.8, 0.1), RGB(0.2, 0, 0)] {
            for range in [0.14...0.18, 0.4...0.6, 0.01...0.02] {
                let result = colour.with(luminance: range)
                XCTAssertGreaterThanOrEqual(result.luminance, range.lowerBound - 0.001)
                XCTAssertLessThanOrEqual(result.luminance, range.upperBound + 0.001)
            }
        }
    }
}

final class LineSearchTests: XCTestCase {
    private func found(_ query: String, _ text: String) -> [String] {
        LineSearch(query).ranges(in: text).map { String(text[$0]) }
    }

    func testIgnoresCaseAndPunctuation() {
        XCTAssertEqual(found("dont wait", "Don't—wait! DON’T, wait."), ["Don't—wait", "DON’T, wait"])
        XCTAssertEqual(found("hanus", "Hanuš is gone."), ["Hanuš"])
        XCTAssertEqual(found("tomor", "Tomorrow?"), ["Tomor"])
        XCTAssertEqual(found("  ?! ", "Tomorrow?"), [])
        XCTAssertEqual(found("cafés", "Cafe"), [])
    }

    func testFindsLinesInOrder() {
        let script = ScriptParser.parse("""
        ACT ONE
        NORA: Where were you yesterday?
        HELMER: I was at the bank.
        NORA: The bank is closed.
        HELMER: Not to me.
        """.components(separatedBy: .newlines).map { SourceLine($0) })
        let lines = LineSearch("the bank").lines(in: LineSearch.Index(script)).map { hit in
            script.scenes[hit.scene].elements.first { $0.id == hit.line }!.speaker
        }
        XCTAssertEqual(lines, ["Helmer", "Nora"])
    }
}
