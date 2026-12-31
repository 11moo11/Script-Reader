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
    @State private var showsSounds = false
    @Environment(\.theme) private var theme
    @EnvironmentObject private var finder: LineFinder
    @FocusState private var isSearching: Bool

    private var mine: Int { model.settings.myCharacter.map { scene.lineCount(for: $0) } ?? 0 }
    private var spoken: Int { scene.elements.filter { $0.kind == .dialogue }.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.title).font(.title.bold())
                    if let me = model.settings.myCharacter, mine > 0 {
                        Text("\(me), \(count(mine, "line"))").foregroundStyle(.secondary)
                    } else if model.directs {
                        Text("Director, \(count(spoken, "line")) to watch").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if page == .script { FindField(isFocused: $isSearching) }
                Picker("Show", selection: $page) { ForEach(PartPage.allCases) { Text($0 == .practice && model.directs ? "Watch" : $0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .banner()
            if page == .practice {
                practice.id(scene.id)
            } else {
                Divider()
                ScriptPageView(scene: scene).id(scene.id)
            }
            Divider()
            startBar.padding(14)
        }
        .background(theme.page)
        .background {
            Button("Find") {
                page = .script
                // Once the field is there.
                DispatchQueue.main.async { isSearching = true }
            }
            .keyboardShortcut("f")
            .hidden()
        }
        .sheet(isPresented: $showsSounds) { SoundCuesView(scene: scene) }
        .sheet(isPresented: $showsNotes) {
            DeliveryNotesView(scene: scene)
        }
    }

    private var practice: some View {
        Form {
            Section {
                if model.directs {
                    Toggle("Go on to the next part when this one ends", isOn: $model.playsOn)
                } else {
                    Picker("Rehearse", selection: $model.mode) {
                        ForEach(PracticeMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Hide my lines until I say them", isOn: $model.hideMyLines)
                }
                Toggle("Read stage directions aloud", isOn: $model.readDirections)
                    .disabled(model.mode == .cuesOnly && !model.directs)
                if !SoundBoard.available.isEmpty {
                    Toggle("Play sound effects from the stage directions", isOn: $model.playsSounds)
                    if model.playsSounds {
                        let count = model.soundCues(in: scene).count
                        LabeledContent(count == 0 ? "None in this part" : "\(count) in this part") {
                            if count > 0 { Button("Sound Effects…") { showsSounds = true } }
                        }
                    }
                }
            }
            Section("Timing") {
                LabeledContent(model.directs ? "Speaking speed" : "Partner speed") {
                    slider($model.rate, in: 0.7...1.3, "Slow", "Fast")
                }
                if !model.directs {
                    LabeledContent("How exact I must be") {
                        slider($model.strictness, in: 0.4...0.95, "Loose", "Exact")
                    }
                    Toggle("Let me cut in near the end of my partner's line", isOn: $model.cutIn)
                }
                if model.cutIn, !model.directs {
                    LabeledContent("How early I can cut in") {
                        Text("\(model.cutInWindow.formatted()) s").monospacedDigit().foregroundStyle(.secondary)
                        // Half seconds, without the tick marks that `step` draws.
                        slider(Binding(get: { model.cutInWindow },
                                       set: { model.cutInWindow = ($0 * 2).rounded() / 2 }),
                               in: 1...10, "1 s", "10 s")
                    }
                }
            }
            if !model.directs {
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
                    VoiceCheckRow()
                }
            }
            Section(model.directs ? "Cast" : "Partners") {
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
        .scrollContentBackground(.hidden)
    }

    private func slider(_ value: Binding<Double>, in range: ClosedRange<Double>,
                        _ low: String, _ high: String) -> some View {
        Slider(value: value, in: range) { EmptyView() }
            minimumValueLabel: { Text(low).foregroundStyle(Color.secondary).frame(width: 42, alignment: .trailing) }
            maximumValueLabel: { Text(high).foregroundStyle(Color.secondary).frame(width: 42, alignment: .leading) }
            .font(.callout)
            .frame(width: 280)
    }

    private var startBar: some View {
        HStack {
            if model.role == nil {
                Button("Choose Your Role…") { model.settings.showsWholePlay = true }.controlSize(.large)
            } else if model.directs {
                if spoken == 0 { Text("Nobody speaks in this part.").foregroundStyle(.secondary) }
            } else if mine == 0 {
                Text("Your character has no lines in this part.").foregroundStyle(.secondary)
            }
            Spacer()
            Button(model.directs ? "Watch This Part" : "Start Rehearsal") { model.prepareRehearsal() }
                .keyboardShortcut(model.isCorrecting || isSearching ? nil : .defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled((model.directs ? spoken : mine) == 0)
        }
    }
}

/// Looks for a line, here first and then in the rest of the play.
private struct FindField: View {
    @EnvironmentObject var finder: LineFinder
    @FocusState.Binding var isFocused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find a line", text: $finder.query)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit {
                    finder.move(by: 1)
                    isFocused = true
                }
                .onExitCommand {
                    finder.query = ""
                    isFocused = false
                }
            if !finder.query.isEmpty {
                Text(finder.count).font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                step("chevron.up", "Previous", by: -1).keyboardShortcut("g", modifiers: [.command, .shift])
                step("chevron.down", "Next", by: 1).keyboardShortcut("g")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .frame(minWidth: 120, idealWidth: 240, maxWidth: 240)
        .help("Finds words in the whole play. Return goes to the next line.")
    }

    private func step(_ symbol: String, _ name: String, by change: Int) -> some View {
        Button { finder.move(by: change) } label: { Image(systemName: symbol).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .disabled(finder.hits.isEmpty)
            .help(name)
            .accessibilityLabel(name)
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
