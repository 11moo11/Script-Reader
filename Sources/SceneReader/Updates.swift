import AppKit
import SceneReaderCore
import SwiftUI

@MainActor
final class UpdateModel: ObservableObject {
    enum State: Equatable {
        case idle, checking, upToDate, newerThanGitHub
        case available(Updater.Release)
        case working(String)
        case readyToRestart
        case failed(String)
    }

    @Published private(set) var state = State.idle
    @Published private(set) var buildLog: URL?
    /// Where the updated app is.
    private var updated = Bundle.main.bundleURL

    /// The commit this app was built from; `build.sh` records it.
    let installed = Bundle.main.object(forInfoDictionaryKey: "SRCommit") as? String

    var version: String {
        guard let installed, !installed.isEmpty else { return "Unknown version" }
        return "Version \(installed.prefix(7))"
    }

    var isBusy: Bool {
        switch state {
        case .checking, .working: return true
        default: return false
        }
    }

    func check() {
        guard !isBusy, state != .readyToRestart else { return }
        state = .checking
        Task {
            do {
                switch try await Updater.check(installed: installed) {
                case .upToDate: state = .upToDate
                case .newerThanGitHub: state = .newerThanGitHub
                case .available(let release): state = .available(release)
                }
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func install(_ release: Updater.Release) {
        let app = Bundle.main.bundleURL
        let parent = app.deletingLastPathComponent().path
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: parent) else {
            state = .failed("Full Company can't replace itself where it is. Move it to your Applications folder and reopen it.")
            return
        }
        let files = FileManager.default
        let work = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SceneReader/update")
        let voices = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SceneReader/kokoro")
        let log = work.appendingPathComponent("build.log")
        buildLog = nil
        state = .working("Downloading…")
        Task {
            do {
                let archive = try await Updater.download(release, to: work)
                state = .working("Building the new version. This takes a minute or two…")
                buildLog = log
                updated = try await Task.detached(priority: .userInitiated) {
                    let new = try Updater.build(archive: archive, commit: release.commit, in: work, log: log)
                    let place = try Updater.replace(app, with: new)
                    try Updater.refreshVoiceHelper(from: work.appendingPathComponent("source"), installed: voices)
                    return place
                }.value
                state = .readyToRestart
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func restart() {
        // Each build has a new signature, which makes macOS distrust the old
        // permissions. Clearing them means it simply asks again.
        for service in ["Microphone", "SpeechRecognition"] {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", service, Bundle.main.bundleIdentifier ?? "local.scenereader"]
            if (try? reset.run()) != nil { reset.waitUntilExit() }
        }
        // Wait for this copy to quit, then open the new one.
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open \"$1\"",
                            String(ProcessInfo.processInfo.processIdentifier), updated.path]
        do {
            try reopen.run()
            NSApp.terminate(nil)
        } catch {
            state = .failed("The update is installed. Quit and reopen Full Company to use it.")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdateModel
    @EnvironmentObject var library: Library
    @AppStorage(InterfaceSounds.tuningKey) private var tunesUp = true
    @AppStorage(InterfaceSounds.clicksKey) private var clicks = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VoiceSettings()
            Divider()
            VoiceCheckRow()
            Divider()
            Text("Scripts").font(.headline)
            HStack {
                Text(library.folder.isEmpty ? "No folder chosen" : (library.folder as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Change…") { library.chooseFolder() }
            }
            Divider()
            Text("Sounds").font(.headline)
            Toggle("Tune the orchestra when Full Company opens", isOn: $tunesUp)
            Toggle("Footsteps for buttons and rustling pages", isOn: $clicks)
            Divider()
            Text("Updates").font(.headline)
            Text(updater.version).foregroundStyle(.secondary)
            status
            Text("Updates come from github.com/\(Updater.repository) and are built on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
    }

    @ViewBuilder private var status: some View {
        switch updater.state {
        case .idle:
            checkButton
        case .checking:
            progress("Checking…")
        case .upToDate:
            Label("You're up to date.", systemImage: "checkmark.circle.fill")
            checkButton
        case .newerThanGitHub:
            Text("This copy is newer than the one on GitHub.")
            checkButton
        case .available(let release):
            Text("A new version is available:").bold()
            ForEach(release.notes, id: \.self) { Text("• " + $0) }
            Button("Install Update") { updater.install(release) }
                .disabled(model.rehearsal != nil)
            if model.rehearsal != nil {
                Text("Finish your rehearsal first.").font(.caption)
            }
        case .working(let message):
            progress(message)
        case .readyToRestart:
            Text("The update is installed. macOS will ask for the microphone and speech recognition again.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Restart Full Company") { updater.restart() }
                .disabled(model.rehearsal != nil)
        case .failed(let message):
            Text(message)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                checkButton
                if let log = updater.buildLog {
                    Button("Show Build Log") { NSWorkspace.shared.activateFileViewerSelecting([log]) }
                }
            }
        }
    }

    private var checkButton: some View {
        Button("Check for Updates") { updater.check() }
    }

    private func progress(_ message: String) -> some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(message)
        }
    }
}
