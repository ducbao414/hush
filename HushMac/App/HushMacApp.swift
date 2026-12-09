import SwiftData
import SwiftUI

/// Hush for the Mac: a menu bar app. Double-tap the trigger key anywhere to dictate; the text is pasted
/// where you're typing. Same pipeline as the iPhone app (Parakeet on-device, optional Gemini cleanup).
@main
struct HushMacApp: App {
    private let container: ModelContainer
    @State private var settings: AppSettings
    @State private var macSettings: MacSettings
    @State private var parakeet: ParakeetEngine
    @State private var mac: MacDictation

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: DictationEntry.self)
        } catch {
            // History is a convenience; never block dictation on a store problem.
            container = try! ModelContainer(for: DictationEntry.self, configurations: .init(isStoredInMemoryOnly: true))
        }
        let settings = AppSettings()
        let macSettings = MacSettings()
        let parakeet = ParakeetEngine()
        let dictation = DictationController(settings: settings, parakeet: parakeet, modelContext: container.mainContext)
        let mac = MacDictation(dictation: dictation, settings: macSettings)
        self.container = container
        _settings = State(initialValue: settings)
        _macSettings = State(initialValue: macSettings)
        _parakeet = State(initialValue: parakeet)
        _mac = State(initialValue: mac)
        mac.startListening()
        Task { await parakeet.prepare() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environment(settings)
                .environment(macSettings)
                .environment(parakeet)
                .environment(mac)
                .modelContainer(container)
        } label: {
            Image(systemName: menuBarIcon)
        }

        Settings {
            MacSettingsView()
                .environment(settings)
                .environment(macSettings)
                .environment(parakeet)
                .environment(mac)
                .modelContainer(container)
        }

        Window("Welcome to Hush", id: SetupView.windowID) {
            SetupView()
                .environment(settings)
                .environment(macSettings)
                .environment(parakeet)
                .environment(mac)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(settings.hasCompletedSetup ? .suppressed : .presented)
    }

    private var menuBarIcon: String {
        switch mac.state {
        case .recording: "mic.fill"
        case .transcribing, .cleaning: "ellipsis.circle"
        case .idle: "waveform"
        }
    }
}
