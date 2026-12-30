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

    @State private var isAdding = false
    @State private var newName = ""
    @FocusState private var isTyping: Bool

    private var words: [String] { Pronunciation.spokenWords(of: character.name) }
    private var others: [String] { model.settings.otherNames?[character.name] ?? [] }
    private var suggested: [String] { (model.suggestedNames[character.name] ?? []).filter { !others.contains($0) } }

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
                    Text(words.count == 1 && others.isEmpty ? "Sounds like" : "\(word) sounds like").foregroundStyle(.secondary)
                    SoundField(word: word, prompt: "As written")
                    Button { newName = ""; isAdding = true } label: { Image(systemName: "plus.circle") }
                        .buttonStyle(.borderless)
                        .help("Add another name people call \(character.name)")
                        .accessibilityLabel("Add another name for \(character.name)")
                        // One is enough for a name of several words.
                        .opacity(word == words.first ? 1 : 0)
                        .disabled(word != words.first)
                }
            }
            ForEach(others, id: \.self) { name in
                HStack {
                    Text("\(name) sounds like").foregroundStyle(.secondary)
                    SoundField(word: name, prompt: "As written")
                    Button { model.removeName(name, from: character.name) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Remove \(name)")
                        .accessibilityLabel("Remove \(name)")
                }
            }
            otherNames
        }
        .padding(.vertical, 2)
    }

    /// Adds what the others call them, which may not be their name in the script.
    @ViewBuilder private var otherNames: some View {
        if isAdding {
            HStack {
                Text("Also called").foregroundStyle(.secondary)
                TextField("Another name for \(character.name)", text: $newName, prompt: Text("Spelled as in the script"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($isTyping)
                    .onSubmit(add)
                    .onExitCommand { isAdding = false }
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { isAdding = false }
            }
            .onAppear { isTyping = true }
        } else if !suggested.isEmpty {
            HStack(spacing: 14) {
                ForEach(suggested, id: \.self) { name in
                    Button { model.addName(name, to: character.name) } label: { Label("Also called \(name)?", systemImage: "plus") }
                        .help("The script seems to call \(character.name) this. Click to add it.")
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .font(.callout)
        }
    }

    private func add() {
        model.addName(newName, to: character.name)
        isAdding = false
    }
}
