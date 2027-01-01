import AVFoundation
import SceneReaderCore

struct Voice: Identifiable, Equatable {
    let id: String
    let name: String
    let language: String
    let gender: Gender
    /// 4 natural, 3 premium, 2 enhanced, 1 standard.
    let quality: Int
    var isChild = false

    var isNatural: Bool { id.hasPrefix(NaturalVoices.prefix) }

    var label: String {
        if isNatural { return "\(name) (\(language), natural)" }
        let extra = quality == 3 ? ", Premium" : quality == 2 ? ", Enhanced" : ""
        return "\(name) (\(language)\(extra))"
    }
}

/// The voices of the engine chosen in Settings, if it is installed.
enum NaturalVoices {
    private(set) static var engine = VoiceEngine.kokoro
    private(set) static var client: VoiceClient?
    static var prefix: String { engine.rawValue + ":" }

    private static let support = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SceneReader")
    private static let cache = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SceneReader/voices")

    private static func find(_ engine: VoiceEngine) -> VoiceClient? {
        VoiceClient.installed(
            engine, in: support,
            helper: Bundle.main.resourceURL?.appendingPathComponent("voices/expressive_server.py"), cache: cache)
    }

    static func isInstalled(_ engine: VoiceEngine) -> Bool { engine == .mac || find(engine) != nil }

    static var installed: [VoiceEngine] { VoiceEngine.allCases.filter(isInstalled) }

    static func size(of engine: VoiceEngine) -> Int64? { VoiceStorage.size(of: engine, in: support) }

    static func delete(_ engine: VoiceEngine) throws { try VoiceStorage.remove(engine, in: support, cache: cache) }

    // MARK: The listener, which hears how I say my lines

    static var hasListener: Bool { findListener() != nil }
    static var listenerSize: Int64? { VoiceStorage.size(of: VoiceStorage.listener(in: support)) }
    static func deleteListener() throws { try VoiceStorage.removeListener(in: support) }

    static func findListener() -> ToneClient? {
        ToneClient.installed(in: support, helper: Bundle.main.resourceURL?.appendingPathComponent("voices/tone_server.py"))
    }

    /// Switches engine, freeing the memory the last one used.
    static func use(_ new: VoiceEngine) {
        if new != engine {
            client?.shutDown()
            client = nil
            engine = new
        }
        if client == nil { client = find(new) }
        client?.warmUp()
    }

    /// The pieces a speech is generated in.
    static func requests(for text: String, voice: String, rate: Double, note: String?) -> [SpeechRequest] {
        let name = String(voice.dropFirst(prefix.count))
        guard engine.takesDirection else {
            return SpeechRequest.chunks(text).map { SpeechRequest(text: $0, voice: name, speed: rate) }
        }
        // Long pieces keep the feeling going. Speed is changed when playing,
        // so moving the slider doesn't mean recording everything again.
        let description = engine.voices.first { $0.id == name }?.description ?? ""
        return SpeechRequest.chunks(text, limit: 320, shortStart: false).map {
            SpeechRequest(text: $0, voice: name, speed: 1, note: note ?? "", description: description)
        }
    }

    static var voices: [Voice] {
        guard client != nil else { return [] }
        return engine.voices.map {
            Voice(id: prefix + $0.id, name: $0.name, language: $0.isBritish ? "en-GB" : "en-US",
                  gender: $0.gender, quality: 4, isChild: $0.isChild)
        }
    }
}

enum VoiceCatalog {
    private static let knownFemale = ["samantha", "karen", "moira", "tessa", "ava", "allison",
                                      "susan", "zoe", "kate", "serena", "fiona", "veena"]
    private static let knownMale = ["daniel", "alex", "rishi", "tom", "oliver", "aaron", "evan",
                                    "nathan", "fred", "arthur", "lee"]

    /// Natural voices if installed, then the Mac's own.
    static func all() -> [Voice] {
        NaturalVoices.voices + system()
    }

    /// English voices installed on this Mac, best first, without the joke and
    /// robot voices.
    private static func system() -> [Voice] {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        let natural = all.filter { voice in
            if voice.identifier.contains("eloquence") { return false }
            if voice.identifier.hasPrefix("com.apple.speech.synthesis.voice") { return false }
            if voice.voiceTraits.contains(.isNoveltyVoice) { return false }
            return true
        }
        let preferred = Locale.preferredLanguages.first ?? "en-US"
        return (natural.isEmpty ? all : natural).map(describe).sorted {
            if $0.quality != $1.quality { return $0.quality > $1.quality }
            if ($0.language == preferred) != ($1.language == preferred) { return $0.language == preferred }
            return $0.name < $1.name
        }
    }

    private static func describe(_ v: AVSpeechSynthesisVoice) -> Voice {
        let gender: Gender
        switch v.gender {
        case .female: gender = .female
        case .male: gender = .male
        default:
            let n = v.name.lowercased()
            gender = knownFemale.contains(where: { n.hasPrefix($0) }) ? .female
                : knownMale.contains(where: { n.hasPrefix($0) }) ? .male : .unknown
        }
        let quality: Int
        switch v.quality {
        case .premium: quality = 3
        case .enhanced: quality = 2
        default: quality = 1
        }
        // Enhanced voices include the quality in their name already.
        let name = v.name.replacingOccurrences(of: " (Enhanced)", with: "")
            .replacingOccurrences(of: " (Premium)", with: "")
        return Voice(id: v.identifier, name: name, language: v.language, gender: gender, quality: quality)
    }

    /// Gives each character a voice of the right gender, sharing as little as
    /// possible. Shared system voices get a different pitch.
    static func assign(_ characters: [(name: String, gender: Gender)], from voices: [Voice])
        -> [String: (voice: String, pitch: Float)] {
        let natural = voices.filter(\.isNatural)
        let source = natural.isEmpty ? voices : natural
        var used: [String: Int] = [:]
        var result: [String: (voice: String, pitch: Float)] = [:]
        for character in characters {
            // "Child II" gets a child's voice, and nobody else does.
            let isChild = character.name.lowercased().split(separator: " ")
                .contains { ["child", "boy", "girl", "kid"].contains($0) }
            let ages = source.filter { $0.isChild == isChild }
            let age = ages.isEmpty ? source : ages
            var pool = age.filter { $0.gender == character.gender }
            if pool.isEmpty { pool = age }
            // `pool` is ordered best first, so ties go to the better voice.
            guard let voice = pool.min(by: { used[$0.id, default: 0] < used[$1.id, default: 0] }) else { continue }
            // A natural voice is best left as it is, unless the user says otherwise.
            let pitches: [Float] = voice.isNatural ? [1] : [1.0, 0.95, 1.05]
            result[character.name] = (voice.id, pitches[used[voice.id, default: 0] % pitches.count])
            used[voice.id, default: 0] += 1
        }
        return result
    }
}

/// Speaks one piece of text at a time, with a natural or a system voice.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    var onProblem: ((String) -> Void)?
    /// The next line is still being recorded, so there will be a pause.
    var onWaiting: ((Bool) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var player: AVAudioPlayer?
    private var remaining: [SpeechRequest] = []
    private var completion: (() -> Void)?
    private var playing: SpeechRequest?
    private var rate = 1.0
    private var pitch: Float = 1
    /// Where the system voice has got to.
    private var spokenTo = 0
    /// Changes on every stop, to ignore audio that arrives too late.
    private var turn = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// `rate` is relative to normal speed (1.0), and `pitch` to the voice's own.
    func speak(_ text: String, voice: String?, pitch: Float = 1, rate: Double = 1, note: String? = nil,
               completion: (() -> Void)? = nil) {
        stop()
        InterfaceSounds.endTuning()
        self.completion = completion
        if let voice, voice.hasPrefix(NaturalVoices.prefix), NaturalVoices.client != nil {
            remaining = NaturalVoices.requests(for: text, voice: voice, rate: rate, note: note)
            self.rate = NaturalVoices.engine.takesDirection ? rate : 1
            self.pitch = pitch
            playNext()
        } else {
            speakWithSystem(text, voice: voice, pitch: pitch, rate: rate)
        }
    }

    func stop() {
        turn += 1
        onWaiting?(false)
        current = nil
        completion = nil
        remaining = []
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Roughly how many seconds of the current speech are left, once it has started.
    var remainingTime: TimeInterval? {
        if let player, let playing, player.duration > 0 {
            let pace = player.duration / Double(max(1, playing.text.count))
            return (max(0, player.duration - player.currentTime)
                + pace * Double(remaining.reduce(0) { $0 + $1.text.count })) / rate
        }
        if let current, spokenTo > 0 {
            let speed = Double(current.rate / AVSpeechUtteranceDefaultSpeechRate)
            return Double(current.speechString.utf16.count - spokenTo) * 0.065 / max(0.1, speed)
        }
        return nil
    }

    private func speakWithSystem(_ text: String, voice: String?, pitch: Float, rate: Double) {
        let utterance = AVSpeechUtterance(string: text)
        if let voice { utterance.voice = AVSpeechSynthesisVoice(identifier: voice) }
        utterance.pitchMultiplier = pitch
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        spokenTo = 0
        current = utterance
        synthesizer.speak(utterance)
    }

    private func playNext() {
        guard let client = NaturalVoices.client, !remaining.isEmpty else {
            finish()
            return
        }
        let request = remaining.removeFirst()
        let requested = turn
        if client.missing([request]) > 0 { onWaiting?(true) }
        let pitch = pitch
        client.synthesize(request) { [weak self] result in
            // Not on the client's queue, which has the next lines to record.
            DispatchQueue.global(qos: .userInitiated).async {
                let sound = result.flatMap { file in Result { try Self.player(for: file, pitch: pitch) } }
                DispatchQueue.main.async { self?.play(sound, of: request, turn: requested) }
            }
        }
    }

    /// The pitch is changed when playing, so that nothing is recorded again.
    private static func player(for file: URL, pitch: Float) throws -> AVAudioPlayer {
        guard pitch != 1, let shifted = try? PitchShift.render(file, pitch: pitch) else {
            return try AVAudioPlayer(contentsOf: file)
        }
        return try AVAudioPlayer(data: shifted)
    }

    private func play(_ sound: Result<AVAudioPlayer, Error>, of request: SpeechRequest, turn requested: Int) {
        guard requested == turn else { return }
        onWaiting?(false)
        do {
            let player = try sound.get()
            player.delegate = self
            player.enableRate = true
            player.rate = Float(rate)
            self.player = player
            playing = request
            guard player.play() else { throw VoiceError(message: "The audio wouldn't play.") }
            // Get the next sentence ready while this one plays.
            if let next = remaining.first { NaturalVoices.client?.synthesize(next) { _ in } }
        } catch {
            // Carry on with the Mac's voice rather than stalling the scene.
            onProblem?(error.localizedDescription)
            let rest = ([request] + remaining).map(\.text).joined(separator: " ")
            remaining = []
            speakWithSystem(rest, voice: nil, pitch: pitch, rate: request.speed * rate)
        }
    }

    private func finish() {
        let done = completion
        current = nil
        completion = nil
        done?()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                           utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, utterance === self.current else { return }
            self.spokenTo = NSMaxRange(range)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, utterance === self.current else { return }
            self.finish()
        }
    }

    func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, finished === self.player else { return }
            self.player = nil
            self.playNext()
        }
    }
}
