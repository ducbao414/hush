import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(KeyboardSession.self) private var keyboard
    @Environment(BackgroundAudio.self) private var audio
    @Environment(PredictionService.self) private var predictions
    @State private var revealKey = false
    @State private var test: TestState = .idle
    @State private var recordings = RecordingStore.summary()
    @State private var confirmDeleteRecordings = false
    @State private var confirmClearHistory = false
    @Environment(\.modelContext) private var context
    @Query private var history: [DictationEntry]

    enum TestState: Equatable {
        case idle, running
        case success(String)
        case failure(String)
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                geminiSection(settings: $settings.apiKey, model: $settings.modelID)

                Section {
                    Picker("Cleanup", selection: $settings.cleanupMode) {
                        ForEach(CleanupMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    if settings.cleanupMode != .off {
                        Toggle("Let Gemini hear the audio", isOn: $settings.cleanupSendsAudio)
                    }
                } header: {
                    Text("Cleanup")
                } footer: {
                    if settings.cleanupMode == .off {
                        Text(settings.cleanupMode.explanation)
                    } else {
                        Text(settings.cleanupMode.explanation + " " + (settings.cleanupSendsAudio
                            ? "Gemini also listens to your recording, so it can catch a word heard wrong even when it fits the sentence. Slower (about a second more) and your voice leaves the iPhone."
                            : "Gemini gets only the transcript text: faster, and your voice never leaves the iPhone. Turn on \"Let Gemini hear the audio\" to also catch words heard wrong that still fit the sentence."))
                    }
                }

                Section {
                    Toggle("Write numbers as digits", isOn: $settings.numbersAsDigits)
                } footer: {
                    Text("\u{201C}twelve thirty a.m.\u{201D} becomes 12:30 a.m., \u{201C}forty dollars\u{201D} becomes $40, on the iPhone. Everyday small numbers (\u{201C}one of the\u{201D}, \u{201C}two kids\u{201D}) stay words. English only; Gemini cleanup formats numbers itself.")
                }

                Section {
                    TextEditor(text: $settings.vocabularyText)
                        .frame(minHeight: 110)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Custom vocabulary")
                } footer: {
                    Text("One term per line: names, jargon, product names. Hush gives them to Gemini so they're spelled exactly (cleanup must be on).")
                }

                keyboardSection(autoStart: $settings.keyboardAutoStart)

                whiteNoiseSection

                Section {
                    Toggle("Auto-Correction", isOn: $settings.typing.autoCorrection)
                    Toggle("Auto-Capitalization", isOn: $settings.typing.autoCapitalization)
                    Toggle("\u{201C}.\u{201D} Shortcut", isOn: $settings.typing.periodShortcut)
                    Toggle("Key Haptics", isOn: $settings.typing.keyHaptics)
                    Toggle("Predictive Text", isOn: $settings.typing.predictiveText)
                    predictionStatusRow
                } header: {
                    Text("Typing")
                } footer: {
                    Text("Double-tapping the space bar types a period and a space. Delete right after an autocorrection to undo it. Hold a letter for accents; hold or swipe the space bar to move the cursor. Your text replacements (Settings › General › Keyboard) work too.\n\nPredictive Text suggests the next word with a small language model (\(PredictionService.downloadSizeText), downloaded once) that runs on this iPhone inside Hush, so it works only while Hush is running. What you type never leaves your iPhone.")
                }
                .onChange(of: settings.typing.predictiveText) { _, on in predictions.setEnabled(on) }

                speechModelSection

                Section {
                    Toggle("Keep history", isOn: $settings.keepHistory)
                    Button("Clear history", role: .destructive) { confirmClearHistory = true }
                        .disabled(history.isEmpty)
                        .confirmationDialog("Delete all \(history.count) dictations?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                            Button("Clear history", role: .destructive) {
                                DictationEntry.deleteAll(in: context)
                                recordings = RecordingStore.summary()
                            }
                        } message: {
                            Text("Their saved recordings are deleted too.")
                        }
                } header: {
                    Text("History")
                } footer: {
                    Text("Hush keeps your last \(DictationEntry.historyLimit) dictations on this iPhone (Home › Recent dictations), so you can copy one again if it didn't land where you were typing. Turning this off stops new ones from being kept; clear the rest with Clear history.")
                }

                recordingsSection(save: $settings.saveRecordings)
            }
            .navigationTitle("Settings")
            .scrollDismissesKeyboard(.interactively)
            .onAppear { recordings = RecordingStore.summary() }
            .onChange(of: settings.saveRecordings) { recordings = RecordingStore.summary() }
            .onChange(of: settings.apiKey) { test = .idle }
            .onChange(of: settings.modelID) { test = .idle }
        }
    }

    // MARK: - Gemini

    private func geminiSection(settings key: Binding<String>, model: Binding<String>) -> some View {
        Section {
            HStack {
                Group {
                    if revealKey {
                        TextField("API key", text: key)
                    } else {
                        SecureField("API key", text: key)
                    }
                }
                .textContentType(.password)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.body.monospaced())
                Button {
                    revealKey.toggle()
                } label: {
                    Image(systemName: revealKey ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            LabeledContent("Model") {
                TextField(CleanupService.defaultModel, text: model)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.callout.monospaced())
            }
            Button {
                runTest()
            } label: {
                HStack {
                    Text("Test cleanup")
                    Spacer()
                    testStatus
                }
            }
            .disabled(test == .running || !settings.hasAPIKey)
        } header: {
            Text("Gemini")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your key is stored in the iOS Keychain on this device only.")
                Link("Get a key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
            }
        }
    }

    @ViewBuilder
    private var testStatus: some View {
        switch test {
        case .idle: EmptyView()
        case .running: ProgressView()
        case .success(let ms):
            Label(ms, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.footnote)
        case .failure(let message):
            Text(message).foregroundStyle(.red).font(.footnote).multilineTextAlignment(.trailing)
        }
    }

    private func runTest() {
        test = .running
        let service = settings.makeCleanupService()
        Task {
            let clock = ContinuousClock()
            let start = clock.now
            do {
                _ = try await service.clean("um so uh this is is a test of hush", mode: .light)
                let ms = Int((clock.now - start) / .milliseconds(1))
                test = .success("OK · \(ms) ms")
            } catch {
                test = .failure(error.localizedDescription)
            }
        }
    }

    // MARK: - Recordings (testing)

    private func recordingsSection(save: Binding<Bool>) -> some View {
        Section {
            Toggle("Show processing details", isOn: Bindable(settings).showProcessingDetails)
            Toggle("Save recordings", isOn: save)
            if recordings.count > 0 {
                LabeledContent("Saved", value: "\(recordings.count) · \(ByteCountFormatter.string(fromByteCount: recordings.bytes, countStyle: .file))")
                ShareLink(item: RecordingsArchive(), preview: SharePreview("Hush recordings (\(recordings.count))")) {
                    Label("Export recordings", systemImage: "square.and.arrow.up")
                }
                Button("Delete all recordings", role: .destructive) {
                    confirmDeleteRecordings = true
                }
                .confirmationDialog("Delete all \(recordings.count) recordings?", isPresented: $confirmDeleteRecordings, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        RecordingStore.deleteAll()
                        recordings = RecordingStore.summary()
                    }
                }
            }
        } header: {
            Text("Accuracy testing")
        } footer: {
            Text("Processing details show, in Recent dictations and briefly on the keyboard, which stages made the text and how long each took (e.g. Parakeet → Gemini, or Gemini failed). Save recordings keeps each dictation's audio (about 2 MB a minute) and what Hush produced, on this device only, so you can export them as a zip to compare speech engines. Deleting a dictation from history deletes its recording.")
        }
    }

    // MARK: - Keyboard

    private var whiteNoiseSection: some View {
        @Bindable var audio = audio
        return Section {
            Toggle("Play white noise", isOn: $audio.playsWhiteNoise)
            if audio.playsWhiteNoise {
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $audio.whiteNoiseVolume, in: 0.05...1)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("White noise volume")
            }
            if let error = audio.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("White noise")
        } footer: {
            Text("Steady white noise masks distracting sounds around you (conversations, traffic, an open office), which helps many people focus while working or studying. It keeps playing in the background, alongside your music, until you turn it off or close Hush.")
        }
    }

    private func keyboardSection(autoStart: Binding<Bool>) -> some View {
        Section {
            Toggle("Ready the keyboard when Hush opens", isOn: autoStart)
            if keyboard.isActive {
                Button("Turn off the keyboard now", role: .destructive) { keyboard.end() }
            }
            Button("Show setup guide") { settings.hasCompletedSetup = false }
        } header: {
            Text("Keyboard")
        } footer: {
            Text("The keyboard records your voice itself; Hush transcribes it in the background. To stay running, Hush plays silence (no mic, no orange dot) until you turn it off or close Hush. If Hush isn't running, the keyboard's mic opens it for a moment; tap ◀ to go back and it starts listening.")
        }
    }

    // MARK: - Predictive text

    @ViewBuilder
    private var predictionStatusRow: some View {
        switch predictions.status {
        case .off, .ready:
            EmptyView()
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading prediction model… \(progress.formatted(.percent.precision(.fractionLength(0))))")
                    .font(.subheadline)
                ProgressView(value: progress)
            }
        case .loading:
            Label("Loading prediction model…", systemImage: "cpu")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label("Prediction model failed: \(message)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Retry") { predictions.setEnabled(true) }
            }
        }
    }

    // MARK: - Speech model

    private var speechModelSection: some View {
        Section {
            switch parakeet.status {
            case .ready:
                LabeledContent("Parakeet v3") {
                    Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case .notLoaded:
                LabeledContent("Parakeet v3") { Text("Not loaded").foregroundStyle(.secondary) }
            case .loading:
                LabeledContent("Parakeet v3") { ProgressView() }
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloading Parakeet v3… \(progress.formatted(.percent.precision(.fractionLength(0))))")
                    ProgressView(value: progress)
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Couldn't load Parakeet: \(message)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Retry") { Task { await parakeet.prepare() } }
                }
            }
        } header: {
            Text("Speech model")
        } footer: {
            Text("Parakeet runs on your iPhone (about 0.5 GB, downloaded once) and detects the language automatically. Dictation is available once it's ready.")
        }
    }
}
