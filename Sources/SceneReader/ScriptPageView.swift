import SceneReaderCore
import SwiftUI

/// A part as a page of the script, with my notes in the margin.
struct ScriptPageView: View {
    @EnvironmentObject var model: AppModel
    let scene: ScriptScene
    /// The mark being written, which may not be saved yet.
    @State private var editing: ScriptMark?
    @State private var hovered: Int?
    /// The line being corrected.
    @State private var correcting: Int?

    var body: some View {
        let marks = model.marks(in: scene)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if marks.isEmpty {
                    Text("Click a line to write a note for yourself or about a character. The pencil fixes mistakes in the text.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 10)
                }
                ForEach(scene.elements) { row($0, marks[$0.id] ?? []) }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onDisappear { model.previewSpeaker.stop() }
    }

    private func row(_ element: ScriptElement, _ marks: [ScriptMark]) -> some View {
        let highlight = marks.first { $0.about == nil && $0.text.isEmpty }
        return HStack(alignment: .top, spacing: 16) {
            line(element)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(background(marks, isHovered: hovered == element.id), in: RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .topTrailing) {
                    Button { correcting = element.id } label: { Image(systemName: "pencil").padding(6).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Correct this line")
                        .accessibilityLabel("Correct this line")
                        .opacity(hovered == element.id || correcting == element.id ? 1 : 0)
                        .popover(isPresented: Binding(get: { correcting == element.id },
                                                      set: { if !$0, correcting == element.id { correcting = nil } }),
                                 arrowEdge: .bottom) {
                            LineEditor(element: element) { correcting = nil }
                        }
                }
                .contentShape(Rectangle())
                .onTapGesture { editing = ScriptMark(at: element) }
                .onHover { hovered = $0 ? element.id : hovered == element.id ? nil : hovered }
                .contextMenu {
                    Button("Add Note…") { editing = ScriptMark(at: element) }
                    Button(highlight == nil ? "Highlight" : "Remove Highlight") {
                        if let highlight { model.remove(highlight) } else { model.save(ScriptMark(at: element)) }
                    }
                    Button("Correct Text…") { correcting = element.id }
                    if element.kind == .dialogue {
                        Button("Hear This Line") { model.preview(element, in: scene) }
                    }
                }
                .popover(isPresented: isEditing { mark in
                    mark.line == element.id && !marks.contains { $0.id == mark.id }
                }, arrowEdge: .trailing) { editor }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Adds a note")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(marks.filter { !$0.text.isEmpty }) { mark in
                    Button { editing = mark } label: { MarkCard(mark: mark) }
                        .buttonStyle(.plain)
                        .popover(isPresented: isEditing { $0.id == mark.id }, arrowEdge: .leading) { editor }
                }
            }
            .frame(width: 180, alignment: .leading)
        }
    }

    @ViewBuilder private var editor: some View {
        if let editing { MarkEditor(mark: editing, scene: scene) { self.editing = nil } }
    }

    private func isEditing(_ matches: @escaping (ScriptMark) -> Bool) -> Binding<Bool> {
        Binding(get: { editing.map(matches) ?? false },
                set: { if !$0, editing.map(matches) == true { editing = nil } })
    }

    private func background(_ marks: [ScriptMark], isHovered: Bool) -> Color {
        if marks.contains(where: { $0.about == nil }) { return .yellow.opacity(0.22) }
        return isHovered ? .primary.opacity(0.05) : .clear
    }

    @ViewBuilder private func line(_ element: ScriptElement) -> some View {
        if element.kind == .direction {
            Text(element.text).font(.system(.body, design: .serif)).italic().foregroundStyle(.secondary)
        } else {
            let isMine = element.speaker == model.settings.myCharacter
            VStack(alignment: .leading, spacing: 2) {
                Text((element.speaker ?? "").uppercased())
                    .font(.caption.bold())
                    .foregroundStyle(isMine ? Color.accentColor : .secondary)
                Text(element.text).font(.system(.title3, design: .serif)).lineSpacing(3)
            }
        }
    }
}

private struct MarkCard: View {
    @EnvironmentObject var model: AppModel
    let mark: ScriptMark

    var body: some View {
        let color = mark.about == nil ? Color.yellow : .purple
        VStack(alignment: .leading, spacing: 2) {
            if let about = mark.about {
                Text(about + (mark.lasts ? ", from here on" : ", this line")).font(.caption.bold()).foregroundStyle(color)
            }
            Text(mark.text).font(.callout).multilineTextAlignment(.leading)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}

/// Corrects what a line says, and who says it.
struct LineEditor: View {
    @EnvironmentObject var model: AppModel
    let element: ScriptElement
    let close: () -> Void
    @State private var text = ""
    @State private var speaker: String?
    @FocusState private var isWriting: Bool

    /// A line needs something to say.
    private var isUsable: Bool {
        ScriptParser.spoken(text, kind: element.kind).contains { $0.isLetter || $0.isNumber }
    }

    var body: some View {
        let original = model.original(of: element)
        VStack(alignment: .leading, spacing: 12) {
            if element.kind == .dialogue {
                Picker("Said by", selection: $speaker) {
                    ForEach(model.script?.characters ?? []) { Text($0.name).tag(String?.some($0.name)) }
                }
                .fixedSize()
            }
            TextField("Text", text: $text, axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.system(.title3, design: .serif))
                .lineLimit(2...14)
                .focused($isWriting)
                .onSubmit(save)
            if let original {
                Text("Read as: \(original.speaker.map { $0 + ": " } ?? "")\(original.text)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
            HStack {
                if let original {
                    Button("Restore Original") {
                        model.correct(element, speaker: original.speaker, text: original.text)
                        close()
                    }
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!isUsable)
            }
        }
        .padding(16)
        .frame(width: 520)
        .onAppear {
            text = element.text
            speaker = element.speaker
            isWriting = true
        }
    }

    private func save() {
        guard isUsable else { return }
        if text != element.text || speaker != element.speaker { model.correct(element, speaker: speaker, text: text) }
        close()
    }
}

/// Writes or changes one mark.
struct MarkEditor: View {
    @EnvironmentObject var model: AppModel
    @State var mark: ScriptMark
    let scene: ScriptScene
    let close: () -> Void
    @FocusState private var isWriting: Bool

    private var isSaved: Bool { model.settings.marks?.contains { $0.id == mark.id } == true }
    private var text: String { mark.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Note", text: $mark.text, prompt: Text("“Breathe here” or “\(scene.speakersInOrder.first ?? "Father") is resigned”"),
                      axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
                .focused($isWriting)
                .onSubmit(save)
            Picker("About", selection: $mark.about) {
                Text("Just for me").tag(String?.none)
                Divider()
                ForEach(scene.speakersInOrder, id: \.self) {
                    Text($0 + ($0 == model.settings.myCharacter ? " (you)" : "")).tag(String?.some($0))
                }
            }
            if let about = mark.about {
                Picker("Lasts", selection: $mark.lasts) {
                    Text("From here on").tag(true)
                    Text("This line only").tag(false)
                }
                .pickerStyle(.segmented)
                Text(effect(on: about)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isSaved {
                    Button("Delete", role: .destructive) {
                        model.remove(mark)
                        close()
                    }
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(text.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 330)
        .onAppear { isWriting = true }
        // "Father is resigned" is about Father, unless I say otherwise.
        .onChange(of: mark.text) {
            if mark.about == nil, let found = ScriptMark.subject(of: mark.text, among: scene.speakersInOrder,
                                                                    called: model.settings.otherNames ?? [:]) {
                mark.about = found.name
            }
        }
    }

    private func effect(on name: String) -> String {
        guard model.takesDirection else {
            return "\(model.engine.name) can't take direction. Choose Qwen in Settings to hear this."
        }
        let isMe = name == model.settings.myCharacter
        if model.engine == .ming {
            return isMe ? "Ming can't react to how you are. Choose Qwen in Settings to hear this."
                : "Ming plays the feeling this names. With Qwen, the others react to it too."
        }
        return isMe ? "Whoever speaks to you will react to this." : "\(name) plays this, and whoever speaks to them reacts to it."
    }

    private func save() {
        guard !text.isEmpty else { return }
        mark.text = text
        if let about = mark.about, let found = ScriptMark.subject(of: text, among: [about],
                                                                 called: model.settings.otherNames ?? [:]) { mark.text = found.note }
        model.save(mark)
        close()
    }
}
