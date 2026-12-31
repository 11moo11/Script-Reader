import SwiftUI

/// What is known while my partners' lines are being recorded.
struct StageSetting: Equatable {
    /// How long the finished stage is shown, in seconds.
    static let curtainCall = 1.8

    let partners: [String]
    /// Lines that were already recorded when this began.
    let before: Int
    var done: Int
    let of: Int
    let began = Date()
    /// Whether the scene is still being read, before anything is recorded.
    var isReading = false
    var isReady = false

    /// The part of this recording that is finished, from 0 to 1.
    var progress: Double { isReading ? 0 : isReady ? 1 : of > before ? Double(done - before) / Double(of - before) : 1 }

    /// Judged by the pace so far, once there is one.
    func timeLeft(at now: Date) -> String? {
        let spent = now.timeIntervalSince(began), new = done - before
        guard !isReady, new >= 3, spent > 5 else { return nil }
        let left = spent / Double(new) * Double(of - done)
        return left < 50 ? "less than a minute left" : "about \(Int((left / 60).rounded(.up))) min left"
    }
}

/// Fills the window while lines are recorded: a little stage that is set
/// piece by piece.
struct StageView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let stage: StageSetting
    /// When each piece of the set came on.
    @State private var arrivals: [Int: Date] = [:]
    @State private var isDark = false

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { time in
                Canvas { context, size in
                    StagePainter(size: size, time: time.date.timeIntervalSince(stage.began), now: time.date,
                                 arrivals: arrivals, isStill: reduceMotion, isReady: stage.isReady).paint(&context)
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            VStack(spacing: 16) {
                Spacer()
                caption
                Bulbs(progress: stage.progress, isStill: reduceMotion)
                facts
                buttons.padding(.top, 6)
            }
            .padding(.bottom, 28)
            Color.black.ignoresSafeArea().opacity(isDark ? 1 : 0).allowsHitTesting(false)
        }
        .frame(minWidth: 640, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: bringOnPieces)
        .onChange(of: stage.progress) { bringOnPieces() }
        .onChange(of: stage.isReady) {
            guard stage.isReady else { return }
            // House lights down.
            withAnimation(.easeIn(duration: 0.6).delay(StageSetting.curtainCall - 0.6)) { isDark = true }
        }
    }

    private func bringOnPieces() {
        let pieces = StagePainter.pieces
        for i in pieces.indices where arrivals[i] == nil && stage.progress >= Double(i) / Double(pieces.count) {
            // One after another, if several are due.
            let last = arrivals.values.max() ?? .distantPast
            arrivals[i] = max(Date().addingTimeInterval(0.2), last.addingTimeInterval(0.25))
        }
    }

    // MARK: - Words

    private var sayings: [String] {
        let general = ["Setting the stage…", "Sweeping the boards…", "Untangling the curtain ropes…",
                       "Hanging the moon…", "Warming up the footlights…", "Looking for the other shoe…",
                       "Fluffing the velvet…", "Asking the audience to unwrap their sweets now…",
                       "Testing the trapdoor. Carefully…", "Putting tape where everyone should stand…"]
        // Between them, my partners get ready.
        let warmUps = ["is warming up…", "is going over the lines…", "is waiting in the wings…"]
        return general.enumerated().flatMap { i, saying -> [String] in
            guard i % 2 == 1, !stage.partners.isEmpty else { return [saying] }
            return [saying, "\(stage.partners[(i / 2) % stage.partners.count]) \(warmUps[(i / 2) % warmUps.count])"]
        }
    }

    private var caption: some View {
        TimelineView(.periodic(from: stage.began, by: 4)) { time in
            let turn = max(0, Int(time.date.timeIntervalSince(stage.began) / 4))
            let saying = stage.isReading ? "Reading the scene…" : stage.isReady ? "Places, everyone!"
                : sayings[turn % sayings.count]
            Text(saying)
                .font(.system(size: 30, weight: .semibold, design: .serif))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 6)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .id(saying)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.5), value: saying)
        }
        .padding(.horizontal, 24)
    }

    private var facts: some View {
        TimelineView(.periodic(from: stage.began, by: 5)) { time in
            Text(stage.isReading ? "Working out how everyone feels, line by line" : ["Recorded \(stage.done) of \(count(stage.of, "line"))", stage.timeLeft(at: time.date)]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("Cancel") { model.stopRecording() }.keyboardShortcut(.cancelAction)
            Button("Start Now") { model.startRehearsal() }
                .help("Lines that aren't recorded yet may make you wait")
        }
        .controlSize(.large)
        .opacity(stage.isReady ? 0 : 1)
        .disabled(stage.isReady)
    }
}

/// Progress as a row of theatre bulbs, the next one flickering on.
private struct Bulbs: View {
    let progress: Double
    let isStill: Bool
    private let total = 24

    var body: some View {
        let lit = Int(progress * Double(total))
        TimelineView(.animation(minimumInterval: 1 / 10, paused: isStill)) { time in
            let beat = time.date.timeIntervalSinceReferenceDate
            HStack(spacing: 9) {
                ForEach(0..<total, id: \.self) { i in
                    let glow = i < lit ? 0.85 + 0.15 * sin(beat * 3 + Double(i)) : i == lit ? 0.35 + 0.3 * sin(beat * 5) : 0
                    Circle()
                        .fill(Color(red: 1, green: 0.82, blue: 0.45).opacity(0.12 + 0.88 * glow))
                        .frame(width: 9, height: 9)
                        .shadow(color: .orange.opacity(glow), radius: 5)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.45), in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("Lines recorded")
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// The stage as somewhere to put things: the room behind them, or the
/// curtains in front.
struct StageBackdrop: View, Animatable {
    enum Layer { case room, curtains }

    let layer: Layer
    let began: Date
    let isPaused: Bool
    /// Where the lights point, from 0 to 1 across, and how firmly.
    var aim = 0.5
    var firmness = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let layout = StageLayout(floor: 0.62, standing: 0.70, curtain: 0.79, side: 0.09)

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(aim, firmness) }
        set { (aim, firmness) = (newValue.first, newValue.second) }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: isPaused || reduceMotion)) { time in
            Canvas { context, size in
                let painter = StagePainter(
                    size: size, time: time.date.timeIntervalSince(began), now: time.date, arrivals: [0: began, 1: began, 2: began],
                    isStill: reduceMotion, isReady: false, layout: Self.layout, pieces: StagePainter.sky, aim: aim, firmness: firmness)
                switch layer {
                case .room: painter.paintSet(&context)
                case .curtains: painter.paintCurtains(context)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Heights as parts of the window's, and the width of each open curtain.
struct StageLayout {
    /// Where the back wall meets the floor.
    var floor = 0.56
    /// Where things stand.
    var standing = 0.62
    /// How far down the curtains reach.
    var curtain = 0.70
    var side = 0.17
}

/// Draws one moment of the stage.
private struct StagePainter {
    struct Piece {
        let symbol: String
        /// Across the stage, from 0 to 1.
        let x: Double
        /// Height, as a part of the window's.
        let size: Double
        let color: Color
        /// How far down it hangs, or nil if it stands on the floor.
        var hangs: Double?
    }

    static let pieces: [Piece] = [
        Piece(symbol: "tree.fill", x: 0.27, size: 0.24, color: Color(red: 0.36, green: 0.55, blue: 0.42)),
        Piece(symbol: "moon.stars.fill", x: 0.70, size: 0.12, color: Color(red: 0.98, green: 0.9, blue: 0.62), hangs: 0.24),
        Piece(symbol: "sofa.fill", x: 0.60, size: 0.12, color: Color(red: 0.70, green: 0.38, blue: 0.42)),
        Piece(symbol: "cloud.fill", x: 0.35, size: 0.08, color: Color(red: 0.76, green: 0.82, blue: 0.92), hangs: 0.22),
        Piece(symbol: "lamp.floor.fill", x: 0.73, size: 0.21, color: Color(red: 0.93, green: 0.72, blue: 0.40)),
        Piece(symbol: "cloud.fill", x: 0.53, size: 0.06, color: Color(red: 0.62, green: 0.70, blue: 0.86), hangs: 0.17),
        Piece(symbol: "chair.fill", x: 0.45, size: 0.15, color: Color(red: 0.78, green: 0.56, blue: 0.36)),
    ]

    /// Only what hangs, for a stage that is used for something else.
    static let sky: [Piece] = [
        Piece(symbol: "moon.stars.fill", x: 0.80, size: 0.09, color: Color(red: 0.98, green: 0.9, blue: 0.62), hangs: 0.17),
        Piece(symbol: "cloud.fill", x: 0.20, size: 0.07, color: Color(red: 0.76, green: 0.82, blue: 0.92), hangs: 0.18),
        Piece(symbol: "cloud.fill", x: 0.60, size: 0.045, color: Color(red: 0.62, green: 0.70, blue: 0.86), hangs: 0.16),
    ]

    let size: CGSize
    let time: Double
    let now: Date
    let arrivals: [Int: Date]
    let isStill: Bool
    let isReady: Bool
    var layout = StageLayout()
    var pieces = Self.pieces
    var aim = 0.5
    var firmness = 0.0

    private var w: Double { size.width }
    private var h: Double { size.height }
    private var floor: Double { h * layout.floor }
    private var standing: Double { h * layout.standing }

    func paint(_ context: inout GraphicsContext) {
        paintSet(&context)
        paintCurtains(context)
    }

    func paintSet(_ context: inout GraphicsContext) {
        paintRoom(&context)
        paintLights(context)
        for (i, piece) in pieces.enumerated() { paint(piece, i, context) }
        paintStagehand(context)
        paintDust(context)
    }

    private func paintRoom(_ context: inout GraphicsContext) {
        context.fill(Path(CGRect(x: 0, y: 0, width: w, height: floor)), with: .linearGradient(
            Gradient(colors: [Color(red: 0.09, green: 0.08, blue: 0.20), Color(red: 0.27, green: 0.18, blue: 0.38)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: floor)))
        context.fill(Path(CGRect(x: 0, y: floor, width: w, height: h - floor)), with: .linearGradient(
            Gradient(stops: [.init(color: Color(red: 0.42, green: 0.26, blue: 0.18), location: 0),
                             .init(color: Color(red: 0.20, green: 0.11, blue: 0.10), location: 0.35),
                             .init(color: Color(red: 0.05, green: 0.03, blue: 0.05), location: 0.6)]),
            startPoint: CGPoint(x: 0, y: floor), endPoint: CGPoint(x: 0, y: h)))
        // Boards run towards the audience.
        var boards = Path()
        for i in -14...14 {
            boards.move(to: CGPoint(x: w / 2 + Double(i) * w * 0.045, y: floor))
            boards.addLine(to: CGPoint(x: w / 2 + Double(i) * w * 0.085, y: h * (layout.curtain + 0.04)))
        }
        context.stroke(boards, with: .color(.black.opacity(0.22)), lineWidth: 1.5)
    }

    /// Two spotlights that wander, then meet in the middle.
    private func paintLights(_ context: GraphicsContext) {
        for side in [-1.0, 1.0] {
            let roaming = isReady || isStill ? 0 : sin(time * 0.6 + side) * 0.16 + side * 0.1
            let wander = roaming * (1 - firmness) + (aim - 0.5) * firmness
            let from = CGPoint(x: w * (0.5 + side * 0.36), y: -h * 0.05), to = w * (0.5 + wander)
            var beam = Path()
            beam.move(to: from)
            beam.addLine(to: CGPoint(x: to - w * 0.11, y: standing))
            beam.addLine(to: CGPoint(x: to + w * 0.11, y: standing))
            beam.closeSubpath()
            let warm = Color(red: 1, green: 0.93, blue: 0.72)
            context.fill(beam, with: .linearGradient(Gradient(colors: [warm.opacity(0.30), warm.opacity(0.05)]),
                                                     startPoint: from, endPoint: CGPoint(x: to, y: standing)))
            context.fill(Path(ellipseIn: CGRect(x: to - w * 0.11, y: standing - h * 0.03, width: w * 0.22, height: h * 0.06)),
                         with: .color(warm.opacity(isReady ? 0.32 : 0.18 + 0.12 * firmness)))
        }
    }

    private func draw(_ symbol: String, _ color: Color, height: Double, at point: CGPoint, anchor: UnitPoint, in context: GraphicsContext) {
        var image = context.resolve(Image(systemName: symbol))
        image.shading = .color(color)
        let width = height * image.size.width / max(1, image.size.height)
        context.draw(image, in: CGRect(x: point.x - width * anchor.x, y: point.y - height * anchor.y, width: width, height: height))
    }

    private func paint(_ piece: Piece, _ index: Int, _ context: GraphicsContext) {
        guard let arrived = arrivals[index] else { return }
        let age = isStill ? 10 : now.timeIntervalSince(arrived)
        guard age > 0 else { return }
        // Overshoots a little, then settles.
        let settle = 1 - exp(-4 * age) * cos(7 * age)
        let x = w * piece.x, height = h * piece.size
        var context = context
        if let hangs = piece.hangs {
            let y = h * hangs * settle - height * (1 - min(1, settle)) * 2
            context.translateBy(x: x, y: 0)
            context.rotate(by: .degrees(isStill ? 0 : sin(time * 0.9 + Double(index)) * 1.6 + exp(-1.2 * age) * sin(5 * age) * 8))
            for side in [-0.25, 0.25] {
                context.stroke(Path { $0.move(to: CGPoint(x: side * height, y: -h)); $0.addLine(to: CGPoint(x: side * height, y: y + height * 0.3)) },
                               with: .color(.white.opacity(0.28)), lineWidth: 1.2)
            }
            draw(piece.symbol, piece.color, height: height, at: CGPoint(x: 0, y: y), anchor: .top, in: context)
        } else {
            // Pushed on from the nearer side, hopping.
            let from = piece.x < 0.5 ? -w * 0.1 : w * 1.1
            let slide = 1 - pow(1 - min(1, age / 0.9), 3)
            let hop = age < 0.9 ? abs(sin(age / 0.9 * .pi * 3)) * h * 0.03 * (1 - slide * 0.6) : 0
            let at = CGPoint(x: from + (x - from) * slide, y: standing - hop)
            context.fill(Path(ellipseIn: CGRect(x: at.x - height * 0.4, y: standing - height * 0.05, width: height * 0.8, height: height * 0.1)),
                         with: .color(.black.opacity(0.35)))
            draw(piece.symbol, piece.color, height: height, at: at, anchor: .bottom, in: context)
        }
    }

    /// Someone who hurries across now and then, until the show starts.
    private func paintStagehand(_ context: GraphicsContext) {
        guard !isStill, !isReady else { return }
        let every = 9.0, crossing = 5.0
        let turn = Int(time / every), t = time - Double(turn) * every
        guard t < crossing else { return }
        let rightwards = turn % 2 == 0, height = h * 0.15
        let along = t / crossing
        var context = context
        context.translateBy(x: w * (rightwards ? along : 1 - along), y: standing + h * 0.05 - abs(sin(t * 7)) * h * 0.012)
        context.rotate(by: .degrees(sin(t * 7) * 4))
        context.scaleBy(x: rightwards ? 1 : -1, y: 1)
        draw("figure.walk", Color(red: 0.06, green: 0.05, blue: 0.10), height: height, at: .zero, anchor: .bottom, in: context)
        // Always with something overhead.
        let carried = ["shippingbox.fill", "books.vertical.fill", "theatermasks.fill", "gift.fill"][turn % 4]
        draw(carried, Color(red: 0.86, green: 0.64, blue: 0.42), height: height * 0.42, at: CGPoint(x: 0, y: -height * 0.98), anchor: .bottom, in: context)
    }

    private func paintDust(_ context: GraphicsContext) {
        for i in 0..<34 {
            let seed = Double(i) * 12.9898
            // Scattered, but the same way every time.
            func scatter(_ n: Double) -> Double { let v = sin(n) * 43758.5453; return v - v.rounded(.down) }
            let x = (scatter(seed) + time * 0.006 * (1 + Double(i % 3))).truncatingRemainder(dividingBy: 1)
            let y = (scatter(seed + 78.233) + time * 0.010).truncatingRemainder(dividingBy: 1)
            let r = 1 + Double(i % 3) * 0.6
            context.fill(Path(ellipseIn: CGRect(x: x * w, y: y * floor, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.10 + 0.14 * abs(sin(time * 0.7 + seed)))))
        }
    }

    /// Velvet at both sides and along the top, closed at first.
    func paintCurtains(_ context: GraphicsContext) {
        let opening = isStill ? 1 : 1 - pow(1 - min(1, max(0, time - 0.3) / 1.6), 3)
        let width = w * (0.5 - (0.5 - layout.side) * opening), folds = 7, bottom = h * layout.curtain
        let light = Color(red: 0.78, green: 0.13, blue: 0.20), dark = Color(red: 0.36, green: 0.03, blue: 0.10)
        for side in [0.0, 1.0] {
            for i in 0..<folds {
                let fold = width / Double(folds)
                func edge(_ n: Int, _ y: Double) -> Double {
                    let sway = isStill || n == 0 ? 0 : sin(time * 1.1 + y / h * 3 + Double(n) * 0.7) * w * 0.004 * y / bottom
                    let x = Double(n) * fold + sway
                    return side == 0 ? x : w - x
                }
                var path = Path()
                path.move(to: CGPoint(x: edge(i, 0), y: 0))
                path.addLine(to: CGPoint(x: edge(i + 1, 0), y: 0))
                path.addQuadCurve(to: CGPoint(x: edge(i + 1, bottom), y: bottom), control: CGPoint(x: edge(i + 1, bottom / 2), y: bottom / 2))
                path.addQuadCurve(to: CGPoint(x: edge(i, bottom), y: bottom),
                                  control: CGPoint(x: (edge(i, bottom) + edge(i + 1, bottom)) / 2, y: bottom + fold * 0.35))
                path.addQuadCurve(to: CGPoint(x: edge(i, 0), y: 0), control: CGPoint(x: edge(i, bottom / 2), y: bottom / 2))
                context.fill(path, with: .linearGradient(Gradient(colors: [dark, light, dark]),
                                                         startPoint: CGPoint(x: edge(i, 0), y: 0), endPoint: CGPoint(x: edge(i + 1, 0), y: 0)))
            }
        }
        // The valance, in scallops with a gold hem.
        let scallops = 9, each = w / Double(scallops), drop = h * 0.075
        for i in 0..<scallops {
            let x = Double(i) * each
            var path = Path()
            path.move(to: CGPoint(x: x, y: -40))
            path.addLine(to: CGPoint(x: x, y: drop))
            path.addQuadCurve(to: CGPoint(x: x + each, y: drop), control: CGPoint(x: x + each / 2, y: drop * 2.1))
            path.addLine(to: CGPoint(x: x + each, y: -40))
            context.fill(path, with: .linearGradient(Gradient(colors: [dark, light, dark]),
                                                     startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + each, y: 0)))
            var hem = Path()
            hem.move(to: CGPoint(x: x, y: drop))
            hem.addQuadCurve(to: CGPoint(x: x + each, y: drop), control: CGPoint(x: x + each / 2, y: drop * 2.1))
            context.stroke(hem, with: .color(Color(red: 0.90, green: 0.70, blue: 0.32)), lineWidth: 3)
        }
    }
}
