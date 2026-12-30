import SceneReaderCore
import SwiftUI

/// Where I say how the names in the script are pronounced.
struct PronunciationsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var newWord = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pronunciations").font(.headline)
                Text("Write each name the way it sounds, with hyphens between syllables: “RYE-ah” for Raja. If a voice stumbles, try it as one word: “Hanoosh”. Leave a name empty if it already sounds right.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Search names", text: $search).textFieldStyle(.roundedBorder)
            }
            .padding(16)
            Divider()
            List {
                section("Characters", names.filter(belongs))
                section("Off stage", names.filter(isOffStage))
                section("Also said in the play", names.filter { !belongs($0) && !isOffStage($0) })
            }
            Divider()
            HStack {
                TextField("Another word", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .onSubmit(addWord)
                Button("Add", action: addWord).disabled(trimmedWord.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 600)
        .onDisappear { model.previewSpeaker.stop() }
    }

    /// Names from the script, after any words I added myself.
    private var names: [ScriptName] {
        let found = Set(model.names.map { $0.word.lowercased() })
        let mine = (model.settings.sounds ?? [:]).keys.filter { !found.contains($0.lowercased()) }.sorted()
            .map { ScriptName(word: $0, isCharacter: false, count: 0, scenes: []) }
        return (mine + model.names).filter { search.isEmpty || $0.word.localizedCaseInsensitiveContains(search) }
    }

    private func isOffStage(_ name: ScriptName) -> Bool {
        !belongs(name) && model.settings.offStage?.contains(name.word) == true
    }

    private func belongs(_ name: ScriptName) -> Bool {
        name.isCharacter || (model.settings.otherNames ?? [:]).values.contains { $0.contains(name.word) }
    }

    @ViewBuilder private func section(_ title: String, _ names: [ScriptName]) -> some View {
        if !names.isEmpty {
            Section(title) { ForEach(names) { SoundRow(name: $0) } }
        }
    }

    private var trimmedWord: String { newWord.trimmingCharacters(in: .whitespaces) }

    private func addWord() {
        guard !trimmedWord.isEmpty else { return }
        // Listed as soon as it has a sound, so start with the word itself.
        if !model.names.contains(where: { $0.word.lowercased() == trimmedWord.lowercased() }) {
            model.setSound(trimmedWord, for: trimmedWord)
        }
        search = trimmedWord
        newWord = ""
    }
}

private struct SoundRow: View {
    @EnvironmentObject var model: AppModel
    let name: ScriptName

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name.word)
                if name.count > 0 {
                    Text("Said in \(name.count) line\(name.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 170, alignment: .leading)
            SoundField(word: name.word)
        }
        .padding(.vertical, 2)
    }
}

/// How one name sounds, with a button to hear it.
struct SoundField: View {
    @EnvironmentObject var model: AppModel
    let word: String
    var prompt = "Sounds like…"
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    private var saved: String { model.settings.sounds?[word] ?? "" }

    var body: some View {
        HStack {
            TextField("How \(word) sounds", text: $draft, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($isEditing)
                .onSubmit(save)
            Button {
                save()
                model.previewSound(of: word)
            } label: { Image(systemName: "play.fill") }
                .help("Hear “\(word)”")
        }
        .onAppear { draft = saved }
        .onDisappear(perform: save)
        .onChange(of: saved) { draft = saved }
        .onChange(of: isEditing) { if !isEditing { save() } }
    }

    private func save() {
        if draft != saved { model.setSound(draft, for: word) }
    }
}
