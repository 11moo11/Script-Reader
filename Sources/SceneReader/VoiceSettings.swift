import SceneReaderCore
import SwiftUI

/// Runs `setup-voices.sh` from inside the app.
@MainActor
final class VoiceInstaller: ObservableObject {
    @Published private(set) var installing: VoiceEngine?
    @Published private(set) var progress = ""
    @Published private(set) var problem: String?

    func install(_ engine: VoiceEngine, finished: @escaping () -> Void) {
        guard installing == nil else { return }
        guard let script = Bundle.main.url(forResource: "setup-voices", withExtension: "sh") else {
            problem = "This copy of Scene Reader has no installer. Build it again with build.sh."
            return
        }
        installing = engine
        progress = "Starting…"
        problem = nil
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
                if !worked { self?.problem = "The installation didn't finish. Check your internet connection and try again; it carries on where it stopped." }
                finished()
            }
        }
        do { try process.run() } catch {
            installing = nil
            problem = error.localizedDescription
        }
    }
}

struct VoiceSettings: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var installer: VoiceInstaller

    private var canRun: Bool {
        #if arch(arm64)
        return true
        #else
        return !model.engine.takesDirection
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Voices").font(.headline)
            Picker("Partners' lines are spoken by", selection: $model.engine) {
                ForEach(VoiceEngine.allCases) { Text($0.name).tag($0) }
            }
            .disabled(model.rehearsal != nil)
            Text(model.rehearsal == nil ? model.engine.summary : "Finish your rehearsal to change this.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            status
        }
    }

    @ViewBuilder private var status: some View {
        if let installing = installer.installing {
            HStack {
                ProgressView().controlSize(.small)
                Text("\(installing.name): \(installer.progress)").monospacedDigit()
            }
        } else if !NaturalVoices.isInstalled(model.engine) {
            if canRun, let size = model.engine.download {
                Button("Install (\(size))") {
                    installer.install(model.engine) { model.refreshVoices() }
                }
                Text("Free, and runs entirely on this Mac.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("This needs a Mac with Apple silicon.").foregroundStyle(.secondary)
            }
        } else if model.engine != .mac {
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        }
        if let problem = installer.problem {
            Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}
