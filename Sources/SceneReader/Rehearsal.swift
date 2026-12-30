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
         notes: [Int: String] = [:], ownNotes: [Int: String] = [:], sounds: [String: String] = [:], options: Options) {
        self.scene = scene
        self.me = me
        self.voices = voices
        self.notes = notes
        self.ownNotes = ownNotes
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
        client.prefetch(lines.flatMap { element -> [SpeechRequest] in
            guard let voice = voices[element.speaker ?? ""]?.voice,
                  voice.hasPrefix(NaturalVoices.prefix) else { return [] }
            return NaturalVoices.requests(for: Pronunciation.apply(sounds, to: element.spoken), voice: voice, rate: options.rate,
                                          note: notes[element.id])
        })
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
        leaveLine()
        heard = .empty
        transcript = ""
        revealed = false
        guard playlist.indices.contains(position) else {
            phase = .finished
            return
        }
        index = position
        let element = scene.elements[playlist[position]]
        if element.speaker == me {
            listen(to: element)
        } else {
            phase = .partner
            // The empty name is the narrator, who reads stage directions.
            let voice = voices[element.speaker ?? ""]
            let current = turn
            speaker.speak(Pronunciation.apply(sounds, to: element.spoken), voice: voice?.voice, pitch: voice?.pitch ?? 1,
                          rate: options.rate, note: notes[element.id]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, current == self.turn else { return }
                    // If I may already be speaking, keep listening without a
                    // break. Otherwise start afresh, clear of the partner's voice.
                    if self.cue != nil, !self.hearsPartner { self.takeOver() } else { self.play(self.index + 1) }
                }
            }
            watchForCutIn(cue: element.spoken)
        }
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
    }
}
