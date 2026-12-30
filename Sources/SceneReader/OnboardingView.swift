import SceneReaderCore
import SwiftUI

/// Shown once: where the scripts are, then which voices to install.
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: Library
    @EnvironmentObject var installer: VoiceInstaller
    @State var step = 0
    @State private var chosen: Set<VoiceEngine> = [.kokoro]

    var body: some View {
        VStack(spacing: 0) {
            // Scrolls in a small window, and is centred in a large one.
            GeometryReader { space in
                ScrollView {
                    Group {
                        if step == 0 { scripts } else { voices }
                    }
                    .frame(maxWidth: 620)
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
                }
            }
            Divider()
            HStack {
                if step == 1 { Button("Back") { step = 0 } }
                Spacer()
                if step == 0 {
                    if !library.folderExists { Button("Skip for Now") { step = 1 } }
                    Button("Continue") { step = 1 }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!library.folderExists)
                } else {
                    Button(toInstall.isEmpty ? "Get Started" : "Install and Get Started", action: finish)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .overlay { Text("Step \(step + 1) of 2").font(.caption).foregroundStyle(.secondary) }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Scripts

    private var scripts: some View {
        VStack(spacing: 14) {
            Image(systemName: "theatermasks").font(.system(size: 56)).foregroundStyle(Color.accentColor)
            Text("Welcome to Scene Reader").font(.largeTitle.bold())
            Text("Choose the folder where you keep your scripts. Every PDF in it becomes a production.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(library.folderExists ? "Choose a Different Folder…" : "Choose Folder…") { library.chooseFolder() }
                .controlSize(.large)
                .padding(.top, 6)
            if library.folderExists {
                if library.hasScanned {
                    let count = library.productions.count
                    Text(count == 0 ? "There are no PDFs in “\(library.folderName)” yet. You can add some later."
                         : "Found \(count) production\(count == 1 ? "" : "s") in “\(library.folderName)”")
                        .font(.headline)
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(library.sorted.prefix(4)) { production in
                            VStack(spacing: 6) {
                                CoverView(url: production.url).frame(height: 150)
                                Text(library.title(production)).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 118)
                        }
                    }
                    .padding(.top, 4)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: - Voices

    private var toInstall: [VoiceEngine] {
        VoiceEngine.allCases.filter { chosen.contains($0) && $0.canRunHere && !NaturalVoices.isInstalled($0) }
    }

    private var voices: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Who reads with you?").font(.largeTitle.bold())
                Text("Choose the voices to install. They are free and run entirely on this Mac. You can add or remove them later in Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) { ForEach(VoiceEngine.allCases) { row($0) } }
            Text(toInstall.isEmpty ? "Nothing to download."
                 : "Downloads about \(Int64(toInstall.reduce(0) { $0 + $1.gigabytes } * 1e9).formatted(.byteCount(style: .file))) in the background. Until it's done, you'll hear the voices you already have.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ engine: VoiceEngine) -> some View {
        let installed = NaturalVoices.isInstalled(engine), available = engine.canRunHere
        return Button {
            if chosen.contains(engine) { chosen.remove(engine) } else { chosen.insert(engine) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: installed || chosen.contains(engine) && available ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(installed ? Color.secondary : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.name).font(.headline)
                    Text(engine.summary).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(engine == .mac ? "Included" : installed ? "Installed"
                     : available ? engine.download ?? "" : "Needs Apple silicon")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(installed || !available)
        .accessibilityAddTraits(chosen.contains(engine) ? .isSelected : [])
    }

    private func finish() {
        installer.install(toInstall.map(Download.voice)) { model.installed($0) }
        model.finishOnboarding()
    }
}
