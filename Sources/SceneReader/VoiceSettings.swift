import SceneReaderCore
import SwiftUI

/// Runs `setup-voices.sh` from inside the app.
@MainActor
final class VoiceInstaller: ObservableObject {
    @Published private(set) var installing: VoiceEngine?
    /// Still to come after the current one.
    @Published private(set) var waiting: [VoiceEngine] = []
    @Published private(set) var progress = ""
    @Published private(set) var problem: String?

    private var finished: ((VoiceEngine) -> Void)?
    private var failed: [String] = []

    /// Installs these one after another, calling `finished` for each success.
    func install(_ engines: [VoiceEngine], finished: @escaping (VoiceEngine) -> Void) {
        self.finished = finished
        problem = nil
        failed = []
        for engine in engines where engine != installing && !waiting.contains(engine) { waiting.append(engine) }
        if installing == nil { installNext() }
    }

    func dismissProblem() {
        problem = nil
        failed = []
    }

    private func installNext() {
        guard !waiting.isEmpty else { return }
        run(waiting.removeFirst())
    }

    private func run(_ engine: VoiceEngine) {
        guard let script = Bundle.main.url(forResource: "setup-voices", withExtension: "sh") else {
            problem = "This copy of Scene Reader has no installer. Build it again with build.sh."
            waiting = []
            return
        }
        installing = engine
        progress = "Starting…"
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, engine.rawValue]
        process.standardOutput = output
        process.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            // The last line that is ours, rather than a library's.
            let ours = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                .last { $0.hasPrefix("Downloading") || $0.hasPrefix("Setting up") || $0.hasPrefix("Testing") }
            guard let ours else { return }
            Task { @MainActor in self?.progress = String(ours) }
        }
        process.terminationHandler = { [weak self] ended in
            let worked = ended.terminationStatus == 0
            Task { @MainActor in
                self?.installing = nil
                if !worked { self?.failed.append(engine.name) }
                if let failed = self?.failed, !failed.isEmpty {
                    self?.problem = "\(failed.joined(separator: " and ")) didn't finish installing. Check your internet connection and try again in Settings; it carries on where it stopped."
                }
                if worked { self?.finished?(engine) }
                self?.installNext()
            }
        }
        do { try process.run() } catch {
            installing = nil
            waiting = []
            problem = error.localizedDescription
        }
    }
}

/// What is being installed, wherever it is worth showing.
struct InstallProgress: View {
    @EnvironmentObject var installer: VoiceInstaller

    var body: some View {
        if let installing = installer.installing {
            HStack {
                ProgressView().controlSize(.small)
                Text("\(installing.name) · \(installer.progress)").monospacedDigit()
                if !installer.waiting.isEmpty {
                    Text("Then \(installer.waiting.map(\.name).joined(separator: ", "))").foregroundStyle(.secondary)
                }
            }
        }
        if let problem = installer.problem {
            HStack(alignment: .top) {
                // Without a least width, the window makes room for the text
                // at its narrowest, which is very tall.
                Text(problem).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 400, alignment: .leading)
                Button { installer.dismissProblem() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Dismiss")
            }
        }
    }
}

struct VoiceSettings: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var installer: VoiceInstaller
    @State private var sizes: [VoiceEngine: Int64] = [:]
    @State private var removing: VoiceEngine?
    @State private var isDeleting = false
    @State private var problem: String?

    /// Those that can speak now, and the chosen one even if it is missing.
    private var choices: [VoiceEngine] {
        VoiceEngine.allCases.filter { $0 == model.engine || NaturalVoices.isInstalled($0) }
    }

    private var isBusy: Bool { model.rehearsal != nil || isDeleting }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voices").font(.headline)
            Picker("Partners' lines are spoken by", selection: $model.engine) {
                ForEach(choices) { Text($0.name).tag($0) }
            }
            .disabled(isBusy)
            if model.rehearsal != nil {
                Text("Finish your rehearsal to change voices.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(VoiceEngine.allCases) { engine in
                    if engine != .mac { Divider() }
                    row(engine).padding(.vertical, 8)
                }
            }
            InstallProgress()
            if let problem {
                Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: installer.installing) { await measure() }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { engine in
            Button("Remove", role: .destructive) { remove(engine) }
        } message: { engine in
            Text("This deletes the voices and the lines recorded with them\(sizes[engine].map { " and frees about " + $0.formatted(.byteCount(style: .file)) } ?? ""). Your scripts, notes and pronunciations stay. You can install it again at any time.")
        }
    }

    private func row(_ engine: VoiceEngine) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.name)
                Text(engine.summary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if engine == .mac {
                Text("Included").foregroundStyle(.secondary)
            } else if installer.installing == engine {
                ProgressView().controlSize(.small)
            } else if installer.waiting.contains(engine) {
                Text("Waiting").foregroundStyle(.secondary)
            } else {
                if let size = sizes[engine] {
                    Text(size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary).monospacedDigit()
                    // Qwen and Ming share software, so leave it alone while
                    // the other is being installed.
                    Button("Remove…") { removing = engine }
                        .disabled(isBusy || installer.installing != nil)
                }
                if !NaturalVoices.isInstalled(engine) {
                    if engine.canRunHere {
                        Button(sizes[engine] == nil ? "Install (\(engine.download ?? ""))" : "Finish Installing") {
                            installer.install([engine]) { model.voiceInstalled($0) }
                        }
                        .disabled(isDeleting)
                    } else {
                        Text("Needs Apple silicon").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func measure() async {
        sizes = await Task.detached {
            Dictionary(uniqueKeysWithValues: VoiceEngine.allCases.compactMap { engine in
                NaturalVoices.size(of: engine).map { (engine, $0) }
            })
        }.value
    }

    private func remove(_ engine: VoiceEngine) {
        isDeleting = true
        problem = nil
        Task {
            do { try await model.removeVoice(engine) } catch {
                problem = "\(engine.name) couldn't be removed: \(error.localizedDescription)"
            }
            await measure()
            isDeleting = false
        }
    }
}
