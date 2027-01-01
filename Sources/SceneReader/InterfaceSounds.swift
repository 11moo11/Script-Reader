import AVFoundation
import SceneReaderCore
import SwiftUI

/// The sounds of the app itself: an orchestra tuning as it opens, and soft taps
/// for its controls. Silent in a rehearsal and whenever the microphone is on.
@MainActor
enum InterfaceSounds {
    enum Click: String { case tap, on, off, page }

    /// The names of the settings, which are on until someone turns them off.
    static let clicksKey = "interfaceSounds", tuningKey = "tunesUp"

    static var inRehearsal = false { didSet { if inRehearsal { endTuning() } } }
    static var isListening = false { didSet { if isListening { endTuning() } } }

    private static let volume: Float = 0.25
    private static let clicks = Dictionary(uniqueKeysWithValues: [Click.tap, .on, .off].compactMap { click in
        player(click.rawValue, volume: volume).map { (click, $0) }
    })
    private static var tuning: AVAudioPlayer?

    /// Turning a page is the most common sound, so it is never quite the same: one of
    /// several takes, a little higher or lower each time.
    private static let pages = (1...5).compactMap { file("page\($0)") }.compactMap(samples)
    private static var lastPage = -1
    private static var turning: [AVAudioPlayer] = []

    /// How far a page goes from its own pitch, in semitones.
    private static let pageRange = -1.5...1.5

    private static func file(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "interface")
    }

    private static func samples(of file: URL) -> (samples: [Float], rate: Double)? {
        guard let source = try? AVAudioFile(forReading: file),
              let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)),
              (try? source.read(into: buffer)) != nil, let data = buffer.floatChannelData else { return nil }
        return (Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))), source.processingFormat.sampleRate)
    }

    private static func turnPage() -> Bool {
        // Any take but the last one.
        guard let take = pages.indices.filter({ $0 != lastPage }).randomElement() else { return false }
        lastPage = take
        // Played faster is higher, as with a tape.
        let pitch = Double(PitchShift.multiplier(semitones: .random(in: pageRange)))
        let sound = TakeSound.wav(pages[take].samples[...], rate: (pages[take].rate * pitch).rounded())
        guard let player = try? AVAudioPlayer(data: sound) else { return false }
        player.volume = volume
        turning = turning.filter(\.isPlaying) + [player]
        return player.play()
    }

    private static func player(_ name: String, volume: Float) -> AVAudioPlayer? {
        guard let file = file(name),
              let player = try? AVAudioPlayer(contentsOf: file) else { return nil }
        player.volume = volume
        player.prepareToPlay()
        return player
    }

    private static func isOn(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Returns whether it can be heard.
    @discardableResult
    static func play(_ click: Click) -> Bool {
        guard isOn(clicksKey), !inRehearsal, !isListening else { return false }
        if click == .page { return turnPage() }
        guard let player = clicks[click] else { return false }
        player.currentTime = 0
        return player.play()
    }

    /// For when the app opens.
    static func opening() {
        _ = (clicks, pages) // Loaded now, so that the first tap isn't late.
        guard isOn(tuningKey) else { return }
        tuning = player("tuning", volume: 0.4)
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
