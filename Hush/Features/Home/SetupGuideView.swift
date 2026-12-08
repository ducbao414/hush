import SwiftUI

/// First-run guide: microphone → add the keyboard + Full Access → Gemini key (optional) → try it.
/// Each step ticks itself off when the user comes back from Settings.
struct SetupGuideView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    enum Step: Int, CaseIterable { case welcome, microphone, keyboard, gemini, tryIt }

    @State private var step: Step = .welcome
    @State private var status = SetupStatus.current()
    @State private var micDenied = Permissions.microphoneDenied
    @State private var tryText = ""

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step.rawValue), total: Double(Step.allCases.count - 1))
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .opacity(step == .welcome ? 0 : 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)

            VStack(spacing: 10) {
                modelStatus
                primaryButton
                if let secondary = secondaryButton { secondary }
            }
            .padding(24)
        }
        .animation(.snappy, value: step)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onAppear(perform: refresh)
        .onChange(of: tryText) { refresh() } // the keyboard confirms Full Access when it runs
        .interactiveDismissDisabled()
    }

    private func refresh() {
        status = .current()
        micDenied = Permissions.microphoneDenied
    }

    // MARK: - Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            StepHeader(icon: "keyboard.fill", title: "Dictate anywhere with Hush")
            Bullet(icon: "mic.fill", text: "Tap the mic on the Hush keyboard in any app, speak, tap **Done**. The text appears where you're typing.")
            Bullet(icon: "cpu", text: "Your speech is transcribed on this iPhone, then optionally polished by Gemini.")
            Bullet(icon: "circle.fill", text: "Keyboards can't use the mic themselves. Opening Hush turns the keyboard's mic on (if it's off, tapping the mic opens Hush for a moment; tap ◀ to go back). Hush then keeps the mic ready for a while (iOS shows an orange dot), so later taps dictate right where you are.")

        case .microphone:
            StepHeader(icon: "mic.fill", title: "Allow the microphone")
            Text("Hush records only while you dictate. Hush will also ask to send a notification, used only to tell you when the keyboard's mic was turned off because Hush was closed.")
                .foregroundStyle(.secondary)
            if status.microphone {
                Done(text: "Microphone allowed")
            } else if micDenied {
                Label("Microphone access is off. Turn on **Microphone** for Hush in Settings.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

        case .keyboard:
            StepHeader(icon: "keyboard", title: "Add the Hush keyboard")
            VStack(alignment: .leading, spacing: 10) {
                Numbered(1, "Tap **Open Settings** below.")
                Numbered(2, "Tap **Keyboards**, then turn on **Hush**.")
                Numbered(3, "Turn on **Allow Full Access**. Hush's keyboard needs it to talk to the app; it doesn't send what you type anywhere.")
                Numbered(4, "Come back here.")
            }
            VStack(alignment: .leading, spacing: 8) {
                Check(done: status.keyboardAdded, text: "Hush keyboard added")
                Check(done: status.fullAccess, text: status.fullAccess ? "Full Access allowed" : "Full Access (confirmed the first time you use the keyboard)")
            }
            .padding(.top, 4)

        case .gemini:
            @Bindable var settings = settings
            StepHeader(icon: "sparkles", title: "Polish with Gemini (optional)")
            Text("With a Gemini API key, Hush sends the recording to Gemini Flash-Lite, which fixes misheard words, removes filler words and self-corrections, and adds punctuation. Without one, you get the on-device transcript as is.")
                .foregroundStyle(.secondary)
            SecureField("Paste your Gemini API key", text: $settings.apiKey)
                .textContentType(.password)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(12)
                .background(.quaternary, in: .rect(cornerRadius: 10))
            Link("Get a key at Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                .font(.subheadline)
            Text("Stored in the iOS Keychain on this iPhone only.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .tryIt:
            StepHeader(icon: "text.cursor", title: "Try it")
            VStack(alignment: .leading, spacing: 10) {
                Numbered(1, "Tap the field below.")
                Numbered(2, "Switch to the Hush keyboard with 🌐 (hold it to pick from the list).")
                Numbered(3, "Tap the mic, say something, tap **Done**. (Here in Hush the mic turns on without leaving.)")
            }
            TextField("Your dictation appears here", text: $tryText, axis: .vertical)
                .lineLimit(3...6)
                .padding(12)
                .background(.quaternary, in: .rect(cornerRadius: 10))
            if !tryText.trimmingCharacters(in: .whitespaces).isEmpty, status.fullAccess {
                Done(text: "It works. Use the Hush keyboard in any app.")
            }
        }
    }

    // MARK: - Buttons

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .welcome:
            bigButton("Get started") { step = .microphone }
        case .microphone:
            if status.microphone {
                bigButton("Continue") { step = .keyboard }
            } else if micDenied {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            } else {
                bigButton("Allow microphone") {
                    Task {
                        _ = await Permissions.requestMicrophone()
                        refresh()
                        if status.microphone {
                            await KeyboardSession.requestNotificationPermission()
                            step = .keyboard
                        }
                    }
                }
            }
        case .keyboard:
            if status.keyboardAdded {
                bigButton("Continue") { step = .gemini }
            } else {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            }
        case .gemini:
            bigButton(settings.hasAPIKey ? "Continue" : "Skip for now") { step = .tryIt }
        case .tryIt:
            bigButton("Done") { finish() }
        }
    }

    private var secondaryButton: AnyView? {
        switch step {
        case .keyboard where !status.keyboardAdded:
            AnyView(Button("I'll do this later") { step = .gemini })
        case .keyboard where !status.fullAccess:
            AnyView(Button("Open Settings again") { openURL(KeyboardSetup.settingsURL) })
        case .welcome:
            AnyView(Button("Skip setup") { finish() }.foregroundStyle(.secondary))
        default:
            nil
        }
    }

    @ViewBuilder
    private var modelStatus: some View {
        if case .downloading(let progress) = parakeet.status {
            VStack(spacing: 4) {
                ProgressView(value: progress)
                Text("Downloading speech model in the background… \(progress.formatted(.percent.precision(.fractionLength(0))))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 4)
        }
    }

    private func finish() {
        settings.hasCompletedSetup = true
    }

    private func bigButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
    }
}

// MARK: - Pieces

private struct StepHeader: View {
    let icon: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tint)
            Text(title)
                .font(.largeTitle.weight(.bold))
        }
        .padding(.top, 20)
    }
}

private struct Bullet: View {
    let icon: String
    let text: LocalizedStringKey

    var body: some View {
        Label { Text(text) } icon: {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 24)
        }
    }
}

private struct Numbered: View {
    let number: Int
    let text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        Label { Text(text) } icon: {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.tint))
        }
    }
}

private struct Check: View {
    let done: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? .green : .secondary)
    }
}

private struct Done: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .font(.headline)
    }
}
