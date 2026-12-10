import SwiftUI

/// First-run guide: microphone → notifications → add the keyboard + Full Access, then Home (which has a Try it field and the
/// speech model's progress; a test here could fail just because the model is still downloading or loading).
/// Gemini cleanup is opt-in in Settings.
/// Each step ticks itself off when the user comes back from Settings. The current step is saved,
/// because changing Full Access (or other permissions) in Settings makes iOS restart Hush.
struct SetupGuideView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    enum Step: Int, CaseIterable { case welcome, microphone, notifications, keyboard }

    @AppStorage("setupGuideStep") private var step: Step = .welcome
    @State private var status = SetupStatus.current()
    @State private var micDenied = Permissions.microphoneDenied
    /// The user has answered the notification prompt (either way), so it can't be shown again.
    @State private var notificationsDecided = false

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
        .interactiveDismissDisabled()
    }

    private func refresh() {
        status = .current()
        micDenied = Permissions.microphoneDenied
        Task {
            notificationsDecided = await KeyboardSession.notificationPermissionDecided()
            // Nothing left to do on this step (e.g. allowed earlier): move on.
            if step == .microphone, status.microphone { advance(after: .microphone) }
            if step == .notifications, notificationsDecided { advance(after: .notifications) }
        }
    }

    /// Goes to the first step after `step` that still has something to do, or finishes.
    private func advance(after step: Step) {
        if let next = nextStep(after: step) { self.step = next } else { finish() }
    }

    private func nextStep(after step: Step) -> Step? {
        Step.allCases.first { candidate in
            guard candidate.rawValue > step.rawValue else { return false }
            switch candidate {
            case .welcome: return false
            case .microphone: return !status.microphone
            case .notifications: return !notificationsDecided
            case .keyboard: return !status.keyboardAdded
            }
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
            Text("The Hush keyboard records only while you dictate.")
                .foregroundStyle(.secondary)
            if status.microphone {
                Done(text: "Microphone allowed")
            } else if micDenied {
                Label("Microphone access is off. Turn on **Microphone** for Hush in Settings.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

        case .notifications:
            StepHeader(icon: "bell.badge.fill", title: "Get a heads-up")
            Text("The keyboard needs Hush running in the background to dictate. If Hush gets closed, a notification tells you, and tapping it turns dictation back on.")
                .foregroundStyle(.secondary)
            Text("That's the only notification Hush sends.")
                .foregroundStyle(.secondary)

        case .keyboard:
            StepHeader(icon: "keyboard", title: "Add the Hush keyboard")
            VStack(alignment: .leading, spacing: 10) {
                Numbered(1, "Tap **Open Settings** below.")
                Numbered(2, "Tap **Keyboards**, then turn on **Hush**.")
                Numbered(3, "Turn on **Allow Full Access**. Hush's keyboard needs it to talk to the app; it doesn't send what you type anywhere.")
                Numbered(4, "Come back here. iOS restarts Hush when Full Access changes, so it may close or reopen; that's normal, and the guide picks up where you left off.")
            }
            Check(done: status.keyboardAdded, text: "Hush keyboard added")
                .padding(.top, 4)
            // iOS doesn't tell apps whether Full Access is on (only the keyboard knows), so it isn't a check.
            Text("If the Hush keyboard shows a lock instead of the mic, Full Access is still off.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if status.keyboardAdded {
                Text("That's it. Tap **Done**, then try the keyboard in the **Try it** field on the Home tab once the speech model is ready.")
                    .font(.subheadline)
            }
        }
    }

    // MARK: - Buttons

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .welcome:
            bigButton("Get started") { advance(after: .welcome) }
        case .microphone:
            if status.microphone {
                bigButton("Continue") { advance(after: .microphone) }
            } else if micDenied {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            } else {
                bigButton("Allow microphone") {
                    Task {
                        _ = await Permissions.requestMicrophone()
                        refresh() // moves on once allowed
                    }
                }
            }
        case .notifications:
            bigButton("Allow notifications") {
                Task {
                    await KeyboardSession.requestNotificationPermission()
                    notificationsDecided = await KeyboardSession.notificationPermissionDecided()
                    advance(after: .notifications)
                }
            }
        case .keyboard:
            if status.keyboardAdded {
                bigButton("Done") { finish() }
            } else {
                bigButton("Open Settings") { openURL(KeyboardSetup.settingsURL) }
            }
        }
    }

    private var secondaryButton: AnyView? {
        switch step {
        case .keyboard where !status.keyboardAdded:
            AnyView(Button("I'll do this later") { finish() })
        case .keyboard:
            AnyView(Button("Open Settings again") { openURL(KeyboardSetup.settingsURL) })
        case .notifications:
            AnyView(Button("Not now") { advance(after: .notifications) })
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
