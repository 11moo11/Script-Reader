import SceneReaderCore
import SwiftUI

/// The whole play: who I am, who everyone is, and how they sound.
struct ProductionView: View {
    @EnvironmentObject var model: AppModel
    let script: Script
    let title: String
    @State private var showsSounds = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header.banner()
            form
            Divider()
            startBar.padding(14)
        }
        .background(theme.page)
    }

    private var form: some View {
        Form {
            Section {
                Picker(selection: $model.role) {
                    if model.role == nil { Text("Choose your role").tag(Role?.none) }
                    Text("Director").tag(Role?.some(.director))
                    Divider()
                    ForEach(script.charactersByName) {
                        Text($0.name).tag(Role?.some(.character($0.name)))
                    }
                } label: {
                    Text("My role")
                    if model.directs { Text("Every line is spoken for you. The microphone stays off.") }
                }
                if model.directs { Toggle("Go on to the next part when one ends", isOn: $model.playsOn) }
                if let me = model.settings.myCharacter {
                    let parts = script.scenes.filter { $0.lineCount(for: me) > 0 }
                    LabeledContent("My lines", value: count(parts.reduce(0) { $0 + $1.lineCount(for: me) }, "line"))
                    LabeledContent("I'm in", value: parts.map(\.title).formatted(.list(type: .and)))
                }
            }
            Section("Characters") {
                if !NaturalVoices.isInstalled(model.engine) {
                    LabeledContent("\(model.engine.name) isn't installed, so you'll hear the Mac's voices.") {
                        SettingsLink { Text("Settings…") }
                    }
                }
                ForEach(script.characters) { CharacterRow(character: $0, script: script) }
            }
            OffStageSection(script: script)
            Section("Pronunciations") {
                LabeledContent("Places and other names said in the play") {
                    Button("All Pronunciations…") { showsSounds = true }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheet(isPresented: $showsSounds) { PronunciationsView() }
    }

    private var startBar: some View {
        HStack {
            if model.role == nil {
                Text("Choose your role to begin.").foregroundStyle(.secondary)
            } else if model.firstPart == nil {
                Text(model.directs ? "Nobody speaks in this play." : "Your character has no lines.").foregroundStyle(.secondary)
            }
            Spacer()
            let place = script.scenes[min(model.settings.sceneID, script.scenes.count - 1)]
            if model.directs, let first = model.firstPart, place.id > first.id, !place.speakers.isEmpty {
                Button("Watch from \(place.title)") { model.goOn(to: place) }
            }
            if model.role != nil, !model.directs {
                Button("Rehearse Just My Lines") { model.startFromTheTop(justMyLines: true) }
                    .disabled(model.firstPart == nil)
                    .help("Goes through every line you have, with only the line before and the line after it")
            }
            Button(model.directs ? "Watch from the Beginning" : "Rehearse from the Top") { model.startFromTheTop() }
                .buttonStyle(.borderedProminent)
                .disabled(model.firstPart == nil)
                .help(model.directs ? "Plays the show from its first part" : "Rehearses every part you're in, one after another")
        }
        .controlSize(.large)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            if let url = model.scriptURL, model.backdrop != nil {
                CoverView(url: url).frame(height: 120)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title.bold()).foregroundStyle(.primary)
                Text(facts).font(.body).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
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

/// People who are talked about but never speak, so that I can say how their
/// names sound.
private struct OffStageSection: View {
    @EnvironmentObject var model: AppModel
    let script: Script
    @State private var newName = ""

    private var typed: String { newName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Section {
            ForEach(model.settings.offStage ?? [], id: \.self) { name in
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.headline)
                        Text(said(name)).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Sounds like").foregroundStyle(.secondary)
                        SoundField(word: name, prompt: "As written")
                        Button { model.removeOffStage(name) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove \(name)")
                            .accessibilityLabel("Remove \(name)")
                    }
                }
                .padding(.vertical, 2)
            }
            HStack {
                TextField("Name", text: $newName, prompt: Text("Add a name, spelled as in the script"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(typed.isEmpty || model.isListed(typed))
            }
            if !typed.isEmpty, model.isListed(typed) {
                Text("\(typed) is already on this page.").font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Off Stage")
                Text("People who are talked about but never speak").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func said(_ name: String) -> String {
        let lines = Pronunciation.lines(saying: name, in: script)
        return lines == 0 ? "Not said in the script. Check the spelling." : "Said in \(count(lines, "line"))"
    }

    private func add() {
        guard !typed.isEmpty, !model.isListed(typed) else { return }
        model.addOffStage(typed)
        newName = ""
    }
}

private struct CharacterRow: View {
    @EnvironmentObject var model: AppModel
    let character: SceneReaderCore.Character
    let script: Script

    @Environment(\.theme) private var theme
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
            pitch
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

    /// Let go of the slider to hear it.
    private var pitch: some View {
        let semitones = model.pitch(of: character.name)
        return HStack {
            Text("Pitch").foregroundStyle(.secondary)
            Slider(value: Binding(get: { semitones }, set: { model.setPitch(($0 * 2).rounded() / 2, for: character.name) }),
                   in: PitchShift.range) { Text("Pitch of \(character.name)") }
                minimumValueLabel: { Text("Lower").foregroundStyle(Color.secondary) }
                maximumValueLabel: { Text("Higher").foregroundStyle(Color.secondary) }
                onEditingChanged: { if !$0 { model.preview(character.name) } }
                .labelsHidden()
                .font(.callout)
                .frame(width: 280)
            Text(semitones == 0 ? "Normal" : semitones.formatted(.number.sign(strategy: .always())))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if semitones != 0 {
                Button("Reset") { model.setPitch(0, for: character.name) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(theme.accent)
                    .font(.callout)
            }
        }
        .help("In semitones. This changes the pitch everywhere in the play.")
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
            .foregroundStyle(theme.accent)
            .font(.callout)
        }
    }

    private func add() {
        model.addName(newName, to: character.name)
        isAdding = false
    }
}
