import Foundation

/// The English voices of the Kokoro speech model, best sounding first
/// (following the model author's own grades).
public struct KokoroVoice: Equatable {
    public let id: String
    public let name: String
    public let gender: Gender
    public var isBritish: Bool { id.hasPrefix("b") }

    public static let all: [KokoroVoice] = [
        ("af_heart", "Heart"), ("am_michael", "Michael"), ("af_bella", "Bella"),
        ("am_fenrir", "Fenrir"), ("bf_emma", "Emma"), ("bm_george", "George"),
        ("af_sarah", "Sarah"), ("am_puck", "Puck"), ("af_kore", "Kore"),
        ("bm_fable", "Fable"), ("af_aoede", "Aoede"), ("am_echo", "Echo"),
        ("bf_isabella", "Isabella"), ("am_eric", "Eric"), ("af_nova", "Nova"),
        ("bm_lewis", "Lewis"), ("af_alloy", "Alloy"), ("am_liam", "Liam"),
        ("bm_daniel", "Daniel"), ("af_sky", "Sky"), ("am_onyx", "Onyx"),
        ("bf_alice", "Alice"), ("am_adam", "Adam"), ("bf_lily", "Lily"),
        ("af_jessica", "Jessica"), ("af_river", "River"), ("af_nicole", "Nicole (whispery)"),
    ].map { id, name in
        KokoroVoice(id: id, name: name,
                    gender: id.dropFirst().hasPrefix("f") ? .female : .male)
    }
}

public struct SpeechRequest: Hashable {
    public var text: String
    public var voice: String
    public var speed: Double
    /// How to say it, for the engines that take direction.
    public var note: String
    /// What the voice is like, for the engine that invents it from words.
    public var description: String

    public init(text: String, voice: String, speed: Double, note: String = "", description: String = "") {
        self.text = text
        self.voice = voice
        self.speed = speed
        self.note = note
        self.description = description
    }

    /// Which of the voice's recordings to start from. Only voices invented
    /// from words have more than one.
    var mood: Emotion? { description.isEmpty ? nil : Emotion.mood(in: note) }

    /// The same request always gets the same file name (FNV-1a).
    var fileName: String {
        var hash: UInt64 = 0xcbf29ce484222325
        let direction = note.isEmpty && description.isEmpty ? "" : "|\(note)|\(description)" + (mood.map { "|\($0.rawValue)" } ?? "")
        for byte in "\(voice)|\(String(format: "%.2f", speed))|\(text)\(direction)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return "\(voice)-\(String(hash, radix: 16))-\(text.utf8.count).wav"
    }

    /// Splits a long speech at sentence ends, so that playing can begin before
    /// the whole speech has been generated.
    public static func chunks(_ text: String, limit: Int = 220, shortStart: Bool = true) -> [String] {
        var sentences: [String] = []
        var current = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            current += current.isEmpty ? String(word) : " " + word
            if let last = word.last(where: { !"\"')]”’".contains($0) }), ".!?;:—".contains(last) {
                sentences.append(current)
                current = ""
            }
        }
        if !current.isEmpty { sentences.append(current) }

        var chunks: [String] = []
        for sentence in sentences {
            // Keep the first chunk short: the listener is waiting for it.
            let room = chunks.count == 1 && shortStart ? limit / 2 : limit
            if let last = chunks.last, last.count + sentence.count + 1 <= room {
                chunks[chunks.count - 1] = last + " " + sentence
            } else {
                chunks.append(sentence)
            }
        }
        return chunks
    }
}

public struct VoiceError: LocalizedError {
    public let message: String
    public init(message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Runs the Python helper that holds the voice model and caches what it makes.
public final class VoiceClient {
    public typealias Completion = (Result<URL, Error>) -> Void

    private struct Job {
        let request: SpeechRequest
        var completions: [Completion]
    }

    private let python: URL
    private let script: URL
    private let arguments: [String]
    private let cache: URL

    // Everything below is confined to `queue`.
    private let queue = DispatchQueue(label: "kokoro")
    private var pending: [Job] = []
    private var active: (id: Int, job: Job)?
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var ready = false
    private var nextID = 0
    private var crashes = 0

    public init(python: URL, script: URL, arguments: [String], cache: URL) {
        self.python = python
        self.script = script
        self.arguments = arguments
        self.cache = cache
        // Writing to a helper that has died must not kill the app.
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    /// An engine that `setup-voices.sh` installed under `root`, or nil if it
    /// hasn't. `helper` is the program that runs the expressive models.
    public static func installed(_ engine: VoiceEngine, in root: URL, helper: URL?, cache: URL) -> VoiceClient? {
        if engine == .kokoro { return installed(in: root.appendingPathComponent("kokoro"), cache: cache) }
        let python = root.appendingPathComponent("expressive/venv/bin/python")
        let model = root.appendingPathComponent("expressive/models/\(engine.rawValue)")
        guard engine.takesDirection, let helper,
              [python, helper, model.appendingPathComponent("complete")]
                .allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return VoiceClient(python: python, script: helper, arguments: [engine.rawValue, model.path], cache: cache)
    }

    /// Kokoro, or nil if it isn't in `directory`.
    public static func installed(in directory: URL, cache: URL) -> VoiceClient? {
        let python = directory.appendingPathComponent("venv/bin/python")
        let script = directory.appendingPathComponent("kokoro_server.py")
        let needed = [python, script,
                      directory.appendingPathComponent("kokoro-v1.0.onnx"),
                      directory.appendingPathComponent("voices-v1.0.bin")]
        guard needed.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return VoiceClient(python: python, script: script, arguments: [directory.path], cache: cache)
    }

    /// Loads the model ahead of the first line.
    public func warmUp() {
        queue.async { self.launchIfNeeded() }
    }

    /// The completion is called on a background queue.
    public func synthesize(_ request: SpeechRequest, completion: @escaping Completion) {
        queue.async { self.add(request, completion: completion) }
    }

    /// Generates lines in the background, in order, replacing any earlier list.
    public func prefetch(_ requests: [SpeechRequest]) {
        queue.async {
            self.pending.removeAll { $0.completions.isEmpty }
            for request in requests { self.add(request, completion: nil) }
        }
    }

    /// Whether anything is being generated or waiting for it.
    public var isBusy: Bool { queue.sync { active != nil || !pending.isEmpty } }

    /// How many of these have yet to be generated.
    public func missing(_ requests: [SpeechRequest]) -> Int {
        requests.filter { !FileManager.default.fileExists(atPath: file(for: $0).path) }.count
    }

    public func shutDown() {
        queue.sync {
            pending = []
            active = nil
            // The helper exits when its input closes.
            try? input?.close()
            input = nil
            process = nil
        }
    }

    private func file(for request: SpeechRequest) -> URL {
        cache.appendingPathComponent(request.fileName)
    }

    private func add(_ request: SpeechRequest, completion: Completion?) {
        let url = file(for: request)
        if FileManager.default.fileExists(atPath: url.path) {
            completion?(.success(url))
            return
        }
        if active?.job.request == request {
            if let completion { active?.job.completions.append(completion) }
            return
        }
        var job = Job(request: request, completions: [])
        if let i = pending.firstIndex(where: { $0.request == request }) {
            if completion == nil { return }
            job = pending.remove(at: i)
        }
        if let completion {
            // Someone is waiting: go ahead of the background work.
            job.completions.append(completion)
            let position = pending.firstIndex { $0.completions.isEmpty } ?? pending.count
            pending.insert(job, at: position)
        } else {
            pending.append(job)
        }
        sendNext()
    }

    private func sendNext() {
        guard active == nil, !pending.isEmpty else { return }
        launchIfNeeded()
        guard ready, let input else { return }
        let job = pending.removeFirst()
        nextID += 1
        active = (nextID, job)
        var message: [String: Any] = [
            "id": nextID, "text": job.request.text, "voice": job.request.voice,
            "speed": job.request.speed, "out": file(for: job.request).path,
            "note": job.request.note, "describe": job.request.description,
        ]
        message["emotion"] = Emotion.named(in: job.request.note)?.rawValue
        message["mood"] = job.request.mood?.rawValue
        do {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(0x0A)
            try input.write(contentsOf: data)
        } catch {
            stopped()
        }
    }

    private func launchIfNeeded() {
        guard process == nil else { return }
        if crashes >= 2 {
            fail(VoiceError(message: "The natural voices couldn't start. Install them again in Settings."))
            return
        }
        let new = Process()
        new.executableURL = python
        new.arguments = [script.path] + arguments
        let toHelper = Pipe(), fromHelper = Pipe()
        new.standardInput = toHelper
        new.standardOutput = fromHelper
        new.standardError = FileHandle.nullDevice
        buffer = Data()
        ready = false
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
        } catch {
            crashes += 1
            fail(error)
        }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<end])
            buffer = Data(buffer[buffer.index(after: end)...])
            guard let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            else { continue }
            if reply["ready"] != nil {
                ready = true
                crashes = 0
            } else if let current = active, reply["id"] as? Int == current.id {
                active = nil
                let result: Result<URL, Error> = reply["ok"] as? Bool == true
                    ? .success(file(for: current.job.request))
                    : .failure(VoiceError(message: reply["error"] as? String ?? "Voice generation failed."))
                current.job.completions.forEach { $0(result) }
            }
        }
        sendNext()
    }

    private func stopped() {
        process = nil
        input = nil
        ready = false
        crashes += 1
        fail(VoiceError(message: "The natural voice helper stopped unexpectedly."))
    }

    private func fail(_ error: Error) {
        let jobs = (active.map { [$0.job] } ?? []) + pending
        active = nil
        pending = []
        jobs.forEach { job in job.completions.forEach { $0(.failure(error)) } }
    }
}
