import Foundation

/// How clearly the microphone picks up a voice.
public struct MicrophoneCheck: Equatable {
    /// Decibels below the loudest a microphone can record.
    public let speech: Double
    public let background: Double
    /// Share of the recording that was too loud to record.
    public let clipped: Double

    public init?(_ samples: [Float], rate: Double) {
        let frame = max(1, Int(rate * 0.02))
        let levels = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start -> Double in
            var sum: Float = 0
            for i in start..<(start + frame) { sum += samples[i] * samples[i] }
            return 20 * log10(max(1e-5, Double((sum / Float(frame)).squareRoot())))
        }.sorted()
        guard levels.count >= 25 else { return nil }
        speech = levels[Int(Double(levels.count - 1) * 0.85)]
        background = levels[Int(Double(levels.count - 1) * 0.05)]
        clipped = Double(samples.filter { abs($0) >= 0.99 }.count) / Double(samples.count)
    }

    public var isGood: Bool { problem == nil }
    public var remark: String { problem ?? "The microphone hears you clearly." }

    private var problem: String? {
        if speech < -50 { return "Very quiet. Move closer, or raise the input volume in System Settings → Sound → Input." }
        if clipped > 0.001 { return "Too loud, so it distorts. Move back, or lower the input volume in System Settings → Sound → Input." }
        if speech - background < 15 { return "There's a lot of background noise. Try a quieter spot, or move closer." }
        return nil
    }
}

/// What can be measured of how a line was said. Unlike a feeling, this is no guess.
public struct VoiceShape: Equatable {
    public let sound: TakeSound
    /// The middle pitch in hertz, and how far the voice moves around it in semitones.
    public let pitch: Double?
    public let range: Double

    public init(sound: TakeSound, pitch: Double?, range: Double) {
        self.sound = sound
        self.pitch = pitch
        self.range = range
    }

    public init(sound: TakeSound, speech: ArraySlice<Float>, rate: Double) {
        let pitches = Self.pitches(speech, rate: rate).sorted()
        guard pitches.count >= 10 else {
            self.init(sound: sound, pitch: nil, range: 0)
            return
        }
        func at(_ share: Double) -> Double { pitches[Int(Double(pitches.count - 1) * share)] }
        // Without the extremes, which are often mistakes.
        self.init(sound: sound, pitch: at(0.5), range: 12 * log2(at(0.9) / at(0.1)))
    }

    /// The pitch of each moment that has one.
    private static func pitches(_ speech: ArraySlice<Float>, rate: Double) -> [Double] {
        // 8 kHz is plenty for a voice's pitch, and much quicker.
        let step = max(1, Int(rate / 8000)), low = rate / Double(step)
        let x = stride(from: speech.startIndex, to: speech.endIndex - step + 1, by: step).map { start in
            speech[start..<(start + step)].reduce(0, +) / Float(step)
        }
        let window = Int(low * 0.04), shortest = Int(low / 400), longest = Int(low / 65)
        func energy(_ at: Int) -> Float { (0..<window).reduce(0) { $0 + x[at + $1] * x[at + $1] } }
        let starts = Array(stride(from: 0, to: x.count - window - longest, by: window / 2))
        let energies = starts.map(energy)
        let floor = (energies.max() ?? 0) * 0.01
        return zip(starts, energies).compactMap { start, own in
            guard own > floor, own > 0 else { return nil }
            var matches: [Float] = []
            for lag in shortest...longest {
                var product: Float = 0, other: Float = 0
                for i in 0..<window {
                    let b = x[start + i + lag]
                    product += x[start + i] * b
                    other += b * b
                }
                matches.append(product / max(1e-9, (own * other).squareRoot()))
            }
            // The first peak nearly as good as the best: later ones are octaves down.
            guard let best = matches.max(), best > 0.8 else { return nil }
            for i in 1..<(matches.count - 1) where matches[i] >= best * 0.93 && matches[i] >= matches[i - 1] && matches[i] >= matches[i + 1] {
                return low / Double(shortest + i)
            }
            return nil
        }
    }

    /// What anyone would hear change since `plain`: "louder", "faster".
    public func changes(from plain: VoiceShape) -> [String] {
        var words: [String] = []
        func compare(_ difference: Double, _ enough: Double, _ more: String, _ less: String) {
            if difference >= enough { words.append(more) } else if difference <= -enough { words.append(less) }
        }
        compare(sound.level - plain.sound.level, 3, "louder", "quieter")
        compare(log(max(0.1, sound.pace) / max(0.1, plain.sound.pace)), log(1.18), "faster", "slower")
        if let pitch, let before = plain.pitch {
            compare(12 * log2(pitch / before), 1.5, "higher", "lower")
            compare(range - plain.range, 2.5, "more varied", "flatter")
        }
        return words
    }
}

/// One feeling tried out: did the listener hear it, and if not, whose fault was it?
public struct FeelingCheck: Equatable {
    public enum Verdict: Equatable {
        case heard
        /// My voice changed, so the listener missed it or took it for something else.
        case missed
        /// I sounded much as I do when I'm not acting.
        case tooPlain
    }

    public let verdict: Verdict
    public let changes: [String]
    public let remark: String

    public init(aim: Emotion, heard: HeardTone?, shape: VoiceShape, plain: VoiceShape) {
        changes = shape.changes(from: plain)
        verdict = heard?.feeling == aim ? .heard : changes.isEmpty ? .tooPlain : .missed
        let change = changes.isEmpty ? "About the same as your plain reading"
            
            : changes.inWords.capitalizedFirst + " than your plain reading"
        let guess = heard?.feeling.map { $0 == .neutral ? "even" : $0.rawValue } ?? "nothing clear"
        switch verdict {
        case .heard: remark = "The reader heard it. \(change)."
        case .missed: remark = "\(change), so you did change it. The reader heard \(guess)."
        case .tooPlain: remark = "\(change). The reader heard \(guess). Try going further."
        }
    }

    /// What several of them add up to.
    public static func summary(_ checks: [FeelingCheck]) -> String? {
        guard checks.count >= 3 else { return nil }
        func number(_ verdict: Verdict) -> Int { checks.filter { $0.verdict == verdict }.count }
        let heard = "The reader caught \(number(.heard)) of \(checks.count). "
        if number(.heard) * 3 >= checks.count * 2 { return heard + "It works well on your voice." }
        if number(.missed) >= number(.tooPlain) {
            return heard + "Your voice changed on most of the others, so don't take its word over your own ear."
        }
        return heard + "Most of the others sounded close to your plain reading, so there's room to go further."
    }
}

private extension [String] {
    var inWords: String { count < 2 ? joined() : dropLast().joined(separator: ", ") + " and " + self[count - 1] }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
