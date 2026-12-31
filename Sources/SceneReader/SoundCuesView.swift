import SceneReaderCore
import SwiftUI

/// The sounds of a part: what each is, where it comes, and whether it plays.
struct SoundCuesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let scene: ScriptScene
    @State private var board = SoundBoard()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sound effects for \(scene.title)").font(.headline)
                Text("Taken from the stage directions. Switch off any that don't fit.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()
            List(model.soundCues(in: scene)) { cue in
                HStack(spacing: 12) {
                    Button {
                        board.stop()
                        board.play([cue.sound])
                    } label: { Image(systemName: "play.fill") }
                        .help("Hear it")
                        .accessibilityLabel("Hear \(cue.sound.name)")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cue.sound.name)
                        Text(cue.direction).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(cue.direction)
                    }
                    Spacer()
                    Toggle(cue.sound.name, isOn: Binding(get: { !model.isMuted(cue, in: scene) },
                                                         set: { model.mute(cue, !$0, in: scene) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
            Divider()
            HStack {
                Text("Sounds: Joseph Sardin, [BigSoundBank.com](https://bigsoundbank.com)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
        .onDisappear { board.stop() }
    }
}
