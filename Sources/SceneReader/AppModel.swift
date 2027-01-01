import AppKit
import SceneReaderCore
import SwiftUI
import UniformTypeIdentifiers

/// Choices remembered for each script.
struct ScriptSettings: Codable {
    var myCharacter: String?
    /// I watch and listen, and play nobody.
    var directs: Bool?
    var sceneID = 0
    var genders: [String: Gender] = [:]
    var voices: [String: String] = [:]
    /// Delivery notes I changed, by speaker and line. Optional so that
    /// settings saved before notes existed still open.
    var notes: [String: String]?
    /// How names sound, by name. Optional for the same reason.
    var sounds: [String: String]?
    /// What else characters are called: "Josef" for Father.
    var otherNames: [String: [String]]?
    /// People who are talked about but never speak.
    var offStage: [String]?
    /// Voices put on for one part only, by scene and character.
    var sceneVoices: [Int: [String: String]]?
    /// How much higher or lower than their voice characters speak, in semitones.
    var pitches: [String: Double]?
    /// What I wrote in the margins.
    var marks: [ScriptMark]?
    /// What everyone feels, found by reading whole scenes, by line. Empty
    /// where nothing was found.
    var readings: [String: String]?
    /// Sound effects I switched off, by the line they are in.
    var mutedSounds: [String]?
    /// Lines I corrected.
    var corrections: [Correction]?
    /// Whether the page about the whole play is showing instead of a scene.
    var showsWholePlay: Bool?

    /// Keys saved by earlier versions, brought up to date.
    mutating func loosenKeys() {
        notes = notes.map { Dictionary($0.map { (ScriptMark.loosened($0.key), $0.value) }) { first, _ in first } }
        for i in (marks ?? []).indices { marks?[i].loosenKey() }
    }
}

/// What I do in a production.
enum Role: Hashable {
    case director, character(String)
}

enum PracticeMode: String, CaseIterable, Identifiable {
    case fullScene = "Full scene"
    case cuesOnly = "My cues only"
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var script: Script?
    /// Names in the script that may need a pronunciation.
    @Published private(set) var names: [ScriptName] = []
    /// What characters seem to be called besides their role.
    @Published private(set) var suggestedNames: [String: [String]] = [:]
    @Published var fileName = ""
    /// Blurred first page of the script, shown behind the rehearsal.
    @Published var backdrop: CGImage?
    /// The colours of the script's cover.
    @Published private(set) var palette: CoverPalette?
    @Published var status: String?
    @Published var errorMessage: String?
    @Published var settings = ScriptSettings() { didSet { saveSettings() } }
    /// What corrected lines were read as, by line.
    private var originals: [Int: ScriptElement] = [:]
    @Published var rehearsal: Rehearsal? { didSet { InterfaceSounds.inRehearsal = rehearsal != nil } }
    /// Whether a line is being corrected, when Return belongs to its text.
    @Published var isCorrecting = false
    @Published var voices: [Voice] = []
    /// While lines are being recorded, which fills the window.
    @Published private(set) var stage: StageSetting?
    private var recordingWatch: Task<Void, Never>?

    @AppStorage("voiceEngine") var engine = VoiceEngine.kokoro { didSet { refreshVoices() } }
    @AppStorage("mode") var mode = PracticeMode.fullScene
    @AppStorage("readDirections") var readDirections = false
    @AppStorage("hideMyLines") var hideMyLines = false
    @AppStorage("cutIn") var cutIn = true
    @AppStorage("cutInWindow") var cutInWindow = 3.0
    @AppStorage("strictness") var strictness = 0.7
    @AppStorage("rate") var rate = 1.0
    @AppStorage("toneFeedback") var toneFeedback = true
    /// Show how I sound while I speak.
    @AppStorage("showsTone") var showsTone = false
    @AppStorage("partnersReact") var partnersReact = true
    @AppStorage("playsSounds") var playsSounds = true
    /// As the director, go on to the next part when one ends.
    @AppStorage("playsOn") var playsOn = true
    /// Whether I'm rehearsing all of my parts in a row.
    @Published private(set) var isRunThrough = false
    /// Whether that run has only my lines, with the ones right before and after them.
    private var justMyLines = false
    private var cuesOnly: Bool { !directs && (justMyLines || mode == .cuesOnly) }
    /// Gets the next part ready during this one.
    private var nextPart: Task<Void, Never>?
    /// Read a scene as a whole to decide how my partners feel in it.
    @AppStorage("readsScenes") var readsScenes = true
    /// The scene being read just now.
    @Published private(set) var readingScene: Int?
    private var sceneReading: Task<Void, Never>?
    /// The script as it was read, before my corrections.
    private var original: Script?
    /// Hears how I say my lines, once installed. Started by the first rehearsal.
    @Published private(set) var tone = NaturalVoices.findListener()
    @AppStorage("onboarded") private(set) var onboarded = false
    /// The file that is open.
    @Published private(set) var scriptURL: URL?
    /// Installed during a rehearsal, to switch to afterwards.
    private var newEngine: VoiceEngine?

    let previewSpeaker = Speaker()

    init() { refreshVoices() }

    func finishOnboarding() {
        onboarded = true
        if !NaturalVoices.isInstalled(engine) { engine = VoiceEngine.best(of: NaturalVoices.installed) }
    }

    func installed(_ download: Download) {
        switch download {
        case .voice(let engine): voiceInstalled(engine)
        case .listener: tone = NaturalVoices.findListener()
        }
    }

    func removeListener() async throws {
        tone?.shutDown()
        tone = nil
        try await Task.detached { try NaturalVoices.deleteListener() }.value
    }

    /// Whether partners can answer the way I sound.
    var canReact: Bool { tone != nil && takesDirection && engine == .qwen }

    /// Other ways to say the replies to me, except where I chose one myself.
    private func reactions(in scene: ScriptScene) -> [Int: [Emotion: String]] {
        guard canReact, partnersReact, let me = settings.myCharacter else { return [:] }
        let chosen = Set(scene.elements.filter(hasOwnNote).map(\.id))
        return Delivery.reactions(to: me, in: scene, marks: settings.marks ?? [],
                                  readings: readings(in: scene)).filter { !chosen.contains($0.key) }
    }

    /// How my own lines should sound, by element id: the script's directions,
    /// my notes about my character, and private notes that describe a voice.
    func aims(in scene: ScriptScene) -> [Int: String] {
        let directed = Delivery.notes(for: scene, marks: settings.marks ?? [], reactions: false, guesses: false)
        let own = ownNotes(in: scene)
        var aims: [Int: String] = [:]
        for element in scene.elements where element.kind == .dialogue && element.speaker == settings.myCharacter {
            let parts = [directed[element.id], own[element.id].flatMap { Emotion.describesVoice($0) ? $0 : nil }]
            let aim = parts.compactMap { $0 }.joined(separator: ", ")
            if !aim.isEmpty { aims[element.id] = aim }
        }
        return aims
    }

    /// Uses a newly installed engine if it is a step up.
    func voiceInstalled(_ new: VoiceEngine) {
        guard rehearsal == nil else {
            newEngine = new
            return
        }
        if !NaturalVoices.isInstalled(engine) || VoiceEngine.best(of: [engine, new]) == new {
            engine = new
        } else {
            refreshVoices()
        }
    }

    func removeVoice(_ old: VoiceEngine) async throws {
        if engine == old {
            // Lets go of the model before it is deleted.
            engine = VoiceEngine.best(of: NaturalVoices.installed.filter { $0 != old })
        }
        try await Task.detached { try NaturalVoices.delete(old) }.value
    }

    /// Nil until I have chosen.
    var role: Role? {
        get { directs ? .director : settings.myCharacter.map(Role.character) }
        set {
            var changed = settings
            changed.directs = newValue == .director ? true : nil
            if case .character(let name) = newValue { changed.myCharacter = name } else { changed.myCharacter = nil }
            settings = changed
        }
    }

    var directs: Bool { settings.directs == true }

    /// What I do in a script, if I have opened it before.
    static func savedRole(for url: URL) -> String? {
        let saved = UserDefaults.standard.data(forKey: "settings:" + url.lastPathComponent)
            .flatMap { try? JSONDecoder().decode(ScriptSettings.self, from: $0) }
        return saved?.directs == true ? "Directing" : saved?.myCharacter.map { "Playing \($0)" }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText]
        panel.message = "Choose your script"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        status = "Reading \(url.lastPathComponent)…"
        errorMessage = nil
        Task.detached(priority: .userInitiated) {
            do {
                let lines = try PDFImporter.lines(from: url) { message in
                    Task { @MainActor in self.status = message }
                }
                let script = ScriptParser.parse(lines)
                let cover = PDFImporter.cover(of: url)
                await self.loaded(script, backdrop: cover.map(PDFImporter.backdrop) ?? nil,
                                  palette: cover.flatMap(PDFImporter.palette), from: url)
            } catch {
                await self.failed(error.localizedDescription)
            }
        }
    }

    private func failed(_ message: String) {
        status = nil
        errorMessage = message
    }

    private func loaded(_ parsed: Script, backdrop: CGImage?, palette: CoverPalette?, from url: URL) {
        status = nil
        guard !parsed.scenes.isEmpty else {
            errorMessage = "No dialogue was found in \(url.lastPathComponent). Full Company looks for speaker names such as “NORA:” or “NORA” on its own line."
            return
        }
        fileName = url.lastPathComponent
        var saved = UserDefaults.standard.data(forKey: "settings:" + fileName)
            .flatMap { try? JSONDecoder().decode(ScriptSettings.self, from: $0) } ?? ScriptSettings()
        saved.loosenKeys()
        original = parsed
        let parsed = Correction.apply(saved.corrections ?? [], to: parsed)
        if !parsed.scenes.indices.contains(saved.sceneID) { saved.sceneID = 0 }
        if !parsed.characters.contains(where: { $0.name == saved.myCharacter }) { saved.myCharacter = nil }
        self.backdrop = backdrop
        self.palette = palette
        script = parsed
        scriptURL = url
        findNames(in: parsed)
        settings = saved
        findOriginals()
    }

    private func findNames(in parsed: Script) {
        let checker = NSSpellChecker.shared
        names = Pronunciation.names(in: parsed) { word in
            checker.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false,
                                  inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        suggestedNames = Pronunciation.otherNames(in: parsed, names: names)
    }

    // MARK: - Corrections

    /// The line as it was read, if I corrected it.
    func original(of element: ScriptElement) -> ScriptElement? {
        originals[element.line]
    }

    /// Looked up once, since every line on screen asks for its own.
    private func findOriginals() {
        let placed = original.map { Correction.placed(settings.corrections ?? [], in: $0) } ?? [:]
        guard let original, !placed.isEmpty else { return originals = [:] }
        originals = Dictionary(uniqueKeysWithValues: original.scenes.flatMap(\.elements)
            .filter { placed[$0.id] != nil }.map { ($0.id, $0) })
    }

    /// A line as it is now: one piece, unless it was split.
    private func parts(of element: ScriptElement) -> [ScriptElement] {
        script?.scenes.first { $0.elements.contains { $0.line == element.line } }?.elements.filter { $0.line == element.line } ?? []
    }

    /// The whole line that an element is, or is a piece of.
    func pieces(of element: ScriptElement) -> [Correction.Piece] { parts(of: element).map(Correction.Piece.init) }

    /// Changes what a line, or a piece of one, says and who says it.
    func correct(_ element: ScriptElement, speaker: String?, text: String) {
        let parts = parts(of: element)
        guard let i = parts.firstIndex(where: { $0.id == element.id }) else { return }
        var pieces = parts.map(Correction.Piece.init)
        pieces[i] = .init(speaker: speaker, text: text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces))
        replace(element, with: pieces, origins: Array(pieces.indices), destinations: Array(pieces.indices))
    }

    /// Shares a whole line out between people, or puts it back together.
    func split(_ element: ScriptElement, into pieces: [Correction.Piece]) {
        let now = self.pieces(of: element)
        guard !pieces.isEmpty, pieces != now else { return }
        replace(element, with: pieces, origins: Correction.matches(of: pieces, in: now),
                destinations: Correction.matches(of: now, in: pieces))
    }

    func restore(_ element: ScriptElement) {
        if let original = original(of: element) { split(element, into: [.init(original)]) }
    }

    /// `origins` has the old piece that each new one comes from, and
    /// `destinations` the new piece that each old one goes to.
    private func replace(_ element: ScriptElement, with pieces: [Correction.Piece], origins: [Int], destinations: [Int]) {
        guard let original, let script,
              let read = original.scenes.lazy.flatMap(\.elements).first(where: { $0.id == element.line }),
              let scene = script.scenes.first(where: { $0.elements.contains { $0.id == element.id } }) else { return }
        let old = parts(of: element)
        var changed = settings
        let replaced = Correction.placed(changed.corrections ?? [], in: original)[element.line]
        changed.corrections = (changed.corrections ?? []).filter { $0 != replaced }
        if pieces != [.init(read)] { changed.corrections?.append(Correction(of: read, pieces: pieces)) }
        let corrected = Correction.apply(changed.corrections ?? [], to: original)
        let new = corrected.scenes.flatMap(\.elements).filter { $0.line == element.line }
        guard new.count == pieces.count else { return }

        // My notes stay with the words they were next to.
        let marks = marks(in: scene)
        for (i, part) in old.enumerated() {
            let mine = Set((marks[part.id] ?? []).map(\.id))
            for m in (changed.marks ?? []).indices where mine.contains(changed.marks![m].id) {
                changed.marks?[m].move(to: new[destinations[i]])
            }
        }
        if let notes = changed.notes {
            let still = Set(corrected.scenes.flatMap(\.elements).map(noteKey))
            for part in old where !still.contains(noteKey(part)) { changed.notes?[noteKey(part)] = nil }
            for (i, part) in new.enumerated() {
                if let note = notes[noteKey(old[origins[i]])] { changed.notes?[noteKey(part)] = note }
            }
        }
        if !corrected.characters.contains(where: { $0.name == changed.myCharacter }) { changed.myCharacter = nil }
        self.script = corrected
        settings = changed
        findOriginals()
        findNames(in: corrected)
    }

    private func saveSettings() {
        guard !fileName.isEmpty, let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: "settings:" + fileName)
    }

    func close() {
        previewSpeaker.stop()
        stopRecording()
        script = nil
        names = []
        suggestedNames = [:]
        backdrop = nil
        palette = nil
        fileName = ""
        original = nil
        originals = [:]
        scriptURL = nil
        settings = ScriptSettings()
    }

    func gender(of character: SceneReaderCore.Character) -> Gender {
        settings.genders[character.name] ?? character.gender
    }

    /// How much higher a character speaks than their voice does, in semitones.
    func pitch(of name: String) -> Double { settings.pitches?[name] ?? 0 }

    func setPitch(_ semitones: Double, for name: String) {
        guard semitones != pitch(of: name) else { return }
        settings.pitches = (settings.pitches ?? [:]).merging([name: semitones]) { $1 }
        if semitones == 0 { settings.pitches?[name] = nil }
    }

    /// The voice a character has in one scene only, if this engine has it.
    func sceneVoice(of name: String, in scene: ScriptScene) -> String? {
        settings.sceneVoices?[scene.id]?[name].flatMap { id in voices.contains { $0.id == id } ? id : nil }
    }

    /// Nil goes back to the voice they have in the rest of the play.
    func setSceneVoice(_ voice: String?, for name: String, in scene: ScriptScene) {
        var all = settings.sceneVoices ?? [:]
        all[scene.id, default: [:]][name] = voice
        settings.sceneVoices = all
    }

    /// Automatic voices with the user's picks on top, then those for the scene.
    func voiceAssignments(in scene: ScriptScene? = nil) -> [String: (voice: String, pitch: Float)] {
        guard let script else { return [:] }
        // My own character goes last so partners get the best voices.
        let ordered = script.characters.sorted {
            ($0.name == settings.myCharacter ? 1 : 0) < ($1.name == settings.myCharacter ? 1 : 0)
        }
        var result = VoiceCatalog.assign(ordered.map { ($0.name, gender(of: $0)) }, from: voices)
        for (name, voice) in settings.voices where voices.contains(where: { $0.id == voice }) {
            result[name] = (voice, 1)
        }
        for (name, semitones) in settings.pitches ?? [:] {
            result[name]?.pitch *= PitchShift.multiplier(semitones: semitones)
        }
        if let scene {
            // The pitch was chosen for their usual voice.
            for name in scene.speakers {
                if let voice = sceneVoice(of: name, in: scene), voice != result[name]?.voice { result[name] = (voice, 1) }
            }
        }
        if NaturalVoices.client != nil, let narrator = NaturalVoices.engine.narrator {
            result[""] = (NaturalVoices.prefix + narrator, 1)
        }
        return result
    }

    func refreshVoices() {
        previewSpeaker.stop()
        stopRecording()
        NaturalVoices.use(engine)
        voices = VoiceCatalog.all()
    }

    // MARK: - Pronunciation

    private func say(_ text: String) -> String { Pronunciation.apply(settings.sounds ?? [:], to: text) }

    func setSound(_ sound: String, for name: String) {
        let sound = sound.trimmingCharacters(in: .whitespaces)
        var sounds = settings.sounds ?? [:]
        sounds[name] = sound.isEmpty ? nil : sound
        if sounds != settings.sounds ?? [:] { settings.sounds = sounds }
    }

    func addName(_ name: String, to character: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        // Names are only respelled where they are capitalised.
        let word = name.prefix(1).uppercased() + name.dropFirst()
        var known = Pronunciation.spokenWords(of: character) + [character]
        known += settings.otherNames?[character] ?? []
        guard !word.isEmpty, !known.contains(where: { $0.lowercased() == word.lowercased() }) else { return }
        settings.otherNames = (settings.otherNames ?? [:]).merging([character: [word]]) { $0 + $1 }
    }

    /// The name's pronunciation goes too, unless someone else has the name.
    func removeName(_ name: String, from character: String) {
        settings.otherNames?[character]?.removeAll { $0 == name }
        forgetSound(of: name)
    }

    private func forgetSound(of name: String) {
        let inUse = (settings.otherNames ?? [:]).values.contains { $0.contains(name) } || settings.offStage?.contains(name) == true
        if !inUse { setSound("", for: name) }
    }

    /// Whether a name already has a field of its own on the Full Production page.
    func isListed(_ name: String) -> Bool {
        var listed = settings.offStage ?? []
        for character in script?.characters ?? [] {
            listed += Pronunciation.spokenWords(of: character.name) + (settings.otherNames?[character.name] ?? [])
        }
        return listed.contains { $0.lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() }
    }

    func addOffStage(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isListed(name) else { return }
        // Spelled as in the script, so that a sound it already has is kept.
        let word = names.first { $0.word.lowercased() == name.lowercased() }?.word ?? name.prefix(1).uppercased() + name.dropFirst()
        settings.offStage = (settings.offStage ?? []) + [word]
    }

    func removeOffStage(_ name: String) {
        settings.offStage?.removeAll { $0 == name }
        forgetSound(of: name)
    }

    /// Says a name on its own and in a sentence, in a partner's voice.
    func previewSound(of name: String) {
        let speaker = script?.characters.first { $0.name != settings.myCharacter }?.name ?? ""
        let assigned = voiceAssignments()[speaker]
        previewSpeaker.speak(say("\(name)! I have been looking for \(name) all day."),
                             voice: assigned?.voice, pitch: assigned?.pitch ?? 1, rate: rate)
    }

    // MARK: - Delivery notes and recording ahead

    var takesDirection: Bool { NaturalVoices.client != nil && NaturalVoices.engine.takesDirection }

    private var chosenScene: ScriptScene? {
        guard let script, script.scenes.indices.contains(settings.sceneID) else { return nil }
        return script.scenes[settings.sceneID]
    }

    private func noteKey(_ element: ScriptElement) -> String { ScriptMark.key(element) }

    /// My marks in a scene, by line.
    func marks(in scene: ScriptScene) -> [Int: [ScriptMark]] { ScriptMark.placed(settings.marks ?? [], in: scene) }

    /// Adds a mark, or replaces the one it was changed from.
    func save(_ mark: ScriptMark) {
        var marks = settings.marks ?? []
        if let i = marks.firstIndex(where: { $0.id == mark.id }) { marks[i] = mark } else { marks.append(mark) }
        settings.marks = marks
    }

    func remove(_ mark: ScriptMark) { settings.marks?.removeAll { $0.id == mark.id } }

    /// What I wrote for myself in a scene, by line.
    private func ownNotes(in scene: ScriptScene) -> [Int: String] {
        marks(in: scene).compactMapValues { marks in
            let texts = marks.filter { $0.about == nil && !$0.text.isEmpty }.map(\.text)
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
    }

    /// The script's directions and my marks, with my changes to a line on top.
    func notes(for scene: ScriptScene) -> [Int: String] {
        guard takesDirection else { return [:] }
        // Ming only takes the name of a feeling, which should be the speaker's own.
        var notes = Delivery.notes(for: scene, marks: settings.marks ?? [], reactions: engine != .ming,
                                   readings: readings(in: scene))
        if let mine = settings.notes {
            for element in scene.elements { if let note = mine[noteKey(element)] { notes[element.id] = note } }
        }
        return notes
    }

    // MARK: Sound effects

    /// The sounds a scene asks for, of those the app has.
    func soundCues(in scene: ScriptScene) -> [StageSound.Cue] {
        StageSound.cues(in: scene).filter { SoundBoard.available.contains($0.sound) }
    }

    private func muteKey(_ cue: StageSound.Cue, in scene: ScriptScene) -> String? {
        scene.elements.first { $0.id == cue.element }.map { "\(readingKey($0))|\(cue.sound.rawValue)" }
    }

    func isMuted(_ cue: StageSound.Cue, in scene: ScriptScene) -> Bool {
        muteKey(cue, in: scene).map { settings.mutedSounds?.contains($0) == true } ?? false
    }

    func mute(_ cue: StageSound.Cue, _ mutes: Bool, in scene: ScriptScene) {
        guard let key = muteKey(cue, in: scene) else { return }
        settings.mutedSounds = (settings.mutedSounds ?? []).filter { $0 != key } + (mutes ? [key] : [])
    }

    // MARK: Reading the scene

    var canReadScenes: Bool { takesDirection && SceneDirector.isAvailable }

    private func readingKey(_ element: ScriptElement) -> String { "\(element.id)|\(noteKey(element))" }

    private func readings(in scene: ScriptScene) -> [Int: String] {
        guard readsScenes, let known = settings.readings else { return [:] }
        return Dictionary(uniqueKeysWithValues: scene.elements.compactMap { element in
            known[readingKey(element)].map { (element.id, $0) }
        })
    }

    private func unread(in scene: ScriptScene) -> [ScriptElement] {
        guard readsScenes, canReadScenes else { return [] }
        return scene.elements.filter { $0.kind == .dialogue && settings.readings?[readingKey($0)] == nil }
    }

    /// Finds out what everyone feels in a scene, unless that is known.
    func read(_ scene: ScriptScene) async {
        if let sceneReading { await sceneReading.value }
        let lines = unread(in: scene)
        guard !lines.isEmpty, !Task.isCancelled else { return }
        let url = scriptURL
        readingScene = scene.id
        let task = Task {
            let found = await SceneDirector.read(scene, wanted: Set(lines.map(\.id)))
            // Another script may be open by now. With no answer at all the
            // model was busy or not ready, so ask again next time.
            if !Task.isCancelled, scriptURL == url, !found.isEmpty {
                settings.readings = (settings.readings ?? [:]).merging(lines.map { (readingKey($0), found[$0.id] ?? "") }) { $1 }
            }
            readingScene = nil
            sceneReading = nil
        }
        sceneReading = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Changes a note, or goes back to the script's own with nil.
    func setNote(_ note: String?, for element: ScriptElement) {
        settings.notes = (settings.notes ?? [:]).merging([noteKey(element): note ?? ""]) { $1 }
        if note == nil { settings.notes?[noteKey(element)] = nil }
    }

    func hasOwnNote(_ element: ScriptElement) -> Bool { settings.notes?[noteKey(element)] != nil }

    func preview(_ element: ScriptElement, in scene: ScriptScene) {
        let assigned = voiceAssignments(in: scene)[element.speaker ?? ""]
        previewSpeaker.speak(say(element.spoken), voice: assigned?.voice, pitch: assigned?.pitch ?? 1,
                             rate: rate, note: notes(for: scene)[element.id])
    }

    /// What the rehearsal of the chosen scene can't do without. Replies that
    /// depend on how I sound are recorded while it runs.
    private func requests(for scene: ScriptScene) -> [[SpeechRequest]] {
        guard takesDirection, role != nil else { return [] }
        let me = settings.myCharacter ?? ""
        let assigned = voiceAssignments(in: scene), notes = notes(for: scene)
        let places = cuesOnly ? scene.myLines(as: me, replies: justMyLines) : Array(scene.elements.indices)
        let lines: [[SpeechRequest]] = places.map { scene.elements[$0] }.compactMap { element in
            guard element.kind == .dialogue ? element.speaker != me : readDirections,
                  let voice = assigned[element.speaker ?? ""]?.voice, voice.hasPrefix(NaturalVoices.prefix)
            else { return nil }
            return NaturalVoices.requests(for: say(element.spoken), voice: voice, rate: rate, note: notes[element.id])
        }
        guard justMyLines, let narrator = assigned[""]?.voice else { return lines }
        let ending = scene.ending(for: me)
        return lines + [NaturalVoices.requests(for: "\(ending.words) \(ending.title).", voice: narrator, rate: rate, note: nil)]
    }

    private func setStage(for lines: [[SpeechRequest]]) {
        guard let client = NaturalVoices.client, let scene = chosenScene, !lines.isEmpty else { return }
        previewSpeaker.stop()
        client.prefetch(lines.flatMap { $0 })
        func recordedLines() -> Int { lines.filter { client.missing($0) == 0 }.count }
        let before = recordedLines()
        stage = StageSetting(partners: scene.speakersInOrder.filter { $0 != settings.myCharacter },
                             before: before, done: before, of: lines.count)
        recordingWatch?.cancel()
        recordingWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled, let self else { return }
                // Asked first: a line that finishes in between is then counted.
                let isBusy = client.isBusy
                let done = recordedLines()
                if self.stage?.done != done { self.stage?.done = done }
                // With nothing left to do, a missing line is one that failed.
                if done == lines.count || !isBusy { break }
            }
            guard !Task.isCancelled, let self else { return }
            self.stage?.isReady = true
            try? await Task.sleep(for: .seconds(StageSetting.curtainCall))
            guard !Task.isCancelled else { return }
            self.startRehearsal()
        }
    }

    func stopRecording() {
        recordingWatch?.cancel()
        recordingWatch = nil
        guard stage != nil else { return }
        stage = nil
        NaturalVoices.client?.prefetch([])
    }

    func preview(_ name: String, in scene: ScriptScene? = nil) {
        guard let script else { return }
        let line = (scene.map { [$0] } ?? script.scenes).lazy.flatMap(\.elements).first { $0.speaker == name }?.spoken
        let assigned = voiceAssignments(in: scene)[name]
        previewSpeaker.speak(say(String((line ?? "Hello, I'm \(name).").prefix(140))),
                             voice: assigned?.voice, pitch: assigned?.pitch ?? 1, rate: rate)
    }

    /// Starts once my partners' lines are recorded, setting the stage meanwhile.
    func prepareRehearsal() {
        guard let scene = chosenScene, !unread(in: scene).isEmpty else { return recordAndStart() }
        previewSpeaker.stop()
        stage = StageSetting(partners: scene.speakersInOrder.filter { $0 != settings.myCharacter },
                             before: 0, done: 0, of: 0, isReading: true)
        recordingWatch?.cancel()
        recordingWatch = Task { [weak self] in
            await self?.read(scene)
            guard !Task.isCancelled, let self else { return }
            self.recordAndStart()
        }
    }

    private func recordAndStart() {
        let lines = chosenScene.map(requests) ?? []
        guard let client = NaturalVoices.client, lines.contains(where: { client.missing($0) > 0 }) else { return startRehearsal() }
        setStage(for: lines)
    }

    func startRehearsal(from index: Int = 0) {
        guard let script, role != nil,
              script.scenes.indices.contains(settings.sceneID) else { return }
        previewSpeaker.stop()
        // The rehearsal records whatever is missing itself.
        stopRecording()
        let scene = script.scenes[settings.sceneID]
        let session = Rehearsal(
            scene: scene, me: settings.myCharacter ?? "", voices: voiceAssignments(in: scene),
            notes: notes(for: scene), ownNotes: ownNotes(in: scene), aims: aims(in: scene), sounds: settings.sounds ?? [:],
            tone: directs ? nil : tone, showsTone: showsTone, reactions: reactions(in: scene),
            soundCues: playsSounds ? soundCues(in: scene).filter { !isMuted($0, in: scene) } : [],
            options: .init(cuesOnly: cuesOnly, justMyLines: justMyLines, readDirections: readDirections,
                           hideMyLines: hideMyLines, cutInWindow: cutIn ? cutInWindow : nil, strictness: strictness, rate: rate,
                           givesFeedback: toneFeedback))
        rehearsal = session
        session.start(at: index)
        prepareNextPart(during: session)
    }

    // MARK: From one part to the next

    /// Whether there is something for me in a part: my lines, or anyone's if I direct.
    private func isForMe(_ scene: ScriptScene) -> Bool {
        scene.elements.contains { $0.kind == .dialogue && (directs || $0.speaker == settings.myCharacter) }
    }

    var firstPart: ScriptScene? { role == nil ? nil : script?.scenes.first(where: isForMe) }

    /// The next part after the chosen one that has something for me.
    var partAfter: ScriptScene? { script?.scenes.dropFirst(settings.sceneID + 1).first(where: isForMe) }

    /// Whether the next part follows by itself.
    var goesOn: Bool { directs ? playsOn : isRunThrough }

    private func prepareNextPart(during session: Rehearsal) {
        nextPart?.cancel()
        guard goesOn, takesDirection, let scene = partAfter else { return }
        nextPart = Task { [weak self] in
            await self?.read(scene)
            guard !Task.isCancelled, let self, self.rehearsal === session else { return }
            session.prepare(later: self.requests(for: scene).flatMap { $0 })
        }
    }

    /// Starts another part, keeping up a run-through.
    func goOn(to scene: ScriptScene) {
        leaveRehearsal()
        if settings.sceneID != scene.id { settings.sceneID = scene.id }
        prepareRehearsal()
    }

    /// Plays the show from its first part, or rehearses all of mine.
    func startFromTheTop(justMyLines: Bool = false) {
        guard let firstPart else { return }
        isRunThrough = !directs
        self.justMyLines = justMyLines && !directs
        goOn(to: firstPart)
    }

    func startChosenPart() {
        isRunThrough = false
        justMyLines = false
        prepareRehearsal()
    }

    /// Lines of mine that are long enough to try the microphone on.
    var linesToTry: [String] {
        let mine = script?.scenes.flatMap(\.elements).filter { $0.kind == .dialogue && $0.speaker == settings.myCharacter } ?? []
        return mine.map(\.spoken).filter { (8...35).contains($0.split(separator: " ").count) }
    }

    func endRehearsal() {
        isRunThrough = false
        justMyLines = false
        leaveRehearsal()
    }

    private func leaveRehearsal() {
        nextPart?.cancel()
        nextPart = nil
        rehearsal?.shutDown()
        rehearsal = nil
        if let new = newEngine {
            newEngine = nil
            voiceInstalled(new)
        }
    }
}
