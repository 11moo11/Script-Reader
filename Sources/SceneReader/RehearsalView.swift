import SceneReaderCore
import SwiftUI

struct RehearsalView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var rehearsal: Rehearsal

    var body: some View {
        VStack(spacing: 0) {
            header.padding(12)
            Divider()
            if let problem = rehearsal.problem {
                Text(problem)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Color.orange.opacity(0.2))
            }
            scriptList
            Divider()
            controls.padding(12)
        }
    }

    private var header: some View {
        HStack {
            Button { model.endRehearsal() } label: { Label("Done", systemImage: "chevron.left") }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Text("\(rehearsal.scene.title) · You are \(rehearsal.me)").font(.headline)
            Spacer()
            status.frame(width: 190, alignment: .trailing)
        }
    }

    @ViewBuilder private var status: some View {
        switch rehearsal.phase {
        case .starting: Text("Getting ready…")
        case .partner: Label("Listen", systemImage: "speaker.wave.2.fill")
        case .mine:
            HStack {
                Label("Your line", systemImage: "mic.fill").foregroundStyle(.red)
                ProgressView(value: Double(rehearsal.level)).frame(width: 70)
            }
        case .paused: Label("Paused", systemImage: "pause.fill")
        case .finished: Label("End of scene", systemImage: "checkmark.circle.fill")
        }
    }

    private var scriptList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(rehearsal.playlist, id: \.self) { i in
                        row(rehearsal.scene.elements[i], index: i)
                            .id(i)
                            .contentShape(Rectangle())
                            .onTapGesture { rehearsal.jump(to: i) }
                    }
                }
                .padding(24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: rehearsal.index) { _, _ in
                if let i = rehearsal.currentElement {
                    withAnimation { proxy.scrollTo(i, anchor: .center) }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ element: ScriptElement, index: Int) -> some View {
        let current = rehearsal.currentElement == index && rehearsal.phase != .finished
        let mine = element.speaker == rehearsal.me
        if element.kind == .direction {
            Text(element.text)
                .italic()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(element.speaker ?? "")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(mine ? Color.accentColor : Color.secondary)
                if mine {
                    myLine(element, index: index, current: current)
                } else {
                    Text(element.text).font(.title3)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(current ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Words light up as they are heard.
    private func myLine(_ element: ScriptElement, index: Int, current: Bool) -> some View {
        let done = (rehearsal.playlist.firstIndex(of: index) ?? 0) < rehearsal.index
            || rehearsal.phase == .finished
        let hidden = rehearsal.options.hideMyLines && !done && !(current && rehearsal.revealed)
        let words = (current ? element.spoken : element.text).split(whereSeparator: \.isWhitespace)
        var line = Text("")
        for (i, word) in words.enumerated() {
            let heard = current && rehearsal.heard.heard.contains(i)
            let shown = hidden && !heard ? String(repeating: "▁", count: max(2, word.count)) : String(word)
            var piece = Text(shown)
            if heard { piece = piece.foregroundColor(.green).bold() }
            line = line + piece + Text(" ")
        }
        return line.font(.title2)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            Text(rehearsal.phase == .mine && !rehearsal.transcript.isEmpty
                 ? "Heard: \(rehearsal.transcript)" : " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
            HStack(spacing: 12) {
                Button("Restart") { rehearsal.restart() }
                Button("Back ←") { rehearsal.back() }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("Repeat Cue (R)") { rehearsal.repeatCue() }
                    .keyboardShortcut("r", modifiers: [])
                Button(rehearsal.phase == .paused ? "Resume (P)" : "Pause (P)") { rehearsal.togglePause() }
                    .keyboardShortcut("p", modifiers: [])
                Button("Line! (L)") { rehearsal.prompt() }
                    .keyboardShortcut("l", modifiers: [])
                    .disabled(rehearsal.phase != .mine)
                Button("Next (Space)") { rehearsal.next() }
                    .keyboardShortcut(.space, modifiers: [])
            }
        }
    }
}
