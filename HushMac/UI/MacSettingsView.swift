import SwiftData
import SwiftUI

/// Settings: General (trigger key, sounds, login, permissions, model), Cleanup (Gemini), History.
struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralTab() }
            Tab("Cleanup", systemImage: "wand.and.stars") { CleanupTab() }
            Tab("History", systemImage: "clock") { HistoryTab() }
        }
        .frame(width: 520, height: 470)
    }
}

private struct GeneralTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MacSettings.self) private var macSettings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(MacDictation.self) private var mac
    @Environment(\.openWindow) private var openWindow
    @State private var accessibility = InputAccess.canPost
    @State private var microphone = Permissions.microphoneGranted

    var body: some View {
        @Bindable var macSettings = macSettings
        Form {
            Section {
                Picker("Double-tap to dictate", selection: $macSettings.triggerKey) {
                    ForEach(TriggerKey.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: macSettings.triggerKey) { mac.triggerKeyChanged() }
                Toggle("Play sounds", isOn: $macSettings.playSounds)
                Toggle("Launch at login", isOn: $macSettings.launchAtLogin)
                if let error = macSettings.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                Text("Double-tap the key to start, tap it once to finish; Esc cancels. The text is pasted where you're typing (your clipboard is put back afterwards).")
                    .foregroundStyle(.secondary)
            }

            Section("Permissions") {
                LabeledContent("Microphone") {
                    if microphone {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Settings") { InputAccess.openMicrophoneSettings() }
                    }
                }
                LabeledContent("Input Monitoring") {
                    if mac.isListeningForKey {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Settings") {
                            InputAccess.requestListen()
                            InputAccess.openInputMonitoringSettings()
                        }
                    }
                }
                LabeledContent("Accessibility") {
                    if accessibility {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Settings") {
                            InputAccess.requestPost()
                            InputAccess.openAccessibilitySettings()
                        }
                    }
                }
                Button("Show Setup…") { openWindow(id: SetupView.windowID) }
            }

            Section("Speech model") {
                switch parakeet.status {
                case .ready:
                    Label("Parakeet TDT v3, on this Mac", systemImage: "checkmark.circle.fill")
                case .downloading(let progress):
                    ProgressView("Downloading… \(progress.formatted(.percent.precision(.fractionLength(0))))", value: progress)
                case .notLoaded, .loading:
                    Label("Loading…", systemImage: "cpu")
                case .failed(let message):
                    LabeledContent("Failed: \(message)") {
                        Button("Retry") { Task { await parakeet.prepare() } }
                    }
                }
                Toggle("Show processing details", isOn: Bindable(settings).showProcessingDetails)
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                accessibility = InputAccess.canPost
                microphone = Permissions.microphoneGranted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct CleanupTab: View {
    @Environment(AppSettings.self) private var settings
    @State private var test: TestState = .idle

    enum TestState: Equatable { case idle, running, success(String), failure(String) }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Cleanup", selection: $settings.cleanupMode) {
                    ForEach(CleanupMode.allCases) { Text($0.title).tag($0) }
                }
                if settings.cleanupMode != .off {
                    Toggle("Let Gemini hear the audio", isOn: $settings.cleanupSendsAudio)
                }
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }

            Section {
                SecureField("API key", text: $settings.apiKey)
                    .font(.body.monospaced())
                TextField("Model", text: $settings.modelID, prompt: Text(CleanupService.defaultModel))
                    .font(.body.monospaced())
                HStack {
                    Button("Test cleanup", action: runTest)
                        .disabled(test == .running || !settings.hasAPIKey)
                    Spacer()
                    switch test {
                    case .idle: EmptyView()
                    case .running: ProgressView().controlSize(.small)
                    case .success(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failure(let text): Text(text).foregroundStyle(.red).lineLimit(2)
                    }
                }
            } header: {
                Text("Gemini")
            } footer: {
                HStack(spacing: 4) {
                    Text("Your key is stored in this Mac's Keychain.")
                    Link("Get a key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                }
                .foregroundStyle(.secondary)
            }

            Section {
                TextEditor(text: $settings.vocabularyText)
                    .font(.body)
                    .frame(minHeight: 70)
            } header: {
                Text("Custom vocabulary")
            } footer: {
                Text("One term per line: names, jargon, product names. Hush gives them to Gemini so they're spelled exactly (cleanup must be on).")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.apiKey) { test = .idle }
        .onChange(of: settings.modelID) { test = .idle }
    }

    private var footer: String {
        guard settings.cleanupMode != .off else { return settings.cleanupMode.explanation }
        return settings.cleanupMode.explanation + " " + (settings.cleanupSendsAudio
            ? "Gemini also listens to your recording, so it can catch a word heard wrong even when it fits the sentence. Slower (about a second more) and your voice leaves the Mac."
            : "Gemini gets only the transcript text: faster, and your voice never leaves the Mac.")
    }

    private func runTest() {
        test = .running
        let service = settings.makeCleanupService()
        Task {
            let clock = ContinuousClock()
            let start = clock.now
            do {
                _ = try await service.clean("um so uh this is is a test of hush", mode: .light)
                test = .success("OK · \(Int((clock.now - start) / .milliseconds(1))) ms")
            } catch {
                test = .failure(error.localizedDescription)
            }
        }
    }
}

private struct HistoryTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Query(sort: \DictationEntry.createdAt, order: .reverse) private var history: [DictationEntry]
    @State private var confirmClear = false

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 0) {
            Form {
                Toggle("Keep history", isOn: $settings.keepHistory)
                Toggle("Save recordings (for accuracy testing)", isOn: $settings.saveRecordings)
            }
            .formStyle(.grouped)
            .frame(height: 110)

            if history.isEmpty {
                ContentUnavailableView("No dictations yet", systemImage: "waveform",
                                       description: Text("Your last \(DictationEntry.historyLimit) dictations show up here."))
            } else {
                List(history) { entry in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.bestText).lineLimit(3).textSelection(.enabled)
                            Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Copy") { TextInserter.copy(entry.bestText) }
                    }
                    .padding(.vertical, 2)
                }
                HStack {
                    Button("Show Recordings in Finder") { NSWorkspace.shared.open(RecordingStore.directory) }
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClear = true }
                }
                .padding(10)
            }
        }
        .confirmationDialog("Delete all \(history.count) dictations?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { DictationEntry.deleteAll(in: context) }
        } message: {
            Text("Their saved recordings are deleted too.")
        }
    }
}
