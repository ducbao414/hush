import SwiftData
import SwiftUI

@main
struct HushApp: App {
    private let container: ModelContainer
    @State private var settings: AppSettings
    @State private var parakeet: ParakeetEngine
    @State private var keyboard: KeyboardSession
    @State private var audio: BackgroundAudio
    @State private var predictions: PredictionService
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
        let audio = BackgroundAudio()
        let predictions = PredictionService()
        _audio = State(initialValue: audio)
        _predictions = State(initialValue: predictions)
        _keyboard = State(initialValue: KeyboardSession(dictation: dictation, audio: audio, predictions: predictions))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(parakeet)
                .environment(keyboard)
                .environment(audio)
                .environment(predictions)
                .environment(inbox)
                .onOpenURL { inbox.handle($0) }
                .task {
                    KeyboardSession.clearClosedNotice()
                    predictions.setEnabled(settings.typing.predictiveText)
                    await parakeet.prepare()
                }
        }
        .modelContainer(container)
    }
}
