import AVFoundation
import SceneReaderCore
import SwiftUI

/// The sounds of the app itself: an orchestra tuning as it opens, steps on a
/// stage for its controls, and pages turning. Silent in a rehearsal and whenever the microphone is on.
@MainActor
enum InterfaceSounds {
    enum Click { case tap, on, off, page }

    /// The names of the settings, which are on until someone turns them off.
    static let clicksKey = "interfaceSounds", tuningKey = "tunesUp"

    static var inRehearsal = false { didSet { if inRehearsal { endTuning() } } }
    static var isListening = false { didSet { if isListening { endTuning() } } }

    /// Several takes of one sound. It is heard so often that it is never quite the
    /// same: another take each time, a little higher or lower.
    private struct Takes {
        let all: [(samples: [Float], rate: Double)]
        private var last = -1

        init(_ name: String) { all = (1...5).compactMap { InterfaceSounds.file("\(name)\($0)") }.compactMap(InterfaceSounds.samples) }

        /// `pitch` is in semitones, from the take's own.
        mutating func next(pitch: ClosedRange<Double>) -> AVAudioPlayer? {
            guard let take = all.indices.filter({ $0 != last }).randomElement() else { return nil }
            last = take
            // Played faster is higher, as with a tape.
            let speed = Double(PitchShift.multiplier(semitones: .random(in: pitch)))
            return try? AVAudioPlayer(data: TakeSound.wav(all[take].samples[...], rate: (all[take].rate * speed).rounded()))
        }
    }

    private static var pages = Takes("page"), steps = Takes("step")
    private static var playing: [AVAudioPlayer] = []
    private static var tuning: AVAudioPlayer?

    private nonisolated static func file(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "interface")
    }

    private nonisolated static func samples(of file: URL) -> (samples: [Float], rate: Double)? {
        guard let source = try? AVAudioFile(forReading: file),
              let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)),
              (try? source.read(into: buffer)) != nil, let data = buffer.floatChannelData else { return nil }
        return (Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))), source.processingFormat.sampleRate)
    }

    private static func isOn(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Returns whether it can be heard.
    @discardableResult
    static func play(_ click: Click) -> Bool {
        guard isOn(clicksKey), !inRehearsal, !isListening else { return false }
        let player = switch click {
        case .page: pages.next(pitch: -1.5...1.5)
        case .tap: steps.next(pitch: -1...1)
        // A switch steps up, and down again.
        case .on: steps.next(pitch: 2...3)
        case .off: steps.next(pitch: -3 ... -2)
        }
        guard let player else { return false }
        player.volume = 0.25
        playing = playing.filter(\.isPlaying) + [player]
        return player.play()
    }

    /// For when the app opens.
    static func opening() {
        _ = (pages, steps) // Loaded now, so that the first one isn't late.
        guard isOn(tuningKey), let file = file("tuning") else { return }
        tuning = try? AVAudioPlayer(contentsOf: file)
        tuning?.volume = 0.4
        tuning?.play()
    }

    /// The orchestra goes quiet when someone is about to speak.
    static func endTuning() {
        tuning?.setVolume(0, fadeDuration: 0.5)
        tuning = tuning?.isPlaying == true ? tuning : nil
    }
}

// The app's controls. These have the names of SwiftUI's own and take their place
// everywhere in the app, so that a new button has its sound without asking for it.

struct Button<Label: View>: View {
    @Environment(\.click) private var click
    private let role: ButtonRole?
    private let action: () -> Void
    private let label: Label

    init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        SwiftUI.Button(role: role) {
            InterfaceSounds.play(click)
            action()
        } label: { label }
    }
}

extension Button where Label == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

struct Toggle<Label: View>: View {
    @Binding private var isOn: Bool
    private let label: Label

    init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        _isOn = isOn
        self.label = label()
    }

    var body: some View {
        SwiftUI.Toggle(isOn: $isOn.sounding { $0 ? .on : .off }) { label }
    }
}

extension Toggle where Label == Text {
    init(_ title: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}

struct Picker<Label: View, Value: Hashable, Content: View>: View {
    @Binding private var selection: Value
    private let content: Content
    private let label: Label

    init(selection: Binding<Value>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selection = selection
        self.content = content()
        self.label = label()
    }

    var body: some View {
        SwiftUI.Picker(selection: $selection.sounding { _ in .tap }) { content } label: { label }
    }
}

extension Picker where Label == Text {
    init(_ title: String, selection: Binding<Value>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

extension Binding where Value: Equatable {
    /// Makes a sound when a control changes the value.
    @MainActor
    func sounding(_ click: @escaping (Value) -> InterfaceSounds.Click) -> Binding {
        Binding(get: { wrappedValue }, set: { value, transaction in
            let isNew = value != wrappedValue
            self.transaction(transaction).wrappedValue = value
            if isNew { MainActor.assumeIsolated { _ = InterfaceSounds.play(click(value)) } }
        })
    }
}

private struct ClickKey: EnvironmentKey { static let defaultValue = InterfaceSounds.Click.tap }

extension EnvironmentValues {
    /// What the buttons here sound like.
    var click: InterfaceSounds.Click {
        get { self[ClickKey.self] }
        set { self[ClickKey.self] = newValue }
    }
}
