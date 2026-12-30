import AVFoundation
import Speech

/// Turns speech into text as it is spoken. Created anew for each line; audio
/// given while it gets ready is not lost.
protocol LiveTranscriber: AnyObject {
    /// Safe to call from the audio thread.
    func append(_ buffer: AVAudioPCMBuffer)
    func stop()
}

#if compiler(>=6.2)
/// Apple's recognizer since macOS 26. It tells words that are settled from
/// guesses, and carries on through pauses of any length.
@available(macOS 26, *)
final class SteadyTranscriber: LiveTranscriber {
    private static let locale = Locale(identifier: "en_US")

    /// Whether the model is on this Mac already. Nothing is downloaded.
    static func isReady() async -> Bool {
        guard await DictationTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == "en-US" }) else { return false }
        let missing = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber()])
        return missing == nil
    }

    private static func transcriber() -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [],
                             reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
    }

    private let audio: AsyncStream<AVAudioPCMBuffer>
    private let feed: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var work: Task<Void, Never>?

    /// Calls back on the main thread, with everything heard so far. `ended` comes at most once, and not after `stop`.
    init(hints: [String], heard: @escaping (String) -> Void, ended: @escaping (Error?) -> Void) {
        (audio, feed) = AsyncStream.makeStream()
        let audio = audio
        work = Task.detached(priority: .userInitiated) {
            do {
                try await Self.run(audio, hints: hints) { text in
                    await MainActor.run { if !Task.isCancelled { heard(text) } }
                }
                await MainActor.run { if !Task.isCancelled { ended(nil) } }
            } catch {
                await MainActor.run { if !Task.isCancelled { ended(error) } }
            }
        }
    }

    deinit { stop() }

    func append(_ buffer: AVAudioPCMBuffer) {
        // The audio system reuses its buffers. One microphone channel is enough.
        guard let from = buffer.floatChannelData?[0],
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), buffer.frameLength > 0 else { return }
        copy.frameLength = buffer.frameLength
        copy.floatChannelData![0].update(from: from, count: Int(buffer.frameLength))
        feed.yield(copy)
    }

    func stop() {
        feed.finish()
        work?.cancel()
    }

    private static func run(_ audio: AsyncStream<AVAudioPCMBuffer>, hints: [String],
                            heard: @escaping (String) async -> Void) async throws {
        let transcriber = transcriber()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw CocoaError(.featureUnsupported)
        }
        // Kept in memory, so that the next line starts at once.
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try await analyzer.setContext(context)
        }
        let (input, send) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.start(inputSequence: input)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    var settled = ""
                    for try await result in transcriber.results {
                        let text = String(result.text.characters)
                        if result.isFinal { settled += text }
                        await heard(result.isFinal ? settled : settled + text)
                    }
                }
                group.addTask {
                    defer { send.finish() }
                    var converter: AVAudioConverter?
                    for await buffer in audio {
                        if converter == nil {
                            converter = AVAudioConverter(from: buffer.format, to: format)
                            converter?.primeMethod = .none
                        }
                        let size = Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate
                        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size) + 32) else { continue }
                        var isGiven = false
                        converter.convert(to: output, error: nil) { _, status in
                            status.pointee = isGiven ? .noDataNow : .haveData
                            defer { isGiven = true }
                            return isGiven ? nil : buffer
                        }
                        if output.frameLength > 0 { send.yield(AnalyzerInput(buffer: output)) }
                    }
                    guard !Task.isCancelled else { return }
                    send.finish()
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }
                try await group.waitForAll()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
        if Task.isCancelled { await analyzer.cancelAndFinishNow() }
    }
}
#endif
