import SwiftUI

enum AppTab: Hashable { case home, settings }

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(KeyboardSession.self) private var keyboard
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(PredictionService.self) private var predictions
    @Environment(URLInbox.self) private var inbox
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "keyboard", value: .home) {
                HomeView()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsView()
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { !settings.hasCompletedSetup },
            set: { if !$0 { settings.hasCompletedSetup = true } }
        )) {
            SetupGuideView()
        }
        .onChange(of: inbox.pending) {
            if scenePhase == .active { handleActivation() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { handleActivation() }
        }
        .onChange(of: settings.hasCompletedSetup) { _, done in
            if done, scenePhase == .active { handleActivation() }
        }
        .task {
            if scenePhase == .active { handleActivation() }
        }
    }

    /// Runs whenever Hush becomes active or a `hush://` URL arrives.
    private func handleActivation() {
        parakeet.resumeIfNeeded()
        predictions.resumeIfNeeded(enabled: settings.typing.predictiveText)
        switch inbox.take() {
        case .session:
            // The keyboard's mic was tapped with no session: start one; the keyboard records when back.
            tab = .home
            keyboard.start()
            return
        case .setup:
            settings.hasCompletedSetup = false
        case nil:
            break
        }
        // Opening Hush readies the keyboard.
        if settings.hasCompletedSetup, settings.keyboardAutoStart, !keyboard.isActive {
            keyboard.start()
        }
    }
}
