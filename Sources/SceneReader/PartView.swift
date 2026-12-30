import SceneReaderCore
import SwiftUI

private enum PartPage: String, CaseIterable, Identifiable {
    case practice = "Practice", script = "Script"
    var id: String { rawValue }
}

/// One part of the play: how to practise it, or its pages to mark up.
struct PartView: View {
    @EnvironmentObject var model: AppModel
    let scene: ScriptScene
    @AppStorage("partPage") private var page = PartPage.practice
    @State private var showsNotes = false

    private var mine: Int { model.settings.myCharacter.map { scene.lineCount(for: $0) } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.title).font(.title.bold())
                    if let me = model.settings.myCharacter, mine > 0 {
                        Text("\(me), \(count(mine, "line"))").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Picker("Show", selection: $page) { ForEach(PartPage.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            if page == .practice {
                practice
            } else {
                Divider()
                ScriptPageView(scene: scene)
            }
            Divider()
            startBar.padding(14)
        }
        .sheet(isPresented: $showsNotes, onDismiss: { model.countRecorded() }) {
            DeliveryNotesView(scene: scene)
        }
    }

    private var practice: some View {
        Form {
            Section {
                Picker("Rehearse", selection: $model.mode) {
                    ForEach(PracticeMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Hide my lines until I say them", isOn: $model.hideMyLines)
                Toggle("Read stage directions aloud", isOn: $model.readDirections)
                    .disabled(model.mode == .cuesOnly)
            }
            Section("Timing") {
                LabeledContent("Partner speed") {
                    slider($model.rate, in: 0.7...1.3, "Slow", "Fast")
                }
                LabeledContent("How exact I must be") {
                    slider($model.strictness, in: 0.4...0.95, "Loose", "Exact")
                }
                Toggle("Let me cut in near the end of my partner's line", isOn: $model.cutIn)
                if model.cutIn {
                    LabeledContent("How early I can cut in") {
                        Text("\(model.cutInWindow.formatted()) s").monospacedDigit().foregroundStyle(.secondary)
                        // Half seconds, without the tick marks that `step` draws.
                        slider(Binding(get: { model.cutInWindow },
                                       set: { model.cutInWindow = ($0 * 2).rounded() / 2 }),
                               in: 1...10, "1 s", "10 s")
                    }
                }
            }
            Section("My delivery") {
                if model.tone == nil {
                    ListenerRow()
                } else {
                    Toggle("Tell me how my lines came across", isOn: $model.toneFeedback)
                    Toggle(isOn: $model.partnersReact) {
                        Text("Let partners react to how I say them")
                        if !model.canReact { Text("Only Qwen can do this. Choose it in Settings.") }
                    }
                    .disabled(!model.canReact)
                }
            }
            Section("Partners") {
                ForEach(scene.speakersInOrder.filter { $0 != model.settings.myCharacter }, id: \.self) {
                    PartnerRow(name: $0, scene: scene)
                }
                if model.takesDirection {
                    LabeledContent("How each line is delivered") {
                        Button("Delivery Notes…") { showsNotes = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ value: Binding<Double>, in range: ClosedRange<Double>,
                        _ low: String, _ high: String) -> some View {
        Slider(value: value, in: range) { EmptyView() }
            minimumValueLabel: { Text(low).frame(width: 42, alignment: .trailing) }
            maximumValueLabel: { Text(high).frame(width: 42, alignment: .leading) }
            .font(.callout)
            .frame(width: 280)
    }

    private var startBar: some View {
        HStack {
            if model.settings.myCharacter == nil {
                Button("Choose Who You're Playing…") { model.settings.showsWholePlay = true }.controlSize(.large)
            } else if mine == 0 {
                Text("Your character has no lines in this part.").foregroundStyle(.secondary)
            }
            Spacer()
            if mine > 0, let recorded = model.recorded {
                if recorded.done == recorded.of {
                    Label("Part recorded", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                } else if model.isRecording {
                    ProgressView(value: Double(recorded.done), total: Double(recorded.of)).frame(width: 90)
                    Text("\(recorded.done) of \(recorded.of) lines").monospacedDigit().foregroundStyle(.secondary)
                    Button("Stop") { model.stopRecording() }
                } else {
                    Button("Record Part First") { model.recordScene() }
                        .controlSize(.large)
                        .help("Records your partners' lines now, so there are no waits while you rehearse. \(recorded.done) of \(recorded.of) are done.")
                }
            }
            Button("Start Rehearsal") { model.startRehearsal() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(mine == 0)
        }
    }
}

/// A partner's voice, which can only be changed here for this part.
private struct PartnerRow: View {
    @EnvironmentObject var model: AppModel
    let name: String
    let scene: ScriptScene

    private var voice: String { model.voiceAssignments(in: scene)[name]?.voice ?? "" }
    private var isOverridden: Bool { model.sceneVoice(of: name, in: scene) != nil }

    var body: some View {
        HStack {
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            if isOverridden {
                Picker("Voice for \(name) in \(scene.title)", selection: Binding(
                    get: { voice }, set: { model.setSceneVoice($0, for: name, in: scene) }
                )) {
                    ForEach(model.voices) { Text($0.label).tag($0.id) }
                }
                .labelsHidden()
                .frame(width: 210)
            }
            Toggle("Override voice", isOn: Binding(
                get: { isOverridden },
                set: { model.setSceneVoice($0 ? voice : nil, for: name, in: scene) }
            ))
            .toggleStyle(.checkbox)
            .fixedSize()
            .disabled(model.voices.isEmpty)
            .help("Give \(name) a different voice in \(scene.title) only")
            Button { model.preview(name, in: scene) } label: { Image(systemName: "play.fill") }
                .help("Hear \(name)")
        }
    }
}
