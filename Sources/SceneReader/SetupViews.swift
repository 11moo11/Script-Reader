import SceneReaderCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if let rehearsal = model.rehearsal {
                RehearsalView(rehearsal: rehearsal, backdrop: model.backdrop)
            } else if let script = model.script {
                SetupView(script: script)
            } else {
                WelcomeView()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard model.rehearsal == nil, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, ["pdf", "txt"].contains(url.pathExtension.lowercased()) else { return }
                Task { @MainActor in model.open(url) }
            }
            return true
        }
        .overlay {
            if let status = model.status {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(status)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("Couldn't open the script", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "theatermasks")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Drop your script here").font(.title2)
            Text("PDF or plain text").foregroundStyle(.secondary)
            Button("Open Script…") { model.chooseFile() }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    let script: Script
    @State private var showsNotes = false
    @State private var showsSounds = false

    private var scene: ScriptScene {
        script.scenes[min(model.settings.sceneID, script.scenes.count - 1)]
    }

    var body: some View {
        HSplitView {
            sceneList.frame(minWidth: 210, idealWidth: 240, maxWidth: 340)
            VStack(spacing: 0) {
                ScrollView { details.padding(20) }
                Divider()
                startBar.padding(14)
            }
            .frame(minWidth: 560, maxWidth: .infinity)
        }
        .sheet(isPresented: $showsNotes, onDismiss: { model.countRecorded() }) {
            DeliveryNotesView(scene: scene)
        }
        .sheet(isPresented: $showsSounds, onDismiss: { model.countRecorded() }) {
            PronunciationsView(scene: scene)
        }
        .onAppear { model.countRecorded() }
        .onChange(of: model.settings.sceneID) { sceneChanged() }
        .onChange(of: model.settings.myCharacter) { sceneChanged() }
        .onChange(of: model.settings.voices) { sceneChanged() }
        .onChange(of: model.settings.genders) { sceneChanged() }
        .onChange(of: model.settings.sounds) { sceneChanged() }
    }

    private func sceneChanged() {
        model.stopRecording()
        model.countRecorded()
    }

    private var sceneList: some View {
        List(selection: Binding<Int?>(
            get: { model.settings.sceneID },
            set: { if let id = $0 { model.settings.sceneID = id } }
        )) {
            Section(model.fileName) {
                ForEach(script.scenes) { scene in
                    let mine = model.settings.myCharacter.map { scene.lineCount(for: $0) } ?? 0
                    VStack(alignment: .leading) {
                        HStack {
                            Text(scene.title)
                            Spacer()
                            if let page = scene.page, model.backdrop != nil {
                                Text("PDF p. \(page + 1)").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        Text(scene.speakersInOrder.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(mine > 0 ? "You have \(mine) line\(mine == 1 ? "" : "s")"
                                      : "\(scene.speakers.count) characters")
                            .font(.caption)
                            .foregroundStyle(mine > 0 ? Color.accentColor : Color.secondary)
                    }
                    .tag(scene.id)
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Picker("I'm playing", selection: $model.settings.myCharacter) {
                    Text("Choose a character").tag(String?.none)
                    ForEach(script.characters) { c in
                        Text("\(c.name) (\(c.lineCount) lines)").tag(String?.some(c.name))
                    }
                }
                .frame(maxWidth: 360)
                Spacer()
                Button("Other Script…") { model.chooseFile() }
                Button("Close") { model.close() }
            }

            GroupBox("Voices in \(scene.title)") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(script.characters.filter { scene.speakers.contains($0.name) }) { c in
                        characterRow(c)
                    }
                    Text(NaturalVoices.client != nil || model.engine == .mac
                         ? "Spoken by \(model.engine.name)."
                         : "\(model.engine.name) isn't installed yet. Until it is, you'll hear the Mac's voices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        SettingsLink { Text("Change Engine…") }
                        Button("Pronunciations…") { showsSounds = true }
                        if model.takesDirection {
                            Button("Delivery Notes…") { showsNotes = true }
                        }
                        Button("Reset Voices") { model.settings.voices = [:] }
                            .help("Let Scene Reader choose everyone's voice again")
                            .disabled(model.settings.voices.isEmpty)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("Practice") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Mode", selection: $model.mode) {
                        ForEach(PracticeMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                    Toggle("Hide my lines until I say them", isOn: $model.hideMyLines)
                    Toggle("Let me cut in near the end of my partner's line", isOn: $model.cutIn)
                    LabeledContent("How early I can cut in") {
                        Slider(value: Binding(
                            get: { model.cutInWindow },
                            // Half seconds, without the tick marks that `step` draws.
                            set: { model.cutInWindow = ($0 * 2).rounded() / 2 }
                        ), in: 1...10) {
                            EmptyView()
                        } minimumValueLabel: { Text("1 s") } maximumValueLabel: { Text("10 s") }
                        .frame(width: 280)
                        Text("\(model.cutInWindow.formatted()) s")
                            .fixedSize()
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .disabled(!model.cutIn)
                    Toggle("Read stage directions aloud", isOn: $model.readDirections)
                        .disabled(model.mode == .cuesOnly)
                    LabeledContent("How exact I must be") {
                        Slider(value: $model.strictness, in: 0.4...0.95) {
                            EmptyView()
                        } minimumValueLabel: { Text("Loose") } maximumValueLabel: { Text("Exact") }
                        .frame(width: 280)
                    }
                    LabeledContent("Partner speed") {
                        Slider(value: $model.rate, in: 0.7...1.3) {
                            EmptyView()
                        } minimumValueLabel: { Text("Slow") } maximumValueLabel: { Text("Fast") }
                        .frame(width: 280)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func characterRow(_ c: SceneReaderCore.Character) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(c.name + (c.name == model.settings.myCharacter ? " (you)" : ""))
                if !c.about.isEmpty {
                    Text(c.about).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("Gender", selection: Binding(
                get: { model.gender(of: c) },
                set: {
                    model.settings.genders[c.name] = $0
                    model.settings.voices[c.name] = nil
                }
            )) {
                Text("Female").tag(Gender.female)
                Text("Male").tag(Gender.male)
                Text("Unsure").tag(Gender.unknown)
            }
            .labelsHidden()
            .frame(width: 100)

            Picker("Voice", selection: Binding(
                get: { model.voiceAssignments()[c.name]?.voice ?? "" },
                set: { model.settings.voices[c.name] = $0 }
            )) {
                ForEach(model.voices) { Text($0.label).tag($0.id) }
            }
            .labelsHidden()
            .frame(width: 230)

            Button { model.preview(c.name) } label: { Image(systemName: "play.fill") }
                .help("Hear this voice")
        }
    }

    private var startBar: some View {
        let mine = model.settings.myCharacter.map { scene.lineCount(for: $0) } ?? 0
        return HStack {
            Text(model.settings.myCharacter == nil ? "Choose who you're playing."
                 : mine == 0 ? "Your character has no lines in this scene."
                 : "Headphones are a good idea.")
                .foregroundStyle(.secondary)
            Spacer()
            if mine > 0, let recorded = model.recorded {
                if recorded.done == recorded.of {
                    Label("Scene recorded", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                } else if model.isRecording {
                    ProgressView(value: Double(recorded.done), total: Double(recorded.of)).frame(width: 90)
                    Text("\(recorded.done) of \(recorded.of) lines").monospacedDigit().foregroundStyle(.secondary)
                    Button("Stop") { model.stopRecording() }
                } else {
                    Button("Record Scene First") { model.recordScene() }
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
