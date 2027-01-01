import AVFoundation
import SceneReaderCore
import SwiftUI

/// Opens the voice check, from Settings or a part's Practice page.
struct VoiceCheckRow: View {
    @EnvironmentObject var model: AppModel
    @State private var isOpen = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Voice Check")
                Text("See what your microphone picks up, and whether your feelings come across.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Check My Voice…") {
                model.previewSpeaker.stop()
                isOpen = true
            }
            .disabled(model.rehearsal != nil)
        }
        .sheet(isPresented: $isOpen) { VoiceCheckView(lines: model.linesToTry, tone: model.tone).environmentObject(model) }
    }
}

/// Records me saying a line, outside any rehearsal.
@MainActor
final class VoiceCheck: ObservableObject {
    enum Target: Hashable { case words, feeling(Emotion) }

    struct Reading {
        let recording: URL
        let shape: VoiceShape
        var heard: HeardTone?
        var isJudged = false
    }

    /// Says nothing about how to say it.
    static let sentence = "I opened the door, and there was nobody there."
    static let samples = ["We walked along the river until the lights came on, and then we turned for home.",
                          "She left the letter on the kitchen table, next to the keys and the last of the bread.",
                          "If you see him before I do, tell him the train leaves at seven and I won't wait."]

    @Published private(set) var recording: Target? { didSet { InterfaceSounds.isListening = recording != nil } }
    @Published private(set) var line: String
    @Published private(set) var heard = LineMatcher.Result.empty
    @Published private(set) var transcript = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var problem: String?
    @Published private(set) var microphone: MicrophoneCheck?
    /// Every recording so far, as an echo only shows over several.
    @Published private var recordings: [MicrophoneCheck] = []
    @Published private(set) var isDone = false
    @Published private(set) var rescued = 0
    @Published private(set) var readings: [Emotion: Reading] = [:]

    private let lines: [String]
    private let tone: ToneClient?
    private let listener = Listener()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SceneReader-check-\(UUID().uuidString)")
    private var progress = LineProgress(line: "")
    private var began = Date()
    private var history: [String] = []
    private var ending: DispatchWorkItem?
    private var isClosed = false

    var words: [String] { progress.matcher.words }
    /// Why the reader can't be trusted here, if it can't.
    var roomProblem: String? { MicrophoneCheck.roomProblem(recordings) }
    var missed: [String] { words.indices.filter { !heard.heard.contains($0) }.map { words[$0] } }

    init(lines: [String], tone: ToneClient?) {
        self.lines = lines.isEmpty ? Self.samples : lines
        self.tone = tone
        line = self.lines.randomElement()!
        progress = LineProgress(line: line)
        listener.keepsTakes = true
        listener.onTranscript = { [weak self] text in MainActor.assumeIsolated { self?.hear(text) } }
        listener.onLevel = { [weak self] value in MainActor.assumeIsolated { self?.level = value } }
        listener.onProblem = { [weak self] text in MainActor.assumeIsolated { self?.problem = text } }
        tone?.warmUp()
    }

    func anotherLine() {
        guard recording == nil else { return }
        line = lines.filter { $0 != line }.randomElement() ?? line
        clear(for: line)
    }

    private func clear(for text: String) {
        progress = LineProgress(line: text)
        heard = .empty
        transcript = ""
        history = []
        rescued = 0
        isDone = false
    }

    func start(_ target: Target) {
        guard recording == nil else { return }
        recording = target
        problem = nil
        clear(for: target == .words ? line : Self.sentence)
        Task {
            if let denied = await Listener.requestPermissions() {
                problem = denied
                recording = nil
                return
            }
            guard recording == target, !isClosed else { return }
            do {
                try listener.startEngine()
                began = Date()
                listener.beginListening(hints: Rehearsal.hints(for: progress.matcher))
            } catch {
                problem = error.localizedDescription
                recording = nil
            }
        }
    }

    private func hear(_ text: String) {
        guard recording != nil, text != transcript else { return }
        transcript = text
        history.append(String(format: "%5.1f s  ", Date().timeIntervalSince(began)) + text)
        heard = progress.hear(text, at: ProcessInfo.processInfo.systemUptime)
        rescued = progress.rescued.count
        ending?.cancel()
        guard heard.coverage >= 0.999 else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.stop() } }
        ending = work
        // Long enough to hear the end of the last word.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func stop() {
        guard let target = recording else { return }
        ending?.cancel()
        recording = nil
        isDone = true
        let (samples, rate) = listener.currentTake()
        listener.endListening()
        listener.stopEngine()
        level = 0
        microphone = MicrophoneCheck(samples, rate: rate)
        if let microphone { recordings.append(microphone) }
        guard case .feeling(let feeling) = target else { return }
        // If few words were heard, it was still the whole sentence, as far as anyone knows.
        guard let (speech, sound) = TakeSound.measure(samples, rate: rate, words: words.count) else {
            problem = "I didn't hear anything. Check the microphone and try again."
            return
        }
        let file = folder.appendingPathComponent("\(UUID().uuidString).wav")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try TakeSound.wav(samples[speech], rate: rate).write(to: file) } catch {
            problem = error.localizedDescription
            return
        }
        readings[feeling] = Reading(recording: file, shape: VoiceShape(sound: sound, speech: samples[speech], rate: rate))
        tone?.listen(to: file) { [weak self] heard in
            DispatchQueue.main.async {
                guard let self, self.readings[feeling]?.recording == file else { return }
                self.readings[feeling]?.heard = heard
                self.readings[feeling]?.isJudged = true
            }
        }
    }

    func check(_ feeling: Emotion) -> FeelingCheck? {
        guard feeling != .neutral, let plain = readings[.neutral], let mine = readings[feeling], mine.isJudged else { return nil }
        return FeelingCheck(aim: feeling, heard: mine.heard, shape: mine.shape, plain: plain.shape)
    }

    func close() {
        isClosed = true
        ending?.cancel()
        recording = nil
        listener.stopEngine()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Starts judging the room afresh, as I may have moved.
    func forgetRoom() { recordings = [] }

    static var microphoneName: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "No microphone" }

    /// Everything needed to find out why words went missing.
    var report: String {
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let sound = microphone.map { String(format: "speech %.0f dB, background %.0f dB, clipped %.2f%%", $0.speech, $0.background, $0.clipped * 100) }
        return ["Full Company voice check",
                "macOS \(system), \(Listener.hasSteadyTranscriber ? "new" : "old") recognizer",
                "Microphone: \(Self.microphoneName)\(sound.map { ", " + $0 } ?? "")",
                "Line: \(line)",
                "Heard \(heard.heard.count) of \(words.count) words. Missed: \(missed.isEmpty ? "none" : missed.joined(separator: " "))",
                "Words kept after the Mac changed its mind: \(rescued)",
                "", "What the Mac heard, as it went:"].joined(separator: "\n") + "\n" + history.joined(separator: "\n") + "\n"
    }
}

/// Someone from CREMA-D, a public collection of actors saying the same
/// sentence with different feelings.
private enum ExampleActor: Int, CaseIterable, Identifiable {
    case first = 1012, second = 1054, third = 1005
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .first: return "Woman, 23"
        case .second: return "Woman, 36"
        case .third: return "Man, 29"
        }
    }

    func recording(of feeling: Emotion) -> URL? {
        let codes: [Emotion: String] = [.neutral: "NEU_XX", .angry: "ANG_HI", .sad: "SAD_HI", .happy: "HAP_HI",
                                        .afraid: "FEA_HI", .disgusted: "DIS_HI"]
        return codes[feeling].flatMap {
            Bundle.main.url(forResource: "\(rawValue)_IEO_\($0)", withExtension: "wav", subdirectory: "examples")
        }
    }
}

struct VoiceCheckView: View {
    private enum Page: String, CaseIterable, Identifiable {
        case words = "Words", feelings = "Feelings"
        var id: String { rawValue }
    }

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @StateObject private var check: VoiceCheck
    @StateObject private var player = TakePlayer()
    @State private var page = Page.words
    @State private var hasCopied = false
    @State private var actor = ExampleActor.first

    init(lines: [String], tone: ToneClient?) {
        _check = StateObject(wrappedValue: VoiceCheck(lines: lines, tone: tone))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Voice Check").font(.title2.bold())
                Spacer()
                Picker("Check", selection: $page) { ForEach(Page.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
                    .disabled(check.recording != nil)
            }
            .padding(18)
            Divider()
            Group {
                if page == .words { wordsPage } else if model.tone == nil { ListenerRow().padding(18) } else { feelingsPage }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            microphone.padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            HStack {
                if page == .words, check.isDone {
                    Button(hasCopied ? "Copied" : "Copy Report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(check.report, forType: .string)
                        hasCopied = true
                    }
                    .help("Copies what the Mac heard, moment by moment. It includes the line and your microphone's name.")
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(width: 640, height: 700)
        .onChange(of: check.recording) { hasCopied = false }
        .onDisappear {
            player.stop()
            check.close()
        }
    }

    private var microphone: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(VoiceCheck.microphoneName)
                if let problem = check.problem {
                    Text(problem).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(check.recording != nil ? "Listening…" : check.microphone?.remark ?? "Record a line to test it.")
                        .font(.caption)
                        .foregroundStyle(check.recording == nil && check.microphone?.isGood == false ? Color.orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            ProgressView(value: Double(min(1, max(0, check.level)))).frame(width: 130)
                .accessibilityLabel("Input level")
        }
        .frame(minHeight: 44)
    }

    // MARK: - Words

    private var wordsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Say this line the way you would in rehearsal, pauses and all. Words light up as they're heard.")
                .foregroundStyle(.secondary)
            Text(lit).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            HStack {
                recordButton(.words, "Start")
                Button("Another Line") { check.anotherLine() }.disabled(check.recording != nil)
            }
            if !check.transcript.isEmpty || check.isDone {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What the Mac hears").font(.headline)
                    Text(check.transcript.isEmpty ? "Nothing." : check.transcript)
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                        .textSelection(.enabled)
                }
            }
            if check.isDone { Text(result).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(18)
    }

    private var lit: AttributedString {
        let words = check.recording == nil || check.recording == .words ? check.words : []
        return words.enumerated().reduce(into: AttributedString()) { all, word in
            var part = AttributedString((word.offset > 0 ? " " : "") + word.element)
            part.foregroundColor = check.heard.heard.contains(word.offset) ? .primary : Color.secondary.opacity(0.55)
            all += part
        }
    }

    private var result: String {
        let all = check.words.count, missed = check.missed
        var text = missed.isEmpty ? "All \(all) words were heard." : "\(all - missed.count) of \(all) words were heard. Missed: \(missed.joined(separator: ", "))"
        if check.rescued > 0 { text += "\nThe Mac changed its mind along the way, but the words you'd said stayed lit." }
        return text
    }

    private func recordButton(_ target: VoiceCheck.Target, _ title: String) -> some View {
        let isRecording = check.recording == target
        return Button {
            player.stop()
            if isRecording { check.stop() } else { check.start(target) }
        } label: {
            Label(isRecording ? "Stop" : title, systemImage: isRecording ? "stop.fill" : "mic.fill").frame(minWidth: 70)
        }
        .tint(isRecording ? .red : nil)
        .disabled(check.recording != nil && !isRecording)
    }

    // MARK: - Feelings

    private static let feelings: [Emotion] = [.happy, .sad, .angry, .afraid, .disgusted, .surprised]

    private var feelingsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("“\(VoiceCheck.sentence)”").font(.title3.weight(.semibold))
                Text("Say it plainly first. Then say it with each feeling, to see what the reader hears and what changes in your voice.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if actor.recording(of: .neutral) != nil {
                    HStack {
                        Picker("Hear how far an actor goes", selection: $actor) {
                            ForEach(ExampleActor.allCases) { Text($0.name).tag($0) }
                        }
                        .fixedSize()
                        .onChange(of: actor) { player.stop() }
                        Text("They say “It's eleven o'clock.”").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                    .help("Recordings from CREMA-D, under the Open Database License")
                }
            }
            .padding(18)
            List {
                row(.neutral, "Plain")
                ForEach(Self.feelings, id: \.self) { row($0, $0.rawValue.capitalized) }
            }
            if let problem = check.roomProblem {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Warning")
                    Text(problem).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("I've Moved") { check.forgetRoom() }
                        .help("Checks the room again from your next recordings")
                        .disabled(check.recording != nil)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
            } else if let summary = FeelingCheck.summary(Self.feelings.compactMap(check.check)) {
                Text(summary).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.vertical, 10)
            }
        }
    }

    private func row(_ feeling: Emotion, _ name: String) -> some View {
        let reading = check.readings[feeling], result = check.check(feeling)
        return HStack(alignment: .center, spacing: 10) {
            icon(feeling, reading, result).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(remark(feeling, reading, result)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let example = actor.recording(of: feeling) {
                Button { player.toggle(example) } label: {
                    Label("Actor", systemImage: player.playing == example ? "stop.fill" : "theatermasks")
                }
                .help("Hear an actor do it")
                .accessibilityLabel("Hear an actor, \(name)")
                .disabled(check.recording != nil)
            }
            if let reading {
                Button { player.toggle(reading.recording) } label: {
                    Image(systemName: player.playing == reading.recording ? "stop.fill" : "play.fill")
                }
                .help("Hear yourself")
                .disabled(check.recording != nil)
            }
            recordButton(.feeling(feeling), reading == nil ? "Record" : "Again")
                .disabled(feeling != .neutral && check.readings[.neutral] == nil)
        }
        .padding(.vertical, 3)
    }

    private func remark(_ feeling: Emotion, _ reading: VoiceCheck.Reading?, _ result: FeelingCheck?) -> String {
        if check.recording == .feeling(feeling) { return "Listening… Stops by itself at the end of the sentence." }
        guard let reading else { return feeling == .neutral ? "Your baseline. Everything else is compared with it." : "Not tried yet" }
        guard reading.isJudged else { return "Working it out…" }
        return result?.remark ?? HeardTone.remark(reading.heard)
    }

    @ViewBuilder private func icon(_ feeling: Emotion, _ reading: VoiceCheck.Reading?, _ result: FeelingCheck?) -> some View {
        switch result?.verdict {
        case .heard?: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Heard")
        case .missed?: Image(systemName: "questionmark.circle").foregroundStyle(.secondary).accessibilityLabel("Missed by the reader")
        case .tooPlain?: Image(systemName: "arrow.up.circle").foregroundStyle(.orange).accessibilityLabel("Go further")
        case nil:
            Image(systemName: reading == nil ? "circle.dashed" : "checkmark").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
    }
}
