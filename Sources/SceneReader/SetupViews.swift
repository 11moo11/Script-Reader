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
                RehearsalView(rehearsal: rehearsal, backdrop: model.backdrop).id(ObjectIdentifier(rehearsal))
            } else if let stage = model.stage {
                StageView(stage: stage)
            } else if let script = model.script {
                SetupView(script: script)
            } else {
                LibraryView()
            }
        }
        .themed(model.palette)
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

    @StateObject private var finder = LineFinder()
    @Environment(\.theme) private var theme
    private static let wholePlay = -1

    /// Starts on the whole play until I've said who I am.
    private var showsWholePlay: Bool { model.settings.showsWholePlay ?? (model.role == nil) }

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
                    PartView(scene: scene)
                }
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .environmentObject(finder)
        .onAppear {
            finder.model = model
            if !library.hasScanned { library.refresh() }
        }
        .onChange(of: model.settings.sceneID) { sceneChanged() }
        .onChange(of: model.role) { sceneChanged() }
        .onChange(of: model.settings.voices) { sceneChanged() }
        .onChange(of: model.settings.sceneVoices) { sceneChanged() }
        .onChange(of: model.settings.genders) { sceneChanged() }
        .onChange(of: model.settings.sounds) { sceneChanged() }
        .onChange(of: model.settings.marks) { sceneChanged() }
        .onChange(of: model.settings.corrections) { sceneChanged() }
        .onChange(of: model.partnersReact) { sceneChanged() }
        .onChange(of: model.readsScenes) { sceneChanged() }
    }

    private func sceneChanged() { model.stopRecording() }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Button { model.close() } label: { Label("Productions", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                    .environment(\.click, .page)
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
            ).sounding { _ in .page }) {
                Label { Text("Full Production") } icon: { Image(systemName: "theatermasks").foregroundStyle(theme.accent) }
                    .padding(.vertical, 4)
                    .tag(Self.wholePlay)
                    .listRowBackground(selection(showsWholePlay))
                ForEach(script.scenes) { part in
                    row(part).tag(part.id).listRowBackground(selection(!showsWholePlay && part.id == scene.id))
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(theme.sidebar)
    }

    private func selection(_ isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(isSelected ? theme.fill.opacity(0.35) : .clear)
            .padding(.horizontal, 10)
            .background { PlainSelection() }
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
                .foregroundStyle(mine > 0 ? theme.accent : Color.secondary)
        }
    }
}

/// Stops the list around it from marking its selection in the Mac's accent
/// colour, whatever the production's colours are.
private struct PlainSelection: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // The list may only be put together after this.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            var view = superview
            while let next = view, !(next is NSTableView) { view = next.superview }
            guard let table = view as? NSTableView, table.selectionHighlightStyle != .none else { return }
            table.selectionHighlightStyle = .none
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }
}

/// "1 line", "2 lines".
func count(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }
