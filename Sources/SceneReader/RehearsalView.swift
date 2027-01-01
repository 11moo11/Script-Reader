import AppKit
import SceneReaderCore
import SwiftUI

/// The script as song lyrics: the current line bright, everything else dimmed,
/// and the controls out of the way until the mouse moves.
struct RehearsalView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var rehearsal: Rehearsal
    @Environment(\.theme) private var theme
    let backdrop: CGImage?

    @State private var controlsShown = true
    @State private var overControls = false
    @State private var hideTask: Task<Void, Never>?
    @State private var showsReview = false
    @State private var offersListener = false

    private var hasReview: Bool { rehearsal.options.givesFeedback && !rehearsal.takes.isEmpty }

    /// The part that follows this one, when I watch or run through all of mine.
    private var next: ScriptScene? { rehearsal.isWatching || model.isRunThrough ? model.partAfter : nil }
    private var isOver: Bool { rehearsal.phase == .finished && !showsReview }
    private var showsEndCard: Bool { rehearsal.options.justMyLines && rehearsal.phase == .finished }
    /// How long the end of a part is left to sink in, in seconds.
    private static let interval = 4.0
    /// The same, when the end is also read out.
    private static let announcedInterval = 5.5

    private var showControls: Bool {
        controlsShown || overControls || rehearsal.phase == .paused || rehearsal.phase == .finished
    }

    var body: some View {
        lyrics
            .mask { edgeFade.ignoresSafeArea() }
            .opacity(showsEndCard ? 0 : 1)
            .overlay {
                if showsEndCard { endCard.transition(.opacity) }
            }
            .animation(.easeInOut(duration: 0.4), value: showsEndCard)
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .background { Backdrop(image: backdrop).ignoresSafeArea() }
            .environment(\.colorScheme, .dark)
            .onContinuousHover { phase in
                if case .active = phase { revealControls() }
            }
            .onAppear { revealControls() }
            .onDisappear { hideTask?.cancel() }
            .onChange(of: rehearsal.phase) { if rehearsal.phase == .finished, hasReview, !rehearsal.options.justMyLines { showsReview = true } }
            .task(id: isOver) {
                guard isOver, model.goesOn, let next else { return }
                try? await Task.sleep(for: .seconds(rehearsal.options.justMyLines ? Self.announcedInterval : Self.interval))
                // Going back a line in the meantime cancels this, and so does
                // the review of my lines, until I close it.
                if !Task.isCancelled, model.rehearsal === rehearsal { model.goOn(to: next) }
            }
            .sheet(isPresented: $showsReview) {
                ReviewView(rehearsal: rehearsal).environment(\.colorScheme, .dark)
            }
    }

    /// Lines dissolve before they reach the title and the buttons.
    private var edgeFade: some View {
        // Takes whatever room there is; a stack alone would spill over in a small window.
        GeometryReader { _ in
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Color.black
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: 0.45)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 235)
            }
        }
    }

    /// Says in large letters that my part of a scene is over, and what is next.
    private var endCard: some View {
        VStack(spacing: 10) {
            Text(rehearsal.ending.words).font(.title.weight(.semibold)).opacity(0.85)
            Text(rehearsal.ending.title)
                .font(.system(size: 56, weight: .bold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
            Text(next.map { "\($0.title) is next…" } ?? "Those are all your lines in the play.")
                .font(.title3)
                .opacity(0.75)
                .padding(.top, 6)
            HStack(spacing: 12) {
                if hasReview { Button("How It Came Across") { showsReview = true } }
                Button(next == nil ? "Done" : "Go On Now") {
                    if let next { model.goOn(to: next) } else { model.endRehearsal() }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding(.top, 14)
        }
        .foregroundStyle(.white)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.opacity(0.35).ignoresSafeArea() }
        .accessibilityElement(children: .contain)
    }

    private func revealControls() {
        if !controlsShown { withAnimation(.easeOut(duration: 0.2)) { controlsShown = true } }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { controlsShown = false }
        }
    }

    // MARK: - Lyrics

    private var lyrics: some View {
        GeometryReader { room in lyrics(in: room.size) }
    }

    /// How wide the lines get.
    private static let measure: CGFloat = 804

    private func lyrics(in room: CGSize) -> some View {
        // The tone goes in the margin. The lines stay in the middle while
        // there is room, and move over for it when there isn't.
        let trailing = rehearsal.showsTone ? ToneBesideLine.gap + ToneBesideLine.width + 20 : 48
        let leading = max(48, min(trailing, room.width - Self.measure - trailing))
        return ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: scrolling to a line needs every height to be exact.
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(rehearsal.playlist.enumerated()), id: \.element) { position, i in
                        VStack(alignment: .leading, spacing: 6) {
                            if rehearsal.options.justMyLines, rehearsal.skips(before: position) {
                                Text("• • •")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.4))
                                    .padding(.bottom, 24)
                                    .accessibilityLabel("Later in the scene")
                            }
                            if let note = rehearsal.ownNotes[rehearsal.scene.elements[i].id] {
                                Label(note, systemImage: "pencil")
                                    .font(.title3)
                                    .foregroundStyle(.yellow)
                                    .opacity([.current, .cue].contains(state(at: position)) ? 0.95 : 0.3)
                            }
                            LyricLine(element: rehearsal.scene.elements[i],
                                      mine: rehearsal.scene.elements[i].speaker == rehearsal.me,
                                      state: state(at: position),
                                      hidden: isHidden(at: position),
                                      heard: position == rehearsal.index ? rehearsal.heard.heard : [],
                                      mineColor: theme.spotlight ?? Color(red: 1, green: 0.84, blue: 0.45))
                                .equatable()
                                .overlay { tone(beside: i, at: position) }
                        }
                            .id(i)
                            .contentShape(Rectangle())
                            .onTapGesture { rehearsal.jump(to: i) }
                    }
                }
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .padding(.top, 60)
                .padding(.bottom, 320)
                .frame(maxWidth: Self.measure + leading + trailing)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            .onAppear { scroll(proxy, animated: false) }
            .task(id: rehearsal.index) {
                scroll(proxy)
                // Skipping quickly interrupts one scroll with the next, which
                // can stop short. Settle on the line once the skipping ends,
                // at once, in case it was the animation that got stuck.
                try? await Task.sleep(for: .seconds(0.7))
                if !Task.isCancelled { scroll(proxy, animated: false) }
            }
            // Stay on the line when the window or the tone changes the room there is.
            .onChange(of: room) { DispatchQueue.main.async { scroll(proxy, animated: false) } }
            .onChange(of: rehearsal.showsTone) { DispatchQueue.main.async { scroll(proxy) } }
            .onChange(of: rehearsal.heard.heard.count) { _, _ in
                // Follow along inside a speech too long to fit the window.
                if let i = rehearsal.currentElement, isLong(i) { scroll(proxy) }
            }
        }
    }

    /// How I sound on the line I'm saying, and how I sounded on those I've said.
    @ViewBuilder private func tone(beside i: Int, at position: Int) -> some View {
        let element = rehearsal.scene.elements[i]
        let isLive = position == rehearsal.index && rehearsal.phase == .mine
        if rehearsal.showsTone, element.speaker == rehearsal.me, isLive || rehearsal.takes[element.id]?.isJudged == true {
            GeometryReader { line in
                // Next to the words, below my name. In a long speech, where I am in it.
                let place = !isLong(i) ? 0.5 : isLive ? progress(in: i) : 1
                ToneBesideLine(rehearsal: rehearsal, id: element.id, isLive: isLive)
                    .offset(x: line.size.width + ToneBesideLine.gap,
                            y: 11 + max(0, line.size.height - 22 - ToneBesideLine.height) * place)
            }
        }
    }

    private func isLong(_ i: Int) -> Bool { rehearsal.scene.elements[i].spoken.count > 450 }

    /// How far into the current line I am, 0...1.
    private func progress(in i: Int) -> Double {
        let words = rehearsal.scene.elements[i].spoken.split(whereSeparator: \.isWhitespace).count
        return min(1, Double((rehearsal.heard.heard.max() ?? -1) + 1) / Double(max(1, words)))
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let i = rehearsal.currentElement else { return }
        var anchor = UnitPoint(x: 0, y: 0.4)
        if isLong(i) { anchor.y = progress(in: i) }
        withAnimation(animated ? .smooth(duration: 0.55) : nil) { proxy.scrollTo(i, anchor: anchor) }
    }

    private func state(at position: Int) -> LyricLine.State {
        if rehearsal.phase == .finished { return .past }
        if position == rehearsal.index { return .current }
        // Keep the cue readable while it's my turn to answer it.
        if position == rehearsal.index - 1, rehearsal.phase == .mine { return .cue }
        // My line brightens when I may cut in with it.
        if position == rehearsal.index + 1, rehearsal.canCutIn { return .cue }
        return position < rehearsal.index ? .past : .upcoming
    }

    private func isHidden(at position: Int) -> Bool {
        guard rehearsal.options.hideMyLines, rehearsal.phase != .finished,
              position >= rehearsal.index else { return false }
        return !(position == rehearsal.index && rehearsal.revealed)
    }

    // MARK: - Overlays

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.endRehearsal() } label: { Label("Back", systemImage: "chevron.left").contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help(rehearsal.isWatching ? "Stop watching (Esc)" : "Leave the rehearsal (Esc)")
                    .frame(width: 80, alignment: .leading)
                Spacer()
                VStack(spacing: 1) {
                    Text(rehearsal.scene.title).font(.headline)
                    Text(rehearsal.isWatching ? "You're directing" : "You are \(rehearsal.me)" + (rehearsal.options.justMyLines ? ", just your lines" : "")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Color.clear.frame(width: 80, height: 1)
            }
            .opacity(showControls ? 1 : 0)
            if let problem = rehearsal.problem {
                Text(problem)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            status.frame(height: 30)
            // Equal sides keep Pause in the middle.
            HStack(alignment: .top, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    control("Start Over", "arrow.counterclockwise", "Go back to the first line") { rehearsal.restart() }
                    if !rehearsal.isWatching {
                        control("Repeat Cue", "ear.fill", "Hear the line before yours again (R)", key: "r") { rehearsal.repeatCue() }
                        control("Hear My Line", "speaker.wave.2.fill", "Line! Hear and see your line (L)", key: "l") { rehearsal.prompt() }
                            .disabled(rehearsal.phase != .mine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .top, spacing: 4) {
                    control("Previous", "backward.end.fill", "Go back a line (←)", key: .leftArrow) { rehearsal.back() }
                    control(rehearsal.phase == .paused ? "Resume" : "Pause",
                            rehearsal.phase == .paused ? "play.fill" : "pause.fill",
                            rehearsal.phase == .paused ? "Carry on (P)" : "Pause (P)",
                            key: "p", isMain: true) { rehearsal.togglePause() }
                    control("Next", "forward.end.fill", "Skip to the next line (Space)", key: .space) { rehearsal.next() }
                }
                HStack(alignment: .top, spacing: 4) {
                    control("Directions", "figure.walk",
                            rehearsal.options.cuesOnly ? "Rehearsing only your lines leaves out stage directions" : "Read stage directions aloud (D)",
                            key: "d", isOn: rehearsal.options.readDirections && !rehearsal.options.cuesOnly) {
                        model.readDirections = !rehearsal.options.readDirections
                        rehearsal.readDirections(model.readDirections)
                    }
                    .disabled(rehearsal.options.cuesOnly)
                    if rehearsal.isWatching {
                        control("Next Part", "forward.fill", next.map { "Go on to \($0.title) (N)" } ?? "This is the last part", key: "n") {
                            if let next { model.goOn(to: next) }
                        }
                        .disabled(next == nil)
                    } else {
                        myControls
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 18)
            .opacity(showControls ? 1 : 0)
            .onHover { overControls = $0 }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    /// For my own lines, when I have any.
    @ViewBuilder private var myControls: some View {
        control("Hide Lines", "eye.slash.fill", "Hide your lines until you say them (H)",
                key: "h", isOn: rehearsal.options.hideMyLines) {
            model.hideMyLines = !rehearsal.options.hideMyLines
            rehearsal.hideMyLines(model.hideMyLines)
        }
        control("Tone", "waveform", "Show how you sound while you speak (T)",
                key: "t", isOn: rehearsal.showsTone) {
            if model.tone == nil { offersListener = true } else { showTone(!rehearsal.showsTone) }
        }
        .popover(isPresented: $offersListener) { ListenerRow().padding(16).frame(width: 420) }
        .onChange(of: model.tone != nil) {
            if model.tone != nil, offersListener {
                offersListener = false
                showTone(true)
            }
        }
    }

    private func showTone(_ shows: Bool) {
        model.showsTone = shows
        withAnimation(.easeOut(duration: 0.2)) { rehearsal.showTone(shows, with: model.tone) }
    }

    @ViewBuilder private var status: some View {
        switch rehearsal.phase {
        case .starting: pill { Text("Getting ready…") }
        case .mine:
            pill {
                Image(systemName: "mic.fill")
                    .scaleEffect(1 + CGFloat(min(1, max(0, rehearsal.level))) * 0.5)
                    .animation(.easeOut(duration: 0.1), value: rehearsal.level)
                Text("Your line")
            }
        case .finished where rehearsal.options.justMyLines: EmptyView()
        case .finished:
            if hasReview, next == nil || !isOver {
                Button { showsReview = true } label: { pill { Label("How it came across", systemImage: "waveform") } }
                    .buttonStyle(.plain)
            } else {
                pill {
                    if let next {
                        Label(model.goesOn ? "\(next.title) is next…" : "End of \(rehearsal.scene.title)", systemImage: "checkmark")
                    } else {
                        Label(rehearsal.isWatching || model.isRunThrough ? "The end" : "End of scene", systemImage: "checkmark")
                    }
                }
            }
        case .partner where rehearsal.isWaiting:
            pill {
                ProgressView().controlSize(.small).colorScheme(.dark)
                Text("Recording this line…")
            }
        case .partner, .paused: EmptyView()
        }
    }

    private func pill(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 7, content: content)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.black.opacity(0.4), in: Capsule())
    }

    /// A button with its name below. `isOn` makes it a switch.
    @ViewBuilder
    private func control(_ name: String, _ symbol: String, _ help: String, key: KeyEquivalent? = nil,
                         isMain: Bool = false, isOn: Bool? = nil, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) { Label(name, systemImage: symbol) }
            .buttonStyle(RoundButton(isMain: isMain, isOn: isOn == true, fill: theme.fill))
            .help(help)
            .accessibilityAddTraits(isOn == true ? .isSelected : [])
        if let key { button.keyboardShortcut(key, modifiers: []) } else { button }
    }
}

private struct LyricLine: View, Equatable {
    enum State { case past, cue, current, upcoming }

    let element: ScriptElement
    let mine: Bool
    let state: State
    let hidden: Bool
    let heard: Set<Int>
    let mineColor: Color


    private var opacity: Double {
        switch state {
        case .current: return 1
        case .cue: return 0.7
        case .upcoming: return 0.42
        case .past: return 0.3
        }
    }

    /// Long speeches are set smaller so that more of them fits.
    private var size: CGFloat {
        switch element.spoken.count {
        case ..<160: return 34
        case ..<450: return 28
        default: return 23
        }
    }

    var body: some View {
        Group {
            if element.kind == .direction {
                Text(element.spoken).font(.title3.italic()).foregroundStyle(.white)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(mine ? "\(element.speaker ?? "") · You" : element.speaker ?? "")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(mine ? mineColor : .white.opacity(0.75))
                    words
                        .font(.system(size: size, weight: .bold))
                        .lineSpacing(3)
                }
            }
        }
        .opacity(opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .animation(.easeInOut(duration: 0.35), value: state)
    }

    /// My words light up as they are heard.
    private var words: Text {
        guard mine, hidden || state == .current else {
            return Text(element.spoken).foregroundColor(.white)
        }
        var line = Text("")
        for (i, word) in element.spoken.split(whereSeparator: \.isWhitespace).enumerated() {
            let isWord = word.contains { $0.isLetter || $0.isNumber }
            let lit = heard.contains(i) || (!isWord && heard.contains(i - 1))
            let shown = hidden && !lit && isWord ? String(repeating: "▁", count: max(2, word.count)) : String(word)
            line = line + Text(shown + " ").foregroundColor(lit ? mineColor : .white.opacity(hidden ? 0.4 : 0.8))
        }
        return line
    }
}

/// The blurred first page, darkened enough for white text on any script.
private struct Backdrop: View {
    let image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                GeometryReader { area in
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: area.size.width, height: area.size.height)
                        .clipped()
                }
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.35)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color(red: 0.24, green: 0.16, blue: 0.36),
                                        Color(red: 0.07, green: 0.07, blue: 0.13)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

/// Lets the backdrop run under the title bar for as long as it is on screen.
struct DarkTitleBar: NSViewRepresentable {
    final class Probe: NSView {
        private weak var styled: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            restore()
            guard let window else { return }
            styled = window
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
        }

        func restore() {
            guard let styled else { return }
            styled.titlebarAppearsTransparent = false
            styled.titleVisibility = .visible
            styled.appearance = nil
            self.styled = nil
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.restore() }
}

private struct RoundButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let isMain: Bool
    let isOn: Bool
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        let size: CGFloat = isMain ? 54 : 40
        VStack(spacing: 5) {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .background(isMain || isOn ? fill : .white.opacity(0.14), in: Circle())
                .overlay { if isMain || isOn { Circle().strokeBorder(.white.opacity(0.35)) } }
                .frame(height: 54)
            configuration.label
                .labelStyle(.titleOnly)
                .font(.caption.weight(isOn ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .frame(width: 78)
        .contentShape(Rectangle())
        .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}
