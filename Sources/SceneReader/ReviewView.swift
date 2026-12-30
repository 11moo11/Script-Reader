import AVFoundation
import SceneReaderCore
import SwiftUI

/// After a scene: how each of my lines came across, next to what I was going for.
struct ReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var rehearsal: Rehearsal
    /// What I was going for, by element id.
    let aims: [Int: String]
    @StateObject private var player = TakePlayer()

    private var lines: [ScriptElement] { rehearsal.scene.elements.filter { rehearsal.takes[$0.id] != nil } }

    var body: some View {
        let usual = TakeSound.usual(rehearsal.takes.values.map(\.sound))
        let reviews: [Int: ToneReview] = rehearsal.takes.reduce(into: [:]) { result, item in
            guard item.value.isJudged, let aim = aims[item.key] else { return }
            result[item.key] = ToneReview(note: aim, heard: item.value.heard, sound: item.value.sound, usual: usual)
        }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("How it came across").font(.title2.bold())
                Text(summary(reviews)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            Divider()
            List(lines) { line in
                if let take = rehearsal.takes[line.id] { row(line, take, reviews[line.id]) }
            }
            Divider()
            HStack {
                Text("A computer's guess at broad feelings. It misses subtle acting, so listen back and trust your ear.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 640, height: 560)
        .onDisappear { player.stop() }
    }

    private func summary(_ reviews: [Int: ToneReview]) -> String {
        guard !lines.allSatisfy({ aims[$0.id] == nil }) else {
            return "Write notes on your lines in Script to see whether you hit them."
        }
        let aimed = lines.filter { aims[$0.id] != nil }.count
        let matched = reviews.values.filter { $0.verdict == .match }.count
        let missed = reviews.values.filter { $0.verdict == .different }.count
        return "\(count(aimed, "line")) with a note: \(matched) matched, \(missed) came across differently, \(aimed - matched - missed) unclear."
    }

    private func row(_ line: ScriptElement, _ take: Rehearsal.Take, _ review: ToneReview?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            icon(review).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(line.spoken).lineLimit(2)
                if let aim = aims[line.id] { Text("Aim: \(aim)").font(.callout).foregroundStyle(.purple) }
                Text(!take.isJudged ? "Listening…" : review?.remark ?? remark(take.heard))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { player.toggle(take.recording) } label: {
                Image(systemName: player.playing == take.recording ? "stop.fill" : "play.fill")
            }
            .help("Hear yourself")
        }
        .padding(.vertical, 5)
    }

    private func remark(_ heard: HeardTone?) -> String {
        switch heard?.feeling {
        case nil: return "No clear feeling."
        case .neutral?: return "Sounded fairly even."
        case let feeling?: return "Came across as \(feeling.rawValue)."
        }
    }

    @ViewBuilder private func icon(_ review: ToneReview?) -> some View {
        switch review?.verdict {
        case .match?: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Matched")
        case .different?: Image(systemName: "arrow.triangle.branch").foregroundStyle(.orange).accessibilityLabel("Different")
        case .unsure?: Image(systemName: "questionmark.circle").foregroundStyle(.secondary).accessibilityLabel("Unclear")
        case nil: Color.clear.frame(height: 1).accessibilityHidden(true)
        }
    }
}

/// Plays back one take at a time.
private final class TakePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: URL?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        let wasPlaying = playing == url
        stop()
        guard !wasPlaying, let new = try? AVAudioPlayer(contentsOf: url) else { return }
        new.delegate = self
        player = new
        if new.play() { playing = url }
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
    }

    func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { if finished === self.player { self.stop() } }
    }
}
