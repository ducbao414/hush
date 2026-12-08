import SwiftUI

enum AppTab: Hashable { case home, history, settings }

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(KeyboardSession.self) private var keyboard
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(URLInbox.self) private var inbox
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "keyboard", value: .home) {
                HomeView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: .history) {
                HistoryView()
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
        switch inbox.take() {
        case .session:
            // The keyboard's mic was tapped with no session: start one and record right away.
            tab = .home
            Task { await keyboard.start(recordNow: true) }
            return
        case .setup:
            settings.hasCompletedSetup = false
        case nil:
            break
        }
        // Opening Hush readies the keyboard (without prompting for the mic outside the setup guide).
        if settings.hasCompletedSetup, settings.keyboardAutoStart, Permissions.microphoneGranted, !keyboard.isActive {
            Task { await keyboard.start(recordNow: false) }
        }
    }
}
