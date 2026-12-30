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

    private var hasReview: Bool { rehearsal.options.givesFeedback && !rehearsal.takes.isEmpty }

    private var showControls: Bool {
        controlsShown || overControls || rehearsal.phase == .paused || rehearsal.phase == .finished
    }

    var body: some View {
        lyrics
            .mask { edgeFade.ignoresSafeArea() }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .background { Backdrop(image: backdrop).ignoresSafeArea() }
            .environment(\.colorScheme, .dark)
            .onContinuousHover { phase in
                if case .active = phase { revealControls() }
            }
            .onAppear { revealControls() }
            .onDisappear { hideTask?.cancel() }
            .onChange(of: rehearsal.phase) { if rehearsal.phase == .finished, hasReview { showsReview = true } }
            .sheet(isPresented: $showsReview) {
                ReviewView(rehearsal: rehearsal, aims: model.aims(in: rehearsal.scene)).environment(\.colorScheme, .dark)
            }
    }

    /// Lines dissolve before they reach the title and the buttons.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 130)
            Color.black
            LinearGradient(colors: [.black, .clear, .clear], startPoint: .top, endPoint: .bottom).frame(height: 210)
        }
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
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: scrolling to a line needs every height to be exact.
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(Array(rehearsal.playlist.enumerated()), id: \.element) { position, i in
                        VStack(alignment: .leading, spacing: 6) {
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
                        }
                            .id(i)
                            .contentShape(Rectangle())
                            .onTapGesture { rehearsal.jump(to: i) }
                    }
                }
                .padding(.horizontal, 48)
                .padding(.top, 60)
                .padding(.bottom, 320)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            .onAppear { scroll(proxy, animated: false) }
            .task(id: rehearsal.index) {
                scroll(proxy)
                // Skipping quickly interrupts one scroll with the next, which
                // can stop short. Settle on the line once the skipping ends.
                try? await Task.sleep(for: .seconds(0.7))
                if !Task.isCancelled { scroll(proxy) }
            }
            .onChange(of: rehearsal.heard.heard.count) { _, _ in
                // Follow along inside a speech too long to fit the window.
                if let i = rehearsal.currentElement, isLong(i) { scroll(proxy) }
            }
        }
    }

    private func isLong(_ i: Int) -> Bool { rehearsal.scene.elements[i].spoken.count > 450 }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let i = rehearsal.currentElement else { return }
        var anchor = UnitPoint(x: 0, y: 0.4)
        if isLong(i) {
            let words = rehearsal.scene.elements[i].spoken.split(whereSeparator: \.isWhitespace).count
            anchor.y = min(1, Double((rehearsal.heard.heard.max() ?? -1) + 1) / Double(max(1, words)))
        }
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
                Button { model.endRehearsal() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(RoundButton(size: 32))
                    .keyboardShortcut(.cancelAction)
                    .help("Leave the rehearsal (Esc)")
                    .accessibilityLabel("Leave the rehearsal")
                Spacer()
                VStack(spacing: 1) {
                    Text(rehearsal.scene.title).font(.headline)
                    Text("You are \(rehearsal.me)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Color.clear.frame(width: 32, height: 32)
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
            HStack(spacing: 18) {
                control("Restart", "arrow.counterclockwise") { rehearsal.restart() }
                control("Repeat the cue (R)", "repeat.1", key: "r") { rehearsal.repeatCue() }
                control("Back (←)", "backward.fill", key: .leftArrow) { rehearsal.back() }
                control(rehearsal.phase == .paused ? "Resume (P)" : "Pause (P)",
                        rehearsal.phase == .paused ? "play.fill" : "pause.fill",
                        key: "p", size: 54) { rehearsal.togglePause() }
                control("Next line (Space)", "forward.fill", key: .space) { rehearsal.next() }
                control("Line! Hear your line (L)", "text.bubble.fill", key: "l") { rehearsal.prompt() }
                    .disabled(rehearsal.phase != .mine)
                // Balances Restart, so that Pause stays in the middle.
                Color.clear.frame(width: 38, height: 38)
            }
            .opacity(showControls ? 1 : 0)
            .onHover { overControls = $0 }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 20)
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
        case .finished:
            if hasReview {
                Button { showsReview = true } label: { pill { Label("How it came across", systemImage: "waveform") } }
                    .buttonStyle(.plain)
            } else {
                pill { Label("End of scene", systemImage: "checkmark") }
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

    @ViewBuilder
    private func control(_ name: String, _ symbol: String, key: KeyEquivalent? = nil, size: CGFloat = 38,
                         action: @escaping () -> Void) -> some View {
        let button = Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(RoundButton(size: size, filled: size > 50))
            .help(name)
            .accessibilityLabel(name)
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
    var size: CGFloat
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(filled ? .black : .white)
            .frame(width: size, height: size)
            .background(filled ? Color.white : Color.white.opacity(0.14), in: Circle())
            .contentShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}
