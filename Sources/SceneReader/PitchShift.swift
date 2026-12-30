import AVFoundation

/// Makes a recorded voice higher or lower without changing how fast it speaks.
enum PitchShift {
    /// How far a voice can go, in semitones. Beyond this it sounds unnatural.
    static let range = -6.0...6.0

    static func multiplier(semitones: Double) -> Float { Float(pow(2, semitones / 12)) }

    /// `file` as audio data at `pitch` times its own.
    static func render(_ file: URL, pitch: Float) throws -> Data {
        let source = try AVAudioFile(forReading: file)
        let format = source.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), shift = AVAudioUnitTimePitch()
        shift.pitch = 1200 * log2(pitch)
        engine.attach(player)
        engine.attach(shift)
        engine.connect(player, to: shift, format: format)
        engine.connect(shift, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(source, at: nil)
        player.play()

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("SceneReader-pitch-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: output) }
        // The effect starts late by this much, which would sound like hesitation.
        var early = AVAudioFramePosition(shift.latency * format.sampleRate)
        // A little longer, so that the last sound isn't cut off.
        var left = source.length + AVAudioFramePosition(format.sampleRate * 0.05)
        do {
            // Closed at the end of this scope, which completes the file.
            let result = try AVAudioFile(forWriting: output, settings: source.fileFormat.settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else {
                throw CocoaError(.fileReadUnknown)
            }
            while left > 0 {
                let count = early > 0 ? min(early, 4096) : min(left, 4096)
                guard try engine.renderOffline(AVAudioFrameCount(count), to: buffer) == .success else {
                    throw CocoaError(.fileReadUnknown)
                }
                if early > 0 {
                    early -= count
                } else {
                    try result.write(from: buffer)
                    left -= count
                }
            }
        }
        return try Data(contentsOf: output)
    }
}
