import AVFoundation
import SceneReaderCore
import Speech

/// Microphone and speech recognition. Call from the main thread; callbacks
/// arrive on the main thread.
final class Listener {
    var onTranscript: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onProblem: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?  // guarded by lock
    /// Used instead of `request` where the Mac has it.
    private var transcriber: LiveTranscriber?  // guarded by lock
    private(set) static var hasSteadyTranscriber = false
    private var lastLevel: Float = 0  // audio thread only
    /// What was said since listening began, when `keepsTakes`.
    private var take: [Float] = []  // guarded by lock
    private var takeRate = 0.0  // guarded by lock
    private var isTaking = false  // guarded by lock
    var keepsTakes = false {
        didSet {
            // Also from the middle of a line.
            lock.lock()
            isTaking = keepsTakes && listening
            lock.unlock()
        }
    }
    private var task: SFSpeechRecognitionTask?
    private var accumulator = TranscriptAccumulator()
    private var generation = 0
    private var failures = 0
    private var hints: [String] = []
    private var listening = false
    private var running = false
    private var observer: NSObjectProtocol?

    static func requestPermissions() async -> String? {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { hasSteadyTranscriber = await SteadyTranscriber.isReady() }
        #endif
        if !hasSteadyTranscriber {
            let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard speech == .authorized else {
                return "Speech recognition is off. Allow Scene Reader in System Settings → Privacy & Security → Speech Recognition."
            }
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            return "Microphone access is off. Allow Scene Reader in System Settings → Privacy & Security → Microphone."
        }
        return nil
    }

    /// The engine stays on for the whole rehearsal so that the first word of a
    /// line is not lost while it starts.
    func startEngine() throws {
        guard !running else { return }
        try startAudio()
        running = true
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // Headphones plugged in or removed.
            guard let self, self.running else { return }
            self.stopAudio()
            do { try self.startAudio() } catch { self.onProblem?(error.localizedDescription) }
            // The audio format may have changed, so start a new request.
            if self.listening {
                self.accumulator.commit()
                self.setTranscriber(nil)?.stop()
                self.setRequest(nil)?.endAudio()
                self.task?.cancel()
                self.startRecognition()
            }
        }
    }

    private func startAudio() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "SceneReader", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No microphone was found."])
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.receive(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func stopAudio() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    func stopEngine() {
        endListening()
        guard running else { return }
        running = false
        if let observer { NotificationCenter.default.removeObserver(observer) }
        stopAudio()
    }

    /// Runs on the audio thread.
    private func receive(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let active = request, steady = transcriber
        if isTaking, let samples = buffer.floatChannelData?[0] {
            let rate = buffer.format.sampleRate
            // Another microphone, or more than a long speech: start over.
            if rate != takeRate || Double(take.count) > rate * 120 { take.removeAll(keepingCapacity: true) }
            takeRate = rate
            take.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        }
        lock.unlock()
        guard active != nil || steady != nil else { return }
        active?.append(buffer)
        steady?.append(buffer)

        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let level = min(1, (sum / Float(buffer.frameLength)).squareRoot() * 12)
        // Only redraw the meter for visible changes.
        guard abs(level - lastLevel) > 0.05 else { return }
        lastLevel = level
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    /// `hints` are words from the expected line, which helps with names and
    /// old-fashioned language.
    func beginListening(hints: [String]) {
        endListening()
        listening = true
        failures = 0
        self.hints = hints
        accumulator.reset()
        lock.lock()
        take = []
        isTaking = keepsTakes
        lock.unlock()
        startRecognition()
    }

    /// Everything heard since listening began.
    func currentTake() -> (samples: [Float], rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (take, takeRate)
    }

    /// The last moments of that. A copy, so that the audio thread never has to
    /// make one of the whole take.
    func recentTake(seconds: Double) -> (samples: [Float], rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (Array(take.suffix(Int(takeRate * seconds))), takeRate)
    }

    /// Forgets all but the last moments, when a partner was speaking before me.
    func trimTake(toLast seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        take.removeFirst(max(0, take.count - Int(takeRate * seconds)))
    }

    func endListening() {
        listening = false
        lock.lock()
        isTaking = false
        lock.unlock()
        generation += 1
        setTranscriber(nil)?.stop()
        setRequest(nil)?.endAudio()
        task?.cancel()
        task = nil
    }

    @discardableResult
    private func setRequest(_ new: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        defer { lock.unlock() }
        let old = request
        request = new
        return old
    }

    @discardableResult
    private func setTranscriber(_ new: LiveTranscriber?) -> LiveTranscriber? {
        lock.lock()
        defer { lock.unlock() }
        let old = transcriber
        transcriber = new
        return old
    }

    private func startRecognition() {
        #if compiler(>=6.2)
        if #available(macOS 26, *), Self.hasSteadyTranscriber {
            generation += 1
            let id = generation
            setTranscriber(SteadyTranscriber(hints: hints) { [weak self] text in
                guard let self, id == self.generation, self.listening, !text.isEmpty else { return }
                self.failures = 0
                self.accumulator.replace(text)
                self.onTranscript?(self.accumulator.text)
            } ended: { [weak self] error in
                guard let self, id == self.generation, self.listening else { return }
                self.setTranscriber(nil)
                self.restart(id: id, after: error)
            })
            return
        }
        #endif
        guard let recognizer, recognizer.isAvailable else {
            onProblem?("Speech recognition isn't available. Turn on Dictation in System Settings → Keyboard.")
            return
        }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.shouldReportPartialResults = true
        new.taskHint = .dictation
        new.contextualStrings = hints
        // Keeps audio on this Mac whenever the model is installed.
        new.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        setRequest(new)

        generation += 1
        let id = generation
        task = recognizer.recognitionTask(with: new) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            // Comes with the last result before a pause.
            let ends = result?.speechRecognitionMetadata != nil
            DispatchQueue.main.async {
                self?.handle(id: id, text: text, ends: ends, isFinal: isFinal, error: error)
            }
        }
    }

    private func handle(id: Int, text: String?, ends: Bool, isFinal: Bool, error: Error?) {
        guard id == generation, listening else { return }
        if let text, !text.isEmpty {
            failures = 0
            accumulator.update(text, ends: ends)
            onTranscript?(accumulator.text)
        }
        guard isFinal || error != nil else { return }

        setRequest(nil)
        // 1110: no speech detected
        restart(id: id, after: (error as NSError?)?.code == 1110 ? nil : error)
    }

    /// The recognizer gave up (often after silence): starts a fresh one.
    private func restart(id: Int, after error: Error?) {
        accumulator.commit()
        if let error {
            failures += 1
            if failures >= 4 {
                onProblem?("Speech recognition keeps failing: \(error.localizedDescription) Check that Dictation is on in System Settings → Keyboard.")
                return
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.listening, id == self.generation else { return }
            self.startRecognition()
        }
    }
}
