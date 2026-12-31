import AVFoundation
import SceneReaderCore

/// Plays the sounds that the stage directions ask for, under the voices.
@MainActor
final class SoundBoard {
    /// How loud a sound is by itself, under a partner, and while I speak and
    /// the microphone listens.
    enum Level: Float { case alone = 0.9, underPartner = 0.35, underMe = 0.15 }

    private var playing: [StageSound: AVAudioPlayer] = [:]

    static func file(for sound: StageSound) -> URL? {
        Bundle.main.url(forResource: sound.rawValue, withExtension: "m4a", subdirectory: "effects")
    }

    /// The sounds this copy of the app has.
    static let available = Set(StageSound.allCases.filter { file(for: $0) != nil })

    /// Starts sounds, one shortly after the other, and returns how long an actor would let them be heard
    /// before speaking, in seconds.
    @discardableResult
    func play(_ sounds: [StageSound]) -> Double {
        playing = playing.filter { $0.value.isPlaying }
        var start = 0.0, pause = 0.0
        for sound in sounds {
            // The train that is still going by is the same train.
            guard playing[sound] == nil, let file = Self.file(for: sound), let player = try? AVAudioPlayer(contentsOf: file) else { continue }
            player.volume = Level.alone.rawValue
            player.play(atTime: player.deviceCurrentTime + start)
            playing[sound] = player
            start += min(player.duration, 1.8)
            pause = min(start, 4)
        }
        return pause
    }

    func fade(to level: Level) {
        for player in playing.values { player.setVolume(level.rawValue, fadeDuration: 0.6) }
    }

    func stop() {
        for player in playing.values { player.stop() }
        playing = [:]
    }
}
