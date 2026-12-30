import AppKit
import SceneReaderCore
import SwiftUI
import UniformTypeIdentifiers

/// Choices remembered for each script.
struct ScriptSettings: Codable {
    var myCharacter: String?
    var sceneID = 0
    var genders: [String: Gender] = [:]
    var voices: [String: String] = [:]
}

enum PracticeMode: String, CaseIterable, Identifiable {
    case fullScene = "Full scene"
    case cuesOnly = "My cues only"
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var script: Script?
    @Published var fileName = ""
    /// Blurred first page of the script, shown behind the rehearsal.
    @Published var backdrop: CGImage?
    @Published var status: String?
    @Published var errorMessage: String?
    @Published var settings = ScriptSettings() { didSet { saveSettings() } }
    @Published var rehearsal: Rehearsal?
    @Published var voices = VoiceCatalog.all()

    @AppStorage("mode") var mode = PracticeMode.fullScene
    @AppStorage("readDirections") var readDirections = false
    @AppStorage("hideMyLines") var hideMyLines = false
    @AppStorage("cutIn") var cutIn = true
    @AppStorage("cutInWindow") var cutInWindow = 3.0
    @AppStorage("strictness") var strictness = 0.7
    @AppStorage("rate") var rate = 1.0
    @AppStorage("lastScript") private var lastScript = ""

    let previewSpeaker = Speaker()

    init() {
        NaturalVoices.client?.warmUp()
        if !lastScript.isEmpty, FileManager.default.fileExists(atPath: lastScript) {
            open(URL(fileURLWithPath: lastScript))
        }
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
                let backdrop = PDFImporter.backdrop(from: url)
                await self.loaded(script, backdrop: backdrop, from: url)
            } catch {
                await self.failed(error.localizedDescription)
            }
        }
    }

    private func failed(_ message: String) {
        status = nil
        errorMessage = message
    }

    private func loaded(_ parsed: Script, backdrop: CGImage?, from url: URL) {
        status = nil
        guard !parsed.scenes.isEmpty else {
            errorMessage = "No dialogue was found in \(url.lastPathComponent). Scene Reader looks for speaker names such as “NORA:” or “NORA” on its own line."
            return
        }
        fileName = url.lastPathComponent
        lastScript = url.path
        var saved = UserDefaults.standard.data(forKey: "settings:" + fileName)
            .flatMap { try? JSONDecoder().decode(ScriptSettings.self, from: $0) } ?? ScriptSettings()
        if !parsed.scenes.indices.contains(saved.sceneID) { saved.sceneID = 0 }
        if !parsed.characters.contains(where: { $0.name == saved.myCharacter }) { saved.myCharacter = nil }
        self.backdrop = backdrop
        script = parsed
        settings = saved
    }

    private func saveSettings() {
        guard !fileName.isEmpty, let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: "settings:" + fileName)
    }

    func close() {
        script = nil
        backdrop = nil
        fileName = ""
        lastScript = ""
        settings = ScriptSettings()
    }

    func gender(of character: SceneReaderCore.Character) -> Gender {
        settings.genders[character.name] ?? character.gender
    }

    /// Automatic voices with the user's picks on top.
    func voiceAssignments() -> [String: (voice: String, pitch: Float)] {
        guard let script else { return [:] }
        // My own character goes last so partners get the best voices.
        let ordered = script.characters.sorted {
            ($0.name == settings.myCharacter ? 1 : 0) < ($1.name == settings.myCharacter ? 1 : 0)
        }
        var result = VoiceCatalog.assign(ordered.map { ($0.name, gender(of: $0)) }, from: voices)
        for (name, voice) in settings.voices where voices.contains(where: { $0.id == voice }) {
            result[name] = (voice, 1)
        }
        if NaturalVoices.client != nil { result[""] = (NaturalVoices.prefix + "bm_george", 1) }
        return result
    }

    func refreshVoices() {
        NaturalVoices.refresh()
        voices = VoiceCatalog.all()
    }

    func preview(_ name: String) {
        guard let script else { return }
        let line = script.scenes.lazy.flatMap(\.elements).first { $0.speaker == name }?.spoken
        let assigned = voiceAssignments()[name]
        previewSpeaker.speak(String((line ?? "Hello, I'm \(name).").prefix(140)),
                             voice: assigned?.voice, pitch: assigned?.pitch ?? 1, rate: rate)
    }

    func startRehearsal(from index: Int = 0) {
        guard let script, let me = settings.myCharacter,
              script.scenes.indices.contains(settings.sceneID) else { return }
        previewSpeaker.stop()
        let session = Rehearsal(
            scene: script.scenes[settings.sceneID], me: me, voices: voiceAssignments(),
            options: .init(cuesOnly: mode == .cuesOnly, readDirections: readDirections,
                           hideMyLines: hideMyLines, cutInWindow: cutIn ? cutInWindow : nil, strictness: strictness, rate: rate))
        rehearsal = session
        session.start(at: index)
    }

    func endRehearsal() {
        rehearsal?.shutDown()
        rehearsal = nil
    }
}
