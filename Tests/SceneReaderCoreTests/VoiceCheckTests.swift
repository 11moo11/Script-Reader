import XCTest
@testable import SceneReaderCore

final class VoiceCheckTests: XCTestCase {
    private let rate = 48000.0

    /// A buzz like a voice, whose pitch swings by `swing` semitones either way.
    private func voice(_ hertz: Double, swing: Double = 0, volume: Float = 0.2, seconds: Double = 2) -> [Float] {
        var phase = 0.0
        return (0..<Int(seconds * rate)).map { i in
            phase += hertz * pow(2, swing * sin(Double(i) / rate * 6) / 12) / rate
            return volume * Float((1...5).reduce(0.0) { $0 + sin(2 * .pi * phase * Double($1)) / Double($1) }) / 2
        }
    }

    private func shape(_ samples: [Float], pace: Double = 3) -> VoiceShape {
        VoiceShape(sound: TakeSound(level: -20, pace: pace), speech: samples[...], rate: rate)
    }

    func testFindsPitch() throws {
        for hertz in [90.0, 140, 220, 330] {
            XCTAssertEqual(try XCTUnwrap(shape(voice(hertz)).pitch), hertz, accuracy: hertz * 0.03)
        }
        XCTAssertLessThan(shape(voice(140)).range, 1)
        XCTAssertGreaterThan(shape(voice(140, swing: 4)).range, 5)
        XCTAssertNil(shape([Float](repeating: 0, count: 48000)).pitch)
    }

    func testMicrophone() throws {
        let quiet = [Float](repeating: 0.0005, count: 24000)
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck(voice(140) + quiet, rate: rate)).isGood)
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck(voice(140, volume: 0.001) + quiet, rate: rate)).remark.hasPrefix("Very quiet"))
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck(voice(140, volume: 3).map { max(-1, min(1, $0)) } + quiet, rate: rate)).remark.hasPrefix("Too loud"))
        let noise = (0..<24000).map { _ in Float.random(in: -0.1...0.1) }
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck(voice(140) + noise, rate: rate)).remark.contains("background noise"))
        XCTAssertNil(MicrophoneCheck([], rate: rate))
    }

    func testWhoseFault() {
        func shape(_ level: Double, _ pace: Double, _ pitch: Double) -> VoiceShape {
            VoiceShape(sound: TakeSound(level: level, pace: pace), pitch: pitch, range: 5)
        }
        let plain = shape(-25, 3, 140), even = HeardTone(scores: [.neutral: 0.9])
        let same = FeelingCheck(aim: .angry, heard: even, shape: shape(-24, 3.1, 142), plain: plain)
        XCTAssertEqual(same.verdict, .tooPlain)
        let changed = FeelingCheck(aim: .angry, heard: even, shape: shape(-18, 4, 180), plain: plain)
        XCTAssertEqual(changed.verdict, .missed)
        XCTAssertEqual(changed.changes, ["louder", "faster", "higher"])
        XCTAssertEqual(changed.remark, "Louder, faster and higher than your plain reading, so you did change it. The reader heard even.")
        let heard = FeelingCheck(aim: .angry, heard: HeardTone(scores: [.angry: 0.9]), shape: shape(-24, 3, 140), plain: plain)
        XCTAssertEqual(heard.verdict, .heard)

        XCTAssertNil(FeelingCheck.summary([heard, heard]))
        XCTAssertTrue(FeelingCheck.summary([heard, heard, same])!.contains("works well"))
        XCTAssertTrue(FeelingCheck.summary([changed, changed, same])!.contains("your own ear"))
        XCTAssertTrue(FeelingCheck.summary([same, same, changed])!.contains("go further"))
    }

    /// Bursts of voice with gaps, in a room whose echo takes `echo` seconds to fade by 60 dB.
    private func room(echo: Double, noise: Float = 0.0003) throws -> MicrophoneCheck {
        let tone = voice(140, seconds: 3)
        var level: Float = 0
        let fade = echo > 0 ? Float(pow(10, -3 / (echo * rate))) : 0
        let samples = tone.indices.map { i -> Float in
            // Ends with a second of quiet, as a recording does.
            level = (i / 7200) % 2 == 0 && i < 96000 ? 1 : level * (echo > 0 ? fade : 0.997)
            return tone[i] * level + Float.random(in: -noise...noise)
        }
        return try XCTUnwrap(MicrophoneCheck(samples, rate: rate))
    }

    func testRoom() throws {
        let dry = try room(echo: 0), hall = try room(echo: 0.8), loud = try room(echo: 0, noise: 0.15)
        XCTAssertNil(MicrophoneCheck.roomProblem([]))
        XCTAssertNil(MicrophoneCheck.roomProblem([dry, dry, dry]))
        XCTAssertNil(MicrophoneCheck.roomProblem([hall, hall]), "too few to tell")
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck.roomProblem([hall, hall, hall])).contains("echoey"))
        XCTAssertTrue(try XCTUnwrap(MicrophoneCheck.roomProblem([dry, loud])).contains("noisy"))
    }
}
