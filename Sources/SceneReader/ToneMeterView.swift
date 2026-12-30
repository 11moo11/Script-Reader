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

/// In the margin beside a line of mine. While I say it, taller bars are louder
/// and their colour is the feeling. Afterwards, one word for the whole line.
struct ToneBesideLine: View {
    static let gap: CGFloat = 26, width: CGFloat = 170, height: CGFloat = 60

    let rehearsal: Rehearsal
    /// The line, by element id.
    let id: Int
    let isLive: Bool

    var body: some View {
        Group {
            if isLive {
                LiveToneView(meter: rehearsal.meter, trail: rehearsal.meter.trail)
            } else if let take = rehearsal.takes[id] {
                // Named as it was while I spoke, or it would seem to change its mind.
                let tone = LiveTone(take.heard)
                HStack(spacing: 8) {
                    Circle().frame(width: 8, height: 8)
                    Text(tone.words).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(Self.colour(tone.feeling))
                .help(detail(take))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Came across as: \(tone.words)")
                .transition(.opacity)
            }
        }
        .frame(width: Self.width, height: Self.height, alignment: .leading)
        .animation(.easeOut(duration: 0.3), value: isLive)
    }

    private func detail(_ take: Rehearsal.Take) -> String {
        guard let aim = rehearsal.aims[id] else { return HeardTone.remark(take.heard) }
        return "Aim: \(aim). " + ToneReview(note: aim, heard: take.heard, sound: take.sound,
                                            usual: .usual(rehearsal.takes.values.map(\.sound))).remark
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

private struct LiveToneView: View {
    @ObservedObject var meter: ToneMeter
    @ObservedObject var trail: ToneTrail

    var body: some View {
        // Nothing until I speak.
        if !trail.bars.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Ribbon(trail: trail).frame(height: 32)
                Text(meter.tone.words)
                    .font(.title3.bold())
                    .foregroundStyle(ToneBesideLine.colour(meter.tone.feeling))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: meter.tone.words)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tone")
            .accessibilityValue(meter.tone.words)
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
                context.fill(Path(roundedRect: box, cornerRadius: 1.5), with: .color(ToneBesideLine.colour(bar.feeling)))
            }
        }
    }
}
