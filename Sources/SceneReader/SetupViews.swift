import SceneReaderCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: Library

    var body: some View {
        Group {
            if !model.onboarded {
                OnboardingView()
            } else if let rehearsal = model.rehearsal {
                RehearsalView(rehearsal: rehearsal, backdrop: model.backdrop)
            } else if let stage = model.stage {
                StageView(stage: stage)
            } else if let script = model.script {
                SetupView(script: script)
            } else {
                LibraryView()
            }
        }
        // Shared, so that it stays put when one of them follows the other.
        .background { if model.onboarded, model.script == nil || model.rehearsal != nil || model.stage != nil { DarkTitleBar() } }
        .onChange(of: model.scriptURL) { if let url = model.scriptURL { library.remember(url) } }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard model.onboarded, model.rehearsal == nil, model.stage == nil, let provider = providers.first else { return false }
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

/// An open production: its parts on the left, and the chosen one, or the whole
/// play, on the right.
struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: Library
    let script: Script

    private static let wholePlay = -1

    /// Starts on the whole play until I've said who I am.
    private var showsWholePlay: Bool { model.settings.showsWholePlay ?? (model.settings.myCharacter == nil) }

    private var scene: ScriptScene {
        script.scenes[min(model.settings.sceneID, script.scenes.count - 1)]
    }

    private var title: String { model.scriptURL.map(library.title(of:)) ?? model.fileName }

    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
            Group {
                if showsWholePlay {
                    ProductionView(script: script, title: title)
                } else {
                    PartView(scene: scene).id(scene.id)
                }
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            model.countRecorded()
            if !library.hasScanned { library.refresh() }
        }
        .onChange(of: model.settings.sceneID) { sceneChanged() }
        .onChange(of: model.settings.myCharacter) { sceneChanged() }
        .onChange(of: model.settings.voices) { sceneChanged() }
        .onChange(of: model.settings.sceneVoices) { sceneChanged() }
        .onChange(of: model.settings.genders) { sceneChanged() }
        .onChange(of: model.settings.sounds) { sceneChanged() }
        .onChange(of: model.settings.marks) { sceneChanged() }
        .onChange(of: model.settings.corrections) { sceneChanged() }
        .onChange(of: model.partnersReact) { sceneChanged() }
    }

    private func sceneChanged() {
        model.stopRecording()
        model.countRecorded()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Button { model.close() } label: { Label("Productions", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                    .help("Back to all productions")
                Text(title).font(.headline).lineLimit(2).help(model.fileName)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            List(selection: Binding<Int?>(
                get: { showsWholePlay ? Self.wholePlay : scene.id },
                set: { id in
                    guard let id else { return }
                    model.settings.showsWholePlay = id == Self.wholePlay
                    if id != Self.wholePlay { model.settings.sceneID = id }
                }
            )) {
                Label("Full Production", systemImage: "theatermasks")
                    .padding(.vertical, 4)
                    .tag(Self.wholePlay)
                ForEach(script.scenes) { row($0).tag($0.id) }
            }
        }
    }

    private func row(_ scene: ScriptScene) -> some View {
        let mine = model.settings.myCharacter.map { scene.lineCount(for: $0) } ?? 0
        return VStack(alignment: .leading) {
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
            Text(mine > 0 ? "You have \(count(mine, "line"))" : count(scene.speakers.count, "character"))
                .font(.caption)
                .foregroundStyle(mine > 0 ? Color.accentColor : Color.secondary)
        }
    }
}

/// "1 line", "2 lines".
func count(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }
