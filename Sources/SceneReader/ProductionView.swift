import SceneReaderCore
import SwiftUI

/// The whole play: who I am, who everyone is, and how they sound.
struct ProductionView: View {
    @EnvironmentObject var model: AppModel
    let script: Script
    let title: String
    @State private var showsSounds = false

    var body: some View {
        Form {
            Section {
                Picker("I'm playing", selection: $model.settings.myCharacter) {
                    Text("Choose a character").tag(String?.none)
                    ForEach(script.characters) { Text($0.name).tag(String?.some($0.name)) }
                }
                if let me = model.settings.myCharacter {
                    let parts = script.scenes.filter { $0.lineCount(for: me) > 0 }
                    LabeledContent("My lines", value: count(parts.reduce(0) { $0 + $1.lineCount(for: me) }, "line"))
                    LabeledContent("I'm in", value: parts.map(\.title).formatted(.list(type: .and)))
                }
            } header: { header }
            Section("Characters") {
                if !NaturalVoices.isInstalled(model.engine) {
                    LabeledContent("\(model.engine.name) isn't installed, so you'll hear the Mac's voices.") {
                        SettingsLink { Text("Settings…") }
                    }
                }
                ForEach(script.characters) { CharacterRow(character: $0, script: script) }
            }
            Section("Pronunciations") {
                LabeledContent("Places and other names said in the play") {
                    Button("All Pronunciations…") { showsSounds = true }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsSounds, onDismiss: { model.countRecorded() }) { PronunciationsView() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            if let url = model.scriptURL, model.backdrop != nil {
                CoverView(url: url).frame(height: 130)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title.bold()).foregroundStyle(.primary)
                Text(facts).font(.body).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 8)
    }

    private var facts: String {
        let lines = script.scenes.flatMap(\.elements).filter { $0.kind == .dialogue }
        // People speak about 150 words a minute.
        let minutes = lines.reduce(0) { $0 + $1.spoken.split(separator: " ").count } / 150
        return [count(script.scenes.count, "part"), count(script.characters.count, "character"),
                count(lines.count, "line"), minutes > 0 ? "about \(minutes) min of dialogue" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct CharacterRow: View {
    @EnvironmentObject var model: AppModel
    let character: SceneReaderCore.Character
    let script: Script

    /// The words of the name that can be respelled: "Vera" of "Aunt Vera".
    private var words: [String] {
        let mine = Set(character.name.lowercased().split { !$0.isLetter }.map(String.init))
        return model.names.filter { $0.isCharacter && mine.contains($0.word.lowercased()) }.map(\.word)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(character.name + (character.name == model.settings.myCharacter ? " (you)" : "")).font(.headline)
                    Text("\(count(character.lineCount, "line")) in \(count(script.scenes.filter { $0.speakers.contains(character.name) }.count, "part"))"
                         + (character.about.isEmpty ? "" : " · \(character.about)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Picker("Gender", selection: Binding(
                    get: { model.gender(of: character) },
                    set: {
                        model.settings.genders[character.name] = $0
                        model.settings.voices[character.name] = nil
                    }
                )) {
                    Text("Female").tag(Gender.female)
                    Text("Male").tag(Gender.male)
                    Text("Unsure").tag(Gender.unknown)
                }
                .labelsHidden()
                .frame(width: 95)
                Picker("Voice", selection: Binding(
                    get: { model.voiceAssignments()[character.name]?.voice ?? "" },
                    set: { model.settings.voices[character.name] = $0 }
                )) {
                    ForEach(model.voices) { Text($0.label).tag($0.id) }
                }
                .labelsHidden()
                .frame(width: 200)
                Button { model.preview(character.name) } label: { Image(systemName: "play.fill") }
                    .help("Hear \(character.name)")
            }
            ForEach(words, id: \.self) { word in
                HStack {
                    Text(words.count == 1 ? "Sounds like" : "\(word) sounds like").foregroundStyle(.secondary)
                    SoundField(word: word, prompt: "As written")
                }
            }
        }
        .padding(.vertical, 2)
    }
}
