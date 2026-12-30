import SceneReaderCore
import SwiftUI

/// Where I say how the names in the script are pronounced.
struct PronunciationsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let scene: ScriptScene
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
                section("Characters", names.filter(\.isCharacter))
                section("Also said in \(scene.title)", others.filter { $0.scenes.contains(scene.id) })
                section("Elsewhere in the script", others.filter { !$0.scenes.contains(scene.id) })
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
            .map { ScriptName(word: $0, isCharacter: false, count: 0, scenes: [scene.id]) }
        return (mine + model.names).filter { search.isEmpty || $0.word.localizedCaseInsensitiveContains(search) }
    }

    private var others: [ScriptName] { names.filter { !$0.isCharacter } }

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
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    private var saved: String { model.settings.sounds?[name.word] ?? "" }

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
            TextField("Sounds like…", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isEditing)
                .onSubmit(save)
            Button {
                save()
                model.previewSound(of: name.word)
            } label: { Image(systemName: "play.fill") }
                .help("Hear it")
        }
        .padding(.vertical, 2)
        .onAppear { draft = saved }
        .onDisappear(perform: save)
        .onChange(of: saved) { draft = saved }
        .onChange(of: isEditing) { if !isEditing { save() } }
    }

    private func save() {
        if draft != saved { model.setSound(draft, for: name.word) }
    }
}
