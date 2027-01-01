import Foundation
import SceneReaderCore

/// Runs one scene: speaks the partners' lines and listens for mine.
@MainActor
final class Rehearsal: ObservableObject {

    struct Options {
        /// My lines and their cues, without the rest of the scene.
        var cuesOnly: Bool
        /// With `cuesOnly`: also what follows each of my lines, and word of
        /// when my part is over.
        var justMyLines = false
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
    /// Empty when I only watch.
    let me: String
    var isWatching: Bool { me.isEmpty }
    @Published private(set) var options: Options
    /// What I wrote for myself, by element id.
    let ownNotes: [Int: String]
    /// What I'm going for in my own lines, by element id.
    let aims: [Int: String]
    /// Indices into `scene.elements` that this run plays, in order.
    @Published private(set) var playlist: [Int]
    /// How I sound at this moment, while `showsTone`.
    let meter = ToneMeter()
    @Published private(set) var showsTone: Bool

    private let voices: [String: (voice: String, pitch: Float)]
    /// How to say each line, by element id.
    private let notes: [Int: String]
    /// How names sound, by name.
    private let sounds: [String: String]
    /// Hears how I say my lines, if it is installed.
    private var tone: ToneClient?
    /// Other ways to say the replies to my lines, by element id and how I sound.
    private let reactions: [Int: [Emotion: String]]
    /// Lines to record after these, of the part that comes next.
    private var later: [SpeechRequest] = []
    /// Keeps the screen on while I watch, as I touch nothing.
    private var awake: NSObjectProtocol?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SceneReader-takes-\(UUID().uuidString)")
    private let soundCues: [StageSound.Cue]
    private let soundBoard = SoundBoard()
    private let speaker = Speaker()
    private let listener = Listener()
    private var progress = LineProgress(line: "")
    private var matcher: LineMatcher { progress.matcher }
    private var microphoneReady = false
    /// Changes whenever the current line changes, to ignore late callbacks.
    private var turn = 0
    private var advanceTimer: DispatchWorkItem?

    private var cutInWatch: Task<Void, Never>?
    private var toneWatch: Task<Void, Never>?
    /// The partner's line, when listening began while it was being spoken.
    private var cue: String?
    /// The microphone last heard the partner, so I'm not wearing headphones.
    private var hearsPartner = false

    init(scene: ScriptScene, me: String, voices: [String: (voice: String, pitch: Float)],
         notes: [Int: String] = [:], ownNotes: [Int: String] = [:], aims: [Int: String] = [:],
         sounds: [String: String] = [:], tone: ToneClient? = nil, showsTone: Bool = false, reactions: [Int: [Emotion: String]] = [:],
         soundCues: [StageSound.Cue] = [], options: Options) {
        self.scene = scene
        self.me = me
        self.voices = voices
        self.notes = notes
        self.ownNotes = ownNotes
        self.aims = aims
        self.tone = tone
        self.showsTone = showsTone && tone != nil
        self.reactions = tone == nil ? [:] : reactions
        self.sounds = sounds
        self.soundCues = soundCues
        self.options = options

        playlist = Self.playlist(of: scene, for: me, options)

        listenForTone()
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

    private static func playlist(of scene: ScriptScene, for me: String, _ options: Options) -> [Int] {
        let elements = scene.elements
        if options.cuesOnly {
            return scene.myLines(as: me, replies: options.justMyLines)
        }
        return elements.indices.filter { elements[$0].kind == .dialogue || options.readDirections }
    }

    var currentElement: Int? { playlist.indices.contains(index) ? playlist[index] : nil }

    func start(at element: Int) {
        let first = playlist.firstIndex { $0 >= element } ?? 0
        index = first
        prepareVoices(from: first)
        if isWatching {
            // Nobody listens, so the microphone stays off.
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                          reason: "Playing a scene")
            return play(first)
        }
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
        client.prefetch(lines.flatMap { requests(for: $0, note: notes[$0.id]) } + endingRequests + ordered.flatMap { element in
            (reactions[element.id] ?? [:]).sorted { $0.key.rawValue < $1.key.rawValue }
                .flatMap { requests(for: element, note: $0.value) }
        } + later)
    }

    /// Records these once this scene is done.
    func prepare(later requests: [SpeechRequest]) {
        guard phase != .finished else { return }
        later = requests
        prepareVoices(from: min(index, playlist.count))
    }

    private func requests(for element: ScriptElement, note: String?) -> [SpeechRequest] {
        guard let voice = voices[element.speaker ?? ""]?.voice, voice.hasPrefix(NaturalVoices.prefix) else { return [] }
        return NaturalVoices.requests(for: Pronunciation.apply(sounds, to: element.spoken), voice: voice,
                                      rate: options.rate, note: note)
    }

    /// "End of your part in Act 1, Scene 2."
    var ending: (words: String, title: String) { scene.ending(for: me) }
    private var endingText: String { "\(ending.words) \(ending.title)." }

    private var endingRequests: [SpeechRequest] {
        guard options.justMyLines, let voice = voices[""]?.voice else { return [] }
        return NaturalVoices.requests(for: endingText, voice: voice, rate: options.rate, note: nil)
    }

    /// Whether the scene is cut right before a place in the playlist.
    func skips(before position: Int) -> Bool {
        playlist.indices.contains(position) && position > 0
            && scene.hasLines(between: playlist[position - 1], and: playlist[position])
    }

    // MARK: - How I sound

    private var listensForTone: Bool { tone != nil && (options.givesFeedback || !reactions.isEmpty || showsTone) }

    private func listenForTone() {
        if listener.keepsTakes != listensForTone { listener.keepsTakes = listensForTone }
        if listensForTone { tone?.warmUp() }
    }

    /// Shows how I sound while I speak. `client` may have been installed since I began.
    func showTone(_ shows: Bool, with client: ToneClient?) {
        if tone == nil { tone = client }
        showsTone = shows && tone != nil
        listenForTone()
        if phase == .mine { watchTone() }
    }

    /// Follows my line as I say it.
    private func watchTone() {
        toneWatch?.cancel()
        toneWatch = nil
        meter.clear()
        guard showsTone, microphoneReady else { return }
        toneWatch = Task { [weak self] in
            var beats = 0, isBusy = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(ToneMeter.beat))
                guard !Task.isCancelled, let self else { return }
                self.meter.add(level: self.level)
                beats += 1
                guard beats % 6 == 0, !isBusy, let tone = self.tone, let file = self.recentSpeech() else { continue }
                isBusy = true
                let current = self.turn
                tone.listen(to: file) { [weak self] heard in
                    try? FileManager.default.removeItem(at: file)
                    DispatchQueue.main.async {
                        isBusy = false
                        guard let self, let heard, current == self.turn, self.phase == .mine else { return }
                        self.meter.add(heard)
                    }
                }
            }
        }
    }

    /// The last few seconds as a file, unless I have stopped speaking.
    private func recentSpeech() -> URL? {
        let (samples, rate) = listener.recentTake(seconds: LiveTone.window)
        guard let (speech, _) = TakeSound.measure(samples, rate: rate, words: 1),
              Double(speech.count) > rate * 0.6, Double(samples.count - speech.upperBound) < rate * 0.6 else { return nil }
        let file = folder.appendingPathComponent("live-\(UUID().uuidString).wav")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? TakeSound.wav(samples[speech], rate: rate).write(to: file)) == nil ? nil : file
    }

    /// Keeps what I just said, if I said most of my line. Call before moving on.
    private func keepTake() -> (id: Int, take: Take)? {
        guard listensForTone, phase == .mine, let i = currentElement, matcher.words.count > 0,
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
        toneWatch?.cancel()
        toneWatch = nil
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
        var pause = playSounds(at: position)
        // A breath, so that the next cue doesn't seem to answer this line.
        if options.justMyLines, position == index + 1, skips(before: position) { pause = max(pause, 0.9) }
        guard playlist.indices.contains(position) else {
            if let said { judge(said.id, said.take) { _ in } }
            phase = .finished
            if options.justMyLines { announceEnding(after: pause) }
            return
        }
        index = position
        let element = scene.elements[playlist[position]]
        guard element.speaker != me else {
            if let said { judge(said.id, said.take) { _ in } }
            soundBoard.fade(to: .underMe)
            listen(to: element)
            return
        }
        phase = .partner
        let current = turn
        guard pause == 0 else {
            // Let the knock be heard before anyone answers it.
            var feeling: Emotion?
            if let said { judge(said.id, said.take) { feeling = $0 } }
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
                guard let self, current == self.turn else { return }
                self.speak(element, note: self.note(for: element, after: feeling))
            }
            return
        }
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

    /// Says that my part is over, for when I'm not looking.
    private func announceEnding(after pause: Double) {
        let current = turn, voice = voices[""]
        DispatchQueue.main.asyncAfter(deadline: .now() + max(pause, 0.5)) { [weak self] in
            guard let self, current == self.turn else { return }
            self.soundBoard.fade(to: .underPartner)
            self.speaker.speak(self.endingText, voice: voice?.voice, pitch: voice?.pitch ?? 1, rate: self.options.rate) {}
        }
    }

    /// Starts what is heard before a line, and says how long to wait for it.
    private func playSounds(at position: Int) -> Double {
        guard !soundCues.isEmpty else { return 0 }
        let schedule = StageSound.schedule(soundCues, in: scene, readsDirections: options.readDirections && !options.cuesOnly)
        let place = playlist.indices.contains(position) ? playlist[position] : scene.elements.count
        return soundBoard.play(schedule[place] ?? [])
    }

    private func speak(_ element: ScriptElement, note: String?) {
        soundBoard.fade(to: .underPartner)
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
        stopWatching()
        guard let window = options.cutInWindow, microphoneReady, playlist.indices.contains(index + 1) else { return }
        let next = scene.elements[playlist[index + 1]]
        guard next.speaker == me else { return }
        cutInWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.05))
                guard !Task.isCancelled, let self else { return }
                guard let left = self.speaker.remainingTime, left <= window else { continue }
                self.progress = LineProgress(line: next.spoken)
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
        // A sound right before my line, which is starting already.
        _ = playSounds(at: index)
        soundBoard.fade(to: .underMe)
        watchTone()
        hear(said)
    }

    private func listen(to element: ScriptElement) {
        phase = .mine
        progress = LineProgress(line: element.spoken)
        guard microphoneReady else { return }
        listener.beginListening(hints: hints)
        watchTone()
    }

    private var hints: [String] { Self.hints(for: matcher) }

    /// The words of a line that help the recognizer.
    static func hints(for matcher: LineMatcher) -> [String] {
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
        heard = progress.hear(text, at: ProcessInfo.processInfo.systemUptime)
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
        soundBoard.stop()
        play(max(0, (phase == .finished ? playlist.count : index) - 1))
    }

    func hideMyLines(_ hides: Bool) {
        options.hideMyLines = hides
        revealed = false
    }

    /// Adds or leaves out the stage directions, from wherever the scene is.
    func readDirections(_ reads: Bool) {
        guard !options.cuesOnly, reads != options.readDirections else { return }
        let current = currentElement
        options.readDirections = reads
        playlist = Self.playlist(of: scene, for: me, options)
        guard let current else { return }
        index = playlist.firstIndex { $0 >= current } ?? playlist.count
        if index == playlist.count, phase != .partner { index = max(0, index - 1) }
        guard phase == .partner else { return }
        if currentElement != current {
            // That was a direction being read.
            play(index)
        } else if scene.elements[current].speaker != me {
            // What follows this line may have changed, and with it my cue.
            if cue != nil {
                cue = nil
                listener.endListening()
            }
            watchForCutIn(cue: scene.elements[current].spoken)
        }
        if phase != .finished { prepareVoices(from: index) }
    }

    /// Hear the line before mine again.
    func repeatCue() {
        guard phase == .mine || phase == .paused else { return }
        soundBoard.stop()
        play(max(0, index - 1))
    }

    func jump(to element: Int) {
        guard phase != .starting, let position = playlist.firstIndex(of: element) else { return }
        soundBoard.stop()
        play(position)
    }

    func restart() {
        guard phase != .starting else { return }
        soundBoard.stop()
        play(0)
    }

    func togglePause() {
        if phase == .paused {
            play(index)
        } else if phase == .partner || phase == .mine {
            leaveLine()
            soundBoard.stop()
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
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        leaveLine()
        soundBoard.stop()
        phase = .finished
        listener.stopEngine()
        NaturalVoices.client?.prefetch([])
        try? FileManager.default.removeItem(at: folder)
    }
}
