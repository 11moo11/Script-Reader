import SceneReaderCore
import SwiftUI

/// Where I direct my partners: how each line of the scene should be said.
struct DeliveryNotesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let scene: ScriptScene

    var body: some View {
        let notes = model.notes(for: scene)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Delivery notes for \(scene.title)").font(.headline)
                Text(model.engine == .ming
                     ? "Taken from the script. Ming picks up feelings such as angry, sad, happy, afraid or surprised, and sighs or laughs if told to."
                     : "Taken from the script. Write how you'd direct the actor: “quietly, holding back tears”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if model.canReadScenes {
                    HStack(spacing: 8) {
                        Toggle("Fill in feelings from the whole scene", isOn: $model.readsScenes)
                        if model.readingScene != nil {
                            ProgressView().controlSize(.small)
                            Text("Reading the scene…").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 6)
                    .help("Your Mac reads the scene and suggests how each line feels. The script stays on this Mac.")
                }
            }
            .padding(16)
            Divider()
            List(scene.elements.filter { $0.kind == .dialogue && $0.speaker != model.settings.myCharacter }) { element in
                NoteRow(scene: scene, element: element, note: notes[element.id] ?? "")
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 640, height: 560)
        .task(id: model.readsScenes) { await model.read(scene) }
        .onDisappear { model.previewSpeaker.stop() }
    }
}

private struct NoteRow: View {
    @EnvironmentObject var model: AppModel
    let scene: ScriptScene
    let element: ScriptElement
    let note: String
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Text(element.speaker ?? "").bold())  \(element.spoken)").lineLimit(2)
            HStack {
                TextField("Up to the actor", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($isEditing)
                    .onSubmit(save)
                if model.hasOwnNote(element) {
                    Button { model.setNote(nil, for: element) } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("Use the script's direction again")
                }
                Button {
                    save()
                    model.preview(element, in: scene)
                } label: { Image(systemName: "play.fill") }
                    .help("Hear it. A new note takes a few seconds to record.")
            }
        }
        .padding(.vertical, 4)
        .onAppear { draft = note }
        .onDisappear(perform: save)
        .onChange(of: note) { draft = note }
        .onChange(of: isEditing) { if !isEditing { save() } }
    }

    private func save() {
        let new = draft.trimmingCharacters(in: .whitespaces)
        if new != note { model.setNote(new, for: element) }
    }
}
