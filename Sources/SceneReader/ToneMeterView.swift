import SceneReaderCore
import SwiftUI

/// How I sound while I say a line. Apart from the rehearsal, so that only the
/// meter is redrawn as it changes.
@MainActor
final class ToneMeter: ObservableObject {
    /// Seconds from one bar to the next.
    static let beat = 0.08

    @Published private(set) var tone = LiveTone()
    let trail = ToneTrail()

    func add(level: Float) { trail.add(level: level, feeling: tone.feeling) }
    func add(_ heard: HeardTone) { tone.add(heard) }

    func clear() {
        tone = LiveTone()
        trail.clear()
    }
}

/// The line so far, bar by bar. Apart from the rest of the meter, as it moves
/// many times a second.
@MainActor
final class ToneTrail: ObservableObject {
    struct Bar {
        let level: Float
        let feeling: Emotion?
    }

    private static let most = 150
    @Published private(set) var bars: [Bar] = []
    private var quiet = 0

    func add(level: Float, feeling: Emotion?) {
        // Stands still before I speak, and in any pause longer than a breath.
        quiet = level < 0.06 ? quiet + 1 : 0
        guard quiet <= 8, !(bars.isEmpty && quiet > 0) else { return }
        bars.append(Bar(level: level, feeling: feeling))
        if bars.count > Self.most { bars.removeFirst(bars.count - Self.most) }
    }

    func clear() {
        bars = []
        quiet = 0
    }
}

/// My line as it sounds: taller bars are louder, and their colour is the
/// feeling. Afterwards, how the whole line came across.
struct ToneMeterView: View {
    @ObservedObject var rehearsal: Rehearsal
    @ObservedObject var meter: ToneMeter

    private var isLive: Bool { rehearsal.phase == .mine }
    private var take: (id: Int, take: Rehearsal.Take)? {
        guard !isLive, let id = rehearsal.lastTake else { return nil }
        return rehearsal.takes[id].map { (id, $0) }
    }

    /// What I'm going for in this line, or in the one I just said.
    private var aim: String? {
        if let take { return rehearsal.aims[take.id] }
        return isLive ? rehearsal.currentElement.flatMap { rehearsal.aims[rehearsal.scene.elements[$0].id] } : nil
    }

    private var feeling: Emotion? { isLive ? meter.tone.feeling : take?.take.heard?.feeling }

    private var words: String {
        if isLive { return meter.tone.words }
        guard let take else { return "Your tone" }
        guard take.take.isJudged else { return "Listening…" }
        return feeling.map { $0 == .neutral ? "Even" : $0.rawValue.capitalized } ?? "Hard to read"
    }

    private var detail: String {
        if let take, take.take.isJudged {
            guard let aim else { return HeardTone.remark(take.take.heard) }
            return "Aim: \(aim). " + ToneReview(note: aim, heard: take.take.heard, sound: take.take.sound,
                                                usual: .usual(rehearsal.takes.values.map(\.sound))).remark
        }
        if let aim { return "Aim: \(aim)" }
        return isLive || take != nil ? "" : "Shows here while you say your line."
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isLive ? "Sounds" : take == nil ? "" : "Came across").font(.caption).foregroundStyle(.white.opacity(0.65))
                Text(words)
                    .font(.title3.bold())
                    .foregroundStyle(Self.colour(feeling))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: words)
            }
            .frame(width: 150, alignment: .leading)
            Ribbon(trail: meter.trail).frame(height: 46).opacity(isLive ? 1 : 0.55)
            if !detail.isEmpty {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(3)
                    .help(detail)
                    .frame(width: 210, alignment: .leading)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 72)
        .frame(maxWidth: 760)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tone")
        .accessibilityValue([words, detail].filter { !$0.isEmpty }.joined(separator: ". "))
        .help("A computer's guess at broad feelings. It misses subtle acting.")
    }

    /// Light enough for a dark page. The word next to it says the same.
    fileprivate static func colour(_ feeling: Emotion?) -> Color {
        switch feeling {
        case .angry?: return Color(red: 1, green: 0.42, blue: 0.36)
        case .sad?: return Color(red: 0.45, green: 0.68, blue: 1)
        case .happy?: return Color(red: 1, green: 0.82, blue: 0.35)
        case .afraid?: return Color(red: 0.77, green: 0.6, blue: 1)
        case .disgusted?: return Color(red: 0.55, green: 0.85, blue: 0.45)
        case .surprised?: return Color(red: 1, green: 0.6, blue: 0.85)
        case .neutral?: return .white.opacity(0.85)
        case nil: return .white.opacity(0.5)
        }
    }
}

private struct Ribbon: View {
    @ObservedObject var trail: ToneTrail

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 5, middle = size.height / 2
            let shown = trail.bars.suffix(Int(size.width / step))
            for (i, bar) in shown.enumerated() {
                let height = max(3, CGFloat(min(1, bar.level)) * size.height)
                let box = CGRect(x: CGFloat(i) * step, y: middle - height / 2, width: 3, height: height)
                context.fill(Path(roundedRect: box, cornerRadius: 1.5), with: .color(ToneMeterView.colour(bar.feeling)))
            }
            if shown.isEmpty {
                context.fill(Path(CGRect(x: 0, y: middle - 0.5, width: size.width, height: 1)), with: .color(.white.opacity(0.2)))
            }
        }
    }
}
