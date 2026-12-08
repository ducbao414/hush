import SwiftUI

/// First-run guide: microphone → add the keyboard + Full Access → try it. (Gemini cleanup is opt-in in Settings.)
/// Each step ticks itself off when the user comes back from Settings. The current step is saved,
/// because changing Full Access (or other permissions) in Settings makes iOS restart Hush.
struct SetupGuideView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    enum Step: Int, CaseIterable { case welcome, microphone, keyboard, tryIt }

    @AppStorage("setupGuideStep") private var step: Step = .welcome
    @FocusState private var checkFieldFocused: Bool
    @State private var status = SetupStatus.current()
    @State private var micDenied = Permissions.microphoneDenied
    @State private var tryText = ""
    @State private var checkText = ""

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
        .onChange(of: step) { focusCheckFieldIfNeeded() }
        .task {
            // The keyboard checks in as soon as it runs with Full Access; tick the step off right away.
            for await _ in DarwinObserver.notifications(KeyboardBridge.fullAccessNotification) { refresh() }
        }
        .interactiveDismissDisabled()
    }

    private func refresh() {
        status = .current()
        micDenied = Permissions.microphoneDenied
        // Nothing left to do on the microphone step (e.g. allowed earlier): move on.
        if step == .microphone, status.microphone {
            Task { await KeyboardSession.requestNotificationPermission() } // asks only once
            step = nextStep(after: .microphone)
        }
        focusCheckFieldIfNeeded()
    }

    /// The first step after `step` that still has something to do.
    private func nextStep(after step: Step) -> Step {
        Step.allCases.first { candidate in
            guard candidate.rawValue > step.rawValue else { return false }
            switch candidate {
            case .welcome: return false
            case .microphone: return !status.microphone
            case .keyboard: return !(status.keyboardAdded && status.fullAccess)
            case .tryIt: return true
            }
        } ?? .tryIt
    }

    /// Bring the keyboard up on the Full Access check so it's one 🌐 tap away.
    private func focusCheckFieldIfNeeded() {
        guard step == .keyboard, status.keyboardAdded, !status.fullAccess else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(400)) // let the view settle after returning from Settings
            checkFieldFocused = true
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            StepHeader(icon: "keyboard.fill", title: "Dictate anywhere with Hush")
            Bullet(icon: "mic.fill", text: "Tap the mic on the Hush keyboard in any app, speak, tap **Done**. The text appears where you're typing.")
            Bullet(icon: "cpu", text: "Your speech is transcribed right on this iPhone, offline. (Optional Gemini polishing is in Settings.)")
            Bullet(icon: "circle.fill", text: "Leave Hush running in the background: it does the transcribing. If it isn't running, tapping the mic opens it for a moment; tap ◀ to go back and the keyboard starts listening.")

        case .microphone:
            StepHeader(icon: "mic.fill", title: "Allow the microphone")
            Text("The Hush keyboard records only while you dictate. Hush will also ask to send a notification, used only to tell you when the keyboard can't dictate because Hush was closed.")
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
                Numbered(4, "Come back here. iOS restarts Hush when Full Access changes, so it may close or reopen; that's normal, and the guide picks up where you left off.")
            }
            VStack(alignment: .leading, spacing: 8) {
                Check(done: status.keyboardAdded, text: "Hush keyboard added")
                Check(done: status.fullAccess, text: "Full Access allowed")
            }
            .padding(.top, 4)
            if status.keyboardAdded, !status.fullAccess {
                // iOS doesn't tell apps whether Full Access is on; only the keyboard knows. Showing it once confirms it.
                Text("iOS only tells the keyboard itself about Full Access. To confirm it, tap the field below and switch to the Hush keyboard with 🌐.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("Tap here, then switch to Hush with 🌐", text: $checkText)
                    .focused($checkFieldFocused)
                    .padding(12)
                    .background(.quaternary, in: .rect(cornerRadius: 10))
                Text("If the keyboard shows a lock, Full Access is still off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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
            bigButton("Get started") { step = nextStep(after: .welcome) }
        case .microphone:
            if status.microphone {
                bigButton("Continue") { step = nextStep(after: .microphone) }
            } else if micDenied {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            } else {
                bigButton("Allow microphone") {
                    Task {
                        _ = await Permissions.requestMicrophone()
                        refresh() // moves on (and asks for notifications) once allowed
                    }
                }
            }
        case .keyboard:
            if status.keyboardAdded {
                bigButton("Continue") { step = .tryIt }
            } else {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            }
        case .tryIt:
            bigButton("Done") { finish() }
        }
    }

    private var secondaryButton: AnyView? {
        switch step {
        case .keyboard where !status.keyboardAdded:
            AnyView(Button("I'll do this later") { step = .tryIt })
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
        step = .welcome // a reopened guide starts over (and skips what's done)
        settings.hasCompletedSetup = true
    }

    private func bigButton(_ title: String, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        return Group {
            if #available(iOS 26, *) {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.borderedProminent)
            }
        }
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
