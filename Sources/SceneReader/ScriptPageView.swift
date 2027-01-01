import SceneReaderCore
import SwiftUI

/// A part as a page of the script, with my notes in the margin.
struct ScriptPageView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var finder: LineFinder
    @Environment(\.theme) private var theme
    let scene: ScriptScene
    /// The mark being written, which may not be saved yet.
    @State private var editing: ScriptMark?
    /// The line being corrected.
    @State private var correcting: Int?
    /// The line being split.
    @State private var splitting: ScriptElement?
    /// When the last correction ended.
    @State private var corrected = Date.distantPast

    var body: some View {
        let marks = model.marks(in: scene)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(scene.elements) { row($0, marks[$0.id] ?? []) }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .background(theme.paper)
            .task(id: finder.target) {
                guard let line = finder.target, scene.elements.contains(where: { $0.id == line }) else { return }
                // The heights on the way there are only guessed the first time.
                for _ in 0..<3 {
                    proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: 0.35))
                    try? await Task.sleep(for: .seconds(0.08))
                    if Task.isCancelled { return }
                }
            }
        }
        .sheet(item: $splitting) { SplitLineView(element: $0, pieces: model.pieces(of: $0)) }
        .onDisappear { model.previewSpeaker.stop() }
    }

    private func row(_ element: ScriptElement, _ marks: [ScriptMark]) -> some View {
        let highlight = marks.first { $0.about == nil && $0.text.isEmpty }
        return HStack(alignment: .top, spacing: 16) {
            line(element)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .modifier(LineBackground(color: background(marks, isCorrecting: correcting == element.id)))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { correcting = element.id }
                .onTapGesture {
                    // The click that finishes a correction does nothing else.
                    if correcting == nil, Date().timeIntervalSince(corrected) > 0.8 { editing = ScriptMark(at: element) }
                }
                .contextMenu {
                    Button("Add Note…") { editing = ScriptMark(at: element) }
                    Button(highlight == nil ? "Highlight" : "Remove Highlight") {
                        if let highlight { model.remove(highlight) } else { model.save(ScriptMark(at: element)) }
                    }
                    Button("Correct Text") { correcting = element.id }
                    if element.kind == .dialogue { Button("Split Line…") { splitting = element } }
                    if model.original(of: element) != nil {
                        Button("Restore Original Line") {
                            correcting = nil
                            model.restore(element)
                        }
                    }
                    if element.kind == .dialogue {
                        Button("Hear This Line") { model.preview(element, in: scene) }
                    }
                }
                .popover(isPresented: isEditing { mark in
                    mark.line == element.id && !marks.contains { $0.id == mark.id }
                }, arrowEdge: .trailing) { editor }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Adds a note")
                .accessibilityAction(named: "Correct Text") { correcting = element.id }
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

    private func background(_ marks: [ScriptMark], isCorrecting: Bool) -> Color? {
        if isCorrecting { return theme.accent.opacity(0.14) }
        if marks.contains(where: { $0.about == nil }) { return .yellow.opacity(0.22) }
        return nil
    }

    /// The text, with what I'm looking for marked, most of all where I am.
    private func found(in element: ScriptElement) -> Text {
        let ranges = finder.search.ranges(in: element.text)
        guard !ranges.isEmpty else { return Text(element.text) }
        var text = AttributedString(element.text)
        for range in ranges {
            guard let range = Range(range, in: text) else { continue }
            text[range].backgroundColor = element.id == finder.target ? .yellow : .yellow.opacity(0.35)
            if element.id == finder.target { text[range].foregroundColor = .black }
        }
        return Text(text)
    }

    @ViewBuilder private func line(_ element: ScriptElement) -> some View {
        if correcting == element.id {
            LineEditor(element: element) { splitting = element } close: {
                guard correcting == element.id else { return }
                correcting = nil
                corrected = Date()
            }
        } else if element.kind == .direction {
            found(in: element).font(.system(.body, design: .serif)).italic().foregroundStyle(.secondary)
        } else {
            let isMine = element.speaker == model.settings.myCharacter
            VStack(alignment: .leading, spacing: 2) {
                Text((element.speaker ?? "").uppercased())
                    .font(.caption.bold())
                    .foregroundStyle(isMine ? theme.accent : .secondary)
                found(in: element).font(.system(.title3, design: .serif)).lineSpacing(3)
            }
        }
    }
}

/// Shows which line the pointer is on, without drawing the others again as
/// they scroll past it.
private struct LineBackground: ViewModifier {
    let color: Color?
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(color ?? (isHovered ? .primary.opacity(0.05) : .clear), in: RoundedRectangle(cornerRadius: 6))
            .onHover { isHovered = $0 }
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

/// A line being corrected where it stands. Return or a click elsewhere keeps
/// the changes, and Escape drops them.
struct LineEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    let element: ScriptElement
    let split: () -> Void
    let close: () -> Void
    @State private var text: String
    @State private var speaker: String?
    @State private var isCancelled = false
    @FocusState private var isWriting: Bool

    init(element: ScriptElement, split: @escaping () -> Void, close: @escaping () -> Void) {
        self.element = element
        self.split = split
        self.close = close
        _text = State(initialValue: element.text)
        _speaker = State(initialValue: element.speaker)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if element.kind == .dialogue {
                HStack(spacing: 16) {
                    Menu {
                        Picker("Said by", selection: $speaker) {
                            ForEach(model.script?.charactersByName ?? []) { Text($0.name).tag(String?.some($0.name)) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text("\((speaker ?? "").uppercased()) \(Image(systemName: "chevron.up.chevron.down"))").font(.caption.bold())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(theme.accent)
                    .help("Change who says this")
                    Button {
                        save()
                        // Saved already.
                        isCancelled = true
                        close()
                        split()
                    } label: { Label("Split Line…", systemImage: "scissors").font(.caption.bold()) }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.accent)
                        .help("Share this line out between several people")
                }
            }
            TextField("Text of the line", text: $text, axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(element.kind == .dialogue ? .system(.title3, design: .serif) : .system(.body, design: .serif).italic())
                .lineSpacing(element.kind == .dialogue ? 3 : 0)
                .focused($isWriting)
                .onSubmit(close)
                .onExitCommand {
                    isCancelled = true
                    close()
                }
        }
        .background { ClickOutside(action: close).padding(.horizontal, -10).padding(.vertical, -6) }
        .onAppear { model.isCorrecting = true }
        .task {
            // The click that opened this is still being handled, and would
            // take the cursor away again.
            try? await Task.sleep(for: .seconds(0.05))
            isWriting = true
        }
        .onChange(of: isWriting) { if !isWriting { close() } }
        .onDisappear {
            model.isCorrecting = false
            save()
        }
    }

    private func save() {
        // A line needs something to say.
        guard !isCancelled, text != element.text || speaker != element.speaker,
              ScriptParser.spoken(text, kind: element.kind).contains(where: { $0.isLetter || $0.isNumber }) else { return }
        model.correct(element, speaker: speaker, text: text)
    }
}

/// Notices clicks in the window that aren't on it, which still do what they do.
private struct ClickOutside: NSViewRepresentable {
    let action: () -> Void

    final class Watcher: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window === self.window,
                   !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.action() }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.action = action }
    static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.stop() }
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
