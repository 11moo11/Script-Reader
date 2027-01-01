import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        InterfaceSounds.opening()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SceneReaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = UpdateModel()
    @StateObject private var installer = VoiceInstaller()
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup("Full Company") {
            ContentView()
                .environmentObject(model)
                .environmentObject(library)
                .environmentObject(installer)
                .frame(minWidth: 820, minHeight: 560)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Script…") { model.chooseFile() }
                    .keyboardShortcut("o")
                    .disabled(model.rehearsal != nil || !model.onboarded)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updater)
                .environmentObject(library)
                .environmentObject(installer)
        }
    }
}
