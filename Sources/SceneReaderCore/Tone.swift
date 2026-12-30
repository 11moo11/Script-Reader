import Foundation

/// What can be measured of a recorded line without understanding it.
public struct TakeSound: Equatable {
    /// Average loudness while speaking, in decibels.
    public let level: Double
    /// Words a second.
    public let pace: Double

    public init(level: Double, pace: Double) {
        self.level = level
        self.pace = pace
    }

    /// Finds the speech in a recording and measures it, or nil if there is none.
    public static func measure(_ samples: [Float], rate: Double, words: Int) -> (speech: Range<Int>, sound: TakeSound)? {
        let frame = max(1, Int(rate * 0.02))
        let levels = stride(from: 0, to: samples.count - frame + 1, by: frame).map { start -> Float in
            var sum: Float = 0
            for i in start..<(start + frame) { sum += samples[i] * samples[i] }
            return (sum / Float(frame)).squareRoot()
        }
        // A single click is no speech, so compare with the loud end, not the peak.
        let sorted = levels.sorted()
        guard !sorted.isEmpty else { return nil }
        let floor = max(0.002, sorted[Int(Double(sorted.count - 1) * 0.95)] * 0.12)
        let spoken = levels.indices.filter { levels[$0] >= floor }
        guard spoken.count >= 10, let first = spoken.first, let last = spoken.last else { return nil }
        let pad = Int(rate * 0.1)
        let speech = max(0, first * frame - pad)..<min(samples.count, (last + 1) * frame + pad)
        let level = spoken.reduce(0.0) { $0 + 20 * log10(Double(levels[$1])) } / Double(spoken.count)
        let seconds = Double((last - first + 1) * frame) / rate
        return (speech, TakeSound(level: level, pace: Double(words) / seconds))
    }

    /// The middle of several lines: how I usually sound. Nil for too few.
    public static func usual(_ sounds: [TakeSound]) -> TakeSound? {
        guard sounds.count >= 3 else { return nil }
        return TakeSound(level: sounds.map(\.level).sorted()[sounds.count / 2],
                         pace: sounds.map(\.pace).sorted()[sounds.count / 2])
    }

    /// A 16-bit mono WAV file.
    public static func wav(_ samples: ArraySlice<Float>, rate: Double) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2), hertz = UInt32(rate)
        data.append(contentsOf: "RIFF".utf8); add(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(hertz); add(hertz * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: "data".utf8); add(size)
        for sample in samples { add(Int16(max(-1, min(1, sample)) * 32767)) }
        return data
    }
}

/// How the listening model heard a line. It also answers "other" and
/// "unknown", which leave little for the feelings.
public struct HeardTone: Equatable {
    public let scores: [Emotion: Double]

    public init(scores: [Emotion: Double]) { self.scores = scores }

    /// The feeling that came across, if one clearly did.
    public var feeling: Emotion? { scores.first { $0.value >= 0.6 }?.key }

    /// What to say about a line that nothing was asked of.
    public static func remark(_ heard: HeardTone?) -> String {
        switch heard?.feeling {
        case nil: return "No clear feeling."
        case .neutral?: return "Sounded fairly even."
        case let feeling?: return "Came across as \(feeling.rawValue)."
        }
    }
}

/// How a line sounds while it is being said. Single readings of the last few
/// seconds jump about, so each one only moves the picture part of the way.
public struct LiveTone: Equatable {
    /// How much of a line each reading should hear, in seconds.
    public static let window = 4.0

    private var scores: [Emotion: Double]?

    public init() {}

    /// A whole line, once it has been judged. Nil if that didn't work.
    public init(_ heard: HeardTone?) { scores = heard?.scores ?? [:] }

    public mutating func add(_ heard: HeardTone) {
        guard let old = scores else { return scores = heard.scores }
        scores = Dictionary(uniqueKeysWithValues: Emotion.allCases.map {
            ($0, ((old[$0] ?? 0) + (heard.scores[$0] ?? 0)) / 2)
        })
    }

    private var strongest: (feeling: Emotion, score: Double)? {
        Emotion.allCases.filter { $0 != .neutral }.map { ($0, scores?[$0] ?? 0) }.max { $0.1 < $1.1 }
    }

    /// The feeling to show, even if there is only a little of it.
    public var feeling: Emotion? {
        guard let scores else { return nil }
        if let strongest, strongest.score >= 0.2 { return strongest.feeling }
        return (scores[.neutral] ?? 0) >= 0.4 ? .neutral : nil
    }

    public var words: String {
        guard scores != nil else { return "Listening…" }
        switch feeling {
        case nil: return "Hard to read"
        case .neutral?: return "Even"
        case let feeling?: return (strongest?.score ?? 0) >= 0.5 ? feeling.rawValue.capitalized : "Slightly \(feeling.rawValue)"
        }
    }
}

/// Whether a line came across the way its note asks.
public struct ToneReview: Equatable {
    public enum Verdict { case match, different, unsure }

    public let verdict: Verdict
    public let remark: String

    private static let quiet = ["quiet", "soft", "whisper", "murmur", "mutter", "gentl", "tender", "hushed"]
    private static let loud = ["loud", "shout", "yell", "scream", "raising", "calling"]
    private static let slow = ["slow", "halting", "hesita", "measured"]
    private static let fast = ["fast", "quick", "hurried", "urgent", "breathless", "rushed"]

    /// `usual` is how I sound on my other lines: a quiet line is only quiet by comparison.
    public init(note: String, heard: HeardTone?, sound: TakeSound, usual: TakeSound?) {
        var verdicts: [Verdict] = [], remarks: [String] = []
        func says(_ stems: [String]) -> Bool {
            Emotion.words(in: note).contains { word in stems.contains(where: word.hasPrefix) }
        }
        func compare(_ difference: Double, enough: Double, wantsMore: Bool, _ more: String, _ less: String, _ same: String) {
            let isMore = difference >= enough, isLess = difference <= -enough
            verdicts.append((wantsMore ? isMore : isLess) ? .match : .different)
            remarks.append((isMore ? more : isLess ? less : same) + " your other lines.")
        }

        let wanted = Emotion.named(in: note)
        switch heard?.feeling {
        case nil:
            if wanted != nil { verdicts.append(.unsure); remarks.append("The feeling wasn't clear.") }
        case .neutral?:
            // The model misses restrained acting, so this is no verdict.
            if wanted != nil { verdicts.append(.unsure) }
            remarks.append("Sounded fairly even. That may be right if you're holding it in.")
        case let feeling?:
            if let wanted { verdicts.append(feeling == wanted ? .match : .different) }
            remarks.append("Came across as \(feeling.rawValue).")
        }
        if let usual {
            if says(Self.quiet) || says(Self.loud) {
                compare(sound.level - usual.level, enough: 2.5, wantsMore: says(Self.loud),
                        "Louder than", "Quieter than", "About as loud as")
            }
            if says(Self.slow) || says(Self.fast) {
                compare(sound.pace / max(0.1, usual.pace) - 1, enough: 0.15, wantsMore: says(Self.fast),
                        "Faster than", "Slower than", "About as fast as")
            }
        }
        if verdicts.isEmpty { remarks.append("This note can't be judged by ear.") }
        verdict = verdicts.contains(.different) ? .different : verdicts.contains(.match) ? .match : .unsure
        remark = remarks.joined(separator: " ")
    }
}

/// Runs the helper that hears the feeling in a recording.
public final class ToneClient {
    public typealias Completion = (HeardTone?) -> Void

    private let python: URL, script: URL, model: URL
    // Everything below is confined to `queue`.
    private let queue = DispatchQueue(label: "tone")
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var waiting: [Int: Completion] = [:]
    private var nextID = 0
    private var crashes = 0

    public init(python: URL, script: URL, model: URL) {
        (self.python, self.script, self.model) = (python, script, model)
        signal(SIGPIPE, SIG_IGN)
    }

    public static func installed(in root: URL, helper: URL?) -> ToneClient? {
        let python = root.appendingPathComponent("expressive/venv/bin/python")
        let model = VoiceStorage.listener(in: root)
        guard let helper, [python, helper, model.appendingPathComponent("complete")]
            .allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return ToneClient(python: python, script: helper, model: model)
    }

    public func warmUp() { queue.async { self.launchIfNeeded() } }

    /// Calls back on a background queue, with nil if it couldn't tell.
    public func listen(to recording: URL, completion: @escaping Completion) {
        queue.async {
            self.launchIfNeeded()
            guard let input = self.input else { return completion(nil) }
            self.nextID += 1
            self.waiting[self.nextID] = completion
            do {
                var data = try JSONSerialization.data(withJSONObject: ["id": self.nextID, "audio": recording.path])
                data.append(0x0A)
                try input.write(contentsOf: data)
            } catch { self.stopped() }
        }
    }

    public func shutDown() {
        queue.sync {
            try? input?.close()
            input = nil
            process = nil
            let left = waiting.values
            waiting = [:]
            left.forEach { $0(nil) }
        }
    }

    private func launchIfNeeded() {
        guard process == nil, crashes < 2 else { return }
        let new = Process(), toHelper = Pipe(), fromHelper = Pipe()
        new.executableURL = python
        new.arguments = [script.path, model.path]
        new.standardInput = toHelper
        new.standardOutput = fromHelper
        new.standardError = FileHandle.nullDevice
        buffer = Data()
        fromHelper.fileHandleForReading.readabilityHandler = { [weak self, weak new] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.queue.async {
                guard let self, let new, self.process === new else { return }
                if data.isEmpty { self.stopped() } else { self.receive(data) }
            }
        }
        do {
            try new.run()
            process = new
            input = toHelper.fileHandleForWriting
        } catch { crashes += 1 }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            guard let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let id = reply["id"] as? Int, let completion = waiting.removeValue(forKey: id) else { continue }
            crashes = 0
            completion((reply["scores"] as? [String: Double]).map { scores in
                HeardTone(scores: Dictionary(uniqueKeysWithValues: scores.compactMap { name, score in
                    Emotion(rawValue: name).map { ($0, score) }
                }))
            })
        }
    }

    private func stopped() {
        process = nil
        input = nil
        crashes += 1
        let left = waiting.values
        waiting = [:]
        left.forEach { $0(nil) }
    }
}
