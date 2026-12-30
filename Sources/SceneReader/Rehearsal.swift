import Foundation
import SceneReaderCore

/// Runs one scene: speaks the partners' lines and listens for mine.
@MainActor
final class Rehearsal: ObservableObject {

    struct Options {
        var cuesOnly: Bool
        var readDirections: Bool
        var hideMyLines: Bool
        /// How long before the end of a partner's line I can cut in, in
        /// seconds, or nil if I can't.
        var cutInWindow: Double?
        var strictness: Double
        var rate: Double
        /// Tell me afterwards how my lines came across.
        var givesFeedback = false
    }

    /// A line of mine as I said it.
    struct Take {
        let recording: URL
        let sound: TakeSound
        var heard: HeardTone?
        var isJudged = false
    }

    enum Phase: Equatable { case starting, partner, mine, paused, finished }

    @Published private(set) var phase = Phase.starting
    @Published private(set) var index = 0
    @Published private(set) var heard = LineMatcher.Result.empty
    @Published private(set) var transcript = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var problem: String?
    @Published private(set) var revealed = false
    /// The partner has nearly finished and I may start my line.
    @Published private(set) var canCutIn = false
    /// The partner's line is still being recorded.
    @Published private(set) var isWaiting = false
    /// My latest take of each line, by element id. Deleted when I leave.
    @Published private(set) var takes: [Int: Take] = [:]

    let scene: ScriptScene
    let me: String
    let options: Options
    /// What I wrote for myself, by element id.
    let ownNotes: [Int: String]
    /// Indices into `scene.elements` that this run plays, in order.
    let playlist: [Int]

    private let voices: [String: (voice: String, pitch: Float)]
    /// How to say each line, by element id.
    private let notes: [Int: String]
    /// How names sound, by name.
    private let sounds: [String: String]
    /// Hears how I say my lines, if it is installed and wanted.
    private let tone: ToneClient?
    /// Other ways to say the replies to my lines, by element id and how I sound.
    private let reactions: [Int: [Emotion: String]]
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SceneReader-takes-\(UUID().uuidString)")
    private let speaker = Speaker()
    private let listener = Listener()
    private var matcher = LineMatcher(line: "")
    private var microphoneReady = false
    /// Changes whenever the current line changes, to ignore late callbacks.
    private var turn = 0
    private var advanceTimer: DispatchWorkItem?

    private var cutInWatch: Task<Void, Never>?
    /// The partner's line, when listening began while it was being spoken.
    private var cue: String?
    /// The microphone last heard the partner, so I'm not wearing headphones.
    private var hearsPartner = false

    init(scene: ScriptScene, me: String, voices: [String: (voice: String, pitch: Float)],
         notes: [Int: String] = [:], ownNotes: [Int: String] = [:], sounds: [String: String] = [:],
         tone: ToneClient? = nil, reactions: [Int: [Emotion: String]] = [:], options: Options) {
        self.scene = scene
        self.me = me
        self.voices = voices
        self.notes = notes
        self.ownNotes = ownNotes
        self.tone = tone
        self.reactions = tone == nil ? [:] : reactions
        self.sounds = sounds
        self.options = options

        let elements = scene.elements
        if options.cuesOnly {
            // Each of my lines, preceded by the line spoken just before it.
            var keep = Set<Int>()
            var previous: Int?
            for (i, element) in elements.enumerated() where element.kind == .dialogue {
                if element.speaker == me {
                    keep.insert(i)
                    if let previous { keep.insert(previous) }
                }
                previous = i
            }
            playlist = keep.sorted()
        } else {
            playlist = elements.indices.filter { elements[$0].kind == .dialogue || options.readDirections }
        }

        listener.keepsTakes = tone != nil
        speaker.onProblem = { [weak self] message in
            MainActor.assumeIsolated { self?.problem = message }
        }
        speaker.onWaiting = { [weak self] waiting in
            MainActor.assumeIsolated {
                if self?.isWaiting != waiting { self?.isWaiting = waiting }
            }
        }
        listener.onTranscript = { [weak self] text in
            MainActor.assumeIsolated { self?.hear(text) }
        }
        listener.onLevel = { [weak self] value in
            MainActor.assumeIsolated { self?.level = value }
        }
        listener.onProblem = { [weak self] message in
            MainActor.assumeIsolated { self?.problem = message }
        }
    }

    var currentElement: Int? { playlist.indices.contains(index) ? playlist[index] : nil }

    func start(at element: Int) {
        let first = playlist.firstIndex { $0 >= element } ?? 0
        index = first
        prepareVoices(from: first)
        Task {
            if let denied = await Listener.requestPermissions() {
                problem = denied + " You can still practise by pressing Space after each line."
            } else {
                do {
                    try listener.startEngine()
                    microphoneReady = true
                } catch {
                    problem = error.localizedDescription
                }
            }
            // The user may have left while the permission prompt was up.
            guard phase == .starting else {
                if phase == .finished { listener.stopEngine() }
                return
            }
            play(first)
        }
    }

    /// Generates natural voices ahead of time: the partners' lines from here
    /// on, then the earlier ones, then mine for "Line!".
    private func prepareVoices(from position: Int) {
        guard let client = NaturalVoices.client else { return }
        let ordered = (playlist[position...] + playlist[..<position]).map { scene.elements[$0] }
        let lines = ordered.filter { $0.speaker != me } + ordered.filter { $0.speaker == me }
        // The replies that depend on me come last: without them, there is
        // still the usual one.
        client.prefetch(lines.flatMap { requests(for: $0, note: notes[$0.id]) } + ordered.flatMap { element in
            (reactions[element.id] ?? [:]).sorted { $0.key.rawValue < $1.key.rawValue }
                .flatMap { requests(for: element, note: $0.value) }
        })
    }

    private func requests(for element: ScriptElement, note: String?) -> [SpeechRequest] {
        guard let voice = voices[element.speaker ?? ""]?.voice, voice.hasPrefix(NaturalVoices.prefix) else { return [] }
        return NaturalVoices.requests(for: Pronunciation.apply(sounds, to: element.spoken), voice: voice,
                                      rate: options.rate, note: note)
    }

    // MARK: - How I sound

    /// Keeps what I just said, if I said most of my line. Call before moving on.
    private func keepTake() -> (id: Int, take: Take)? {
        guard tone != nil, phase == .mine, let i = currentElement, matcher.words.count > 0,
              heard.heard.count * 2 >= matcher.words.count else { return nil }
        let (samples, rate) = listener.currentTake()
        guard let (speech, sound) = TakeSound.measure(samples, rate: rate, words: heard.heard.count) else { return nil }
        let id = scene.elements[i].id
        let file = folder.appendingPathComponent("\(id)-\(turn).wav")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? TakeSound.wav(samples[speech], rate: rate).write(to: file)) != nil else { return nil }
        let take = Take(recording: file, sound: sound)
        takes[id] = take
        return (id, take)
    }

    /// Judges a take, and calls back once: when that is done, or when it takes
    /// so long that my partner would seem to hesitate.
    private func judge(_ id: Int, _ take: Take, then reply: @escaping (Emotion?) -> Void) {
        var hasReplied = false
        func answer(_ feeling: Emotion?) {
            guard !hasReplied else { return }
            hasReplied = true
            reply(feeling)
        }
        tone?.listen(to: take.recording) { [weak self] heard in
            DispatchQueue.main.async {
                if self?.takes[id]?.recording == take.recording {
                    self?.takes[id]?.heard = heard
                    self?.takes[id]?.isJudged = true
                }
                answer(heard?.feeling)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { answer(nil) }
    }

    /// The note for a reply to a line that sounded a certain way. Only a reply
    /// that is ready will do, as waiting for one would spoil the scene.
    private func note(for element: ScriptElement, after feeling: Emotion?) -> String? {
        if let feeling, let other = reactions[element.id]?[feeling], let client = NaturalVoices.client {
            let lines = requests(for: element, note: other)
            if !lines.isEmpty, client.missing(lines) == 0 { return other }
        }
        return notes[element.id]
    }

    private func leaveLine() {
        turn += 1
        advanceTimer?.cancel()
        advanceTimer = nil
        stopWatching()
        cue = nil
        speaker.stop()
        listener.endListening()
        level = 0
    }

    private func play(_ position: Int) {
        let said = keepTake()
        leaveLine()
        heard = .empty
        transcript = ""
        revealed = false
        guard playlist.indices.contains(position) else {
            if let said { judge(said.id, said.take) { _ in } }
            phase = .finished
            return
        }
        index = position
        let element = scene.elements[playlist[position]]
        guard element.speaker != me else {
            if let said { judge(said.id, said.take) { _ in } }
            listen(to: element)
            return
        }
        phase = .partner
        let current = turn
        if let said, reactions[element.id] != nil {
            judge(said.id, said.take) { [weak self] feeling in
                guard let self, current == self.turn else { return }
                self.speak(element, note: self.note(for: element, after: feeling))
            }
        } else {
            if let said { judge(said.id, said.take) { _ in } }
            speak(element, note: notes[element.id])
        }
    }

    private func speak(_ element: ScriptElement, note: String?) {
        // The empty name is the narrator, who reads stage directions.
        let voice = voices[element.speaker ?? ""]
        let current = turn
        speaker.speak(Pronunciation.apply(sounds, to: element.spoken), voice: voice?.voice, pitch: voice?.pitch ?? 1,
                      rate: options.rate, note: note) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.turn else { return }
                // If I may already be speaking, keep listening without a
                // break. Otherwise start afresh, clear of the partner's voice.
                if self.cue != nil, !self.hearsPartner { self.takeOver() } else { self.play(self.index + 1) }
            }
        }
        watchForCutIn(cue: element.spoken)
    }

    // MARK: - Cutting in

    /// Starts listening shortly before the partner finishes, if I'm next.
    private func watchForCutIn(cue: String) {
        guard let window = options.cutInWindow, microphoneReady, playlist.indices.contains(index + 1) else { return }
        let next = scene.elements[playlist[index + 1]]
        guard next.speaker == me else { return }
        cutInWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.05))
                guard !Task.isCancelled, let self else { return }
                guard let left = self.speaker.remainingTime, left <= window else { continue }
                self.matcher = LineMatcher(line: next.spoken)
                self.cue = cue
                self.canCutIn = true
                self.listener.beginListening(hints: self.hints)
                return
            }
        }
    }

    private func stopWatching() {
        cutInWatch?.cancel()
        cutInWatch = nil
        canCutIn = false
    }

    /// My line begins now, with whatever I have already said of it.
    private func takeOver() {
        turn += 1
        stopWatching()
        speaker.stop()
        // What came before was my partner, if I'm not wearing headphones.
        if hearsPartner { listener.trimTake(toLast: 1.5) }
        let said = transcript
        transcript = ""
        index += 1
        phase = .mine
        hear(said)
    }

    private func listen(to element: ScriptElement) {
        phase = .mine
        matcher = LineMatcher(line: element.spoken)
        guard microphoneReady else { return }
        listener.beginListening(hints: hints)
    }

    private var hints: [String] {
        Array(matcher.words.map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count > 3 }.prefix(100))
    }

    private func hear(_ text: String) {
        if phase == .partner, let cue {
            transcript = text
            hearsPartner = LineMatcher.isEcho(text, of: cue)
            if matcher.entrance(in: text, over: cue) != nil { takeOver() }
            return
        }
        guard phase == .mine else { return }
        let text = cue.map { matcher.removing(cue: $0, from: text) } ?? text
        guard text != transcript else { return }
        transcript = text
        heard = matcher.match(text)
        advanceTimer?.cancel()
        guard let quiet = matcher.quietNeeded(heard, threshold: options.strictness) else { return }
        let current = turn
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.turn else { return }
                self.play(self.index + 1)
            }
        }
        advanceTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + quiet, execute: work)
    }

    // MARK: - Controls

    func next() {
        guard phase != .finished, phase != .starting else { return }
        play(index + 1)
    }

    func back() {
        guard phase != .starting else { return }
        play(max(0, (phase == .finished ? playlist.count : index) - 1))
    }

    /// Hear the line before mine again.
    func repeatCue() {
        guard phase == .mine || phase == .paused else { return }
        play(max(0, index - 1))
    }

    func jump(to element: Int) {
        guard phase != .starting, let position = playlist.firstIndex(of: element) else { return }
        play(position)
    }

    func restart() {
        guard phase != .starting else { return }
        play(0)
    }

    func togglePause() {
        if phase == .paused {
            play(index)
        } else if phase == .partner || phase == .mine {
            leaveLine()
            phase = .paused
        }
    }

    /// Show my line and read it to me, then listen again.
    func prompt() {
        guard phase == .mine, let i = currentElement else { return }
        let element = scene.elements[i]
        leaveLine()
        revealed = true
        heard = .empty
        transcript = ""
        phase = .partner
        let current = turn
        let voice = voices[me]
        speaker.speak(Pronunciation.apply(sounds, to: element.spoken), voice: voice?.voice, pitch: voice?.pitch ?? 1,
                      rate: options.rate, note: notes[element.id]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.turn else { return }
                self.listen(to: element)
            }
        }
    }

    func shutDown() {
        leaveLine()
        phase = .finished
        listener.stopEngine()
        NaturalVoices.client?.prefetch([])
        try? FileManager.default.removeItem(at: folder)
    }
}
