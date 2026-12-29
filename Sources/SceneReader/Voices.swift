import AVFoundation
import SceneReaderCore

struct Voice: Identifiable, Equatable {
    let id: String
    let name: String
    let language: String
    let gender: Gender
    /// 3 premium, 2 enhanced, 1 standard.
    let quality: Int

    var label: String {
        let extra = quality == 3 ? ", Premium" : quality == 2 ? ", Enhanced" : ""
        return "\(name) (\(language)\(extra))"
    }
}

enum VoiceCatalog {
    private static let knownFemale = ["samantha", "karen", "moira", "tessa", "ava", "allison",
                                      "susan", "zoe", "kate", "serena", "fiona", "veena"]
    private static let knownMale = ["daniel", "alex", "rishi", "tom", "oliver", "aaron", "evan",
                                    "nathan", "fred", "arthur", "lee"]

    /// English voices installed on this Mac, best first, without the joke and
    /// robot voices.
    static func english() -> [Voice] {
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
    /// possible. Shared voices get a different pitch.
    static func assign(_ characters: [(name: String, gender: Gender)], from voices: [Voice])
        -> [String: (voice: String, pitch: Float)] {
        var used: [String: Int] = [:]
        var result: [String: (voice: String, pitch: Float)] = [:]
        for character in characters {
            var pool = voices.filter { $0.gender == character.gender }
            if pool.isEmpty { pool = voices }
            // `pool` is ordered best first, so ties go to the better voice.
            guard let voice = pool.min(by: { used[$0.id, default: 0] < used[$1.id, default: 0] }) else { continue }
            let pitches: [Float] = [1.0, 0.88, 1.12, 0.8, 1.2]
            result[character.name] = (voice.id, pitches[used[voice.id, default: 0] % pitches.count])
            used[voice.id, default: 0] += 1
        }
        return result
    }
}

/// Speaks one piece of text at a time with the system voices.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var completion: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// `rate` is relative to normal speed (1.0).
    func speak(_ text: String, voice: String?, pitch: Float = 1, rate: Double = 1,
               completion: (() -> Void)? = nil) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        if let voice { utterance.voice = AVSpeechSynthesisVoice(identifier: voice) }
        utterance.pitchMultiplier = pitch
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        current = utterance
        self.completion = completion
        synthesizer.speak(utterance)
    }

    func stop() {
        current = nil
        completion = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, utterance === self.current else { return }
            let done = self.completion
            self.current = nil
            self.completion = nil
            done?()
        }
    }
}
