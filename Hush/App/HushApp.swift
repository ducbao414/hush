import SwiftData
import SwiftUI

@main
struct HushApp: App {
    private let container: ModelContainer
    @State private var settings: AppSettings
    @State private var parakeet: ParakeetEngine
    @State private var keyboard: KeyboardSession
    @State private var inbox = URLInbox()

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: DictationEntry.self)
        } catch {
            // History is a convenience; never block dictation on a store problem.
            container = try! ModelContainer(for: DictationEntry.self, configurations: .init(isStoredInMemoryOnly: true))
        }
        let settings = AppSettings()
        let parakeet = ParakeetEngine()
        let dictation = DictationController(settings: settings, parakeet: parakeet, modelContext: container.mainContext)
        self.container = container
        _settings = State(initialValue: settings)
        _parakeet = State(initialValue: parakeet)
        _keyboard = State(initialValue: KeyboardSession(dictation: dictation, settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(parakeet)
                .environment(keyboard)
                .environment(inbox)
                .onOpenURL { inbox.handle($0) }
                .task {
                    KeyboardSession.clearClosedNotice()
                    await parakeet.prepare()
                }
        }
        .modelContainer(container)
    }
}
