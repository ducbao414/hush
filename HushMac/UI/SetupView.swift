import SwiftUI

/// First run: microphone → Input Monitoring → Accessibility → speech model → try it. Each step ticks itself off.
struct SetupView: View {
    static let windowID = "setup"

    /// The permissions that have no live signal of their own are in place (the menu also checks that the
    /// trigger key is being watched; the model downloads by itself).
    @MainActor static var isComplete: Bool { Permissions.microphoneGranted && InputAccess.canPost }

    @Environment(AppSettings.self) private var settings
    @Environment(MacSettings.self) private var macSettings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(MacDictation.self) private var mac
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var microphone = Permissions.microphoneGranted
    @State private var accessibility = InputAccess.canPost
    @State private var tryText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to Hush").font(.title.bold())
                Text("Dictate into any app: double-tap \(macSettings.triggerKey.shortName), speak, then tap it again. Speech recognition runs on this Mac.")
                    .foregroundStyle(.secondary)
            }

            step(1, "Allow the microphone", done: microphone) {
                Button(Permissions.microphoneDenied ? "Open Settings" : "Allow") {
                    if Permissions.microphoneDenied {
                        InputAccess.openMicrophoneSettings()
                    } else {
                        Task { microphone = await Permissions.requestMicrophone() }
                    }
                }
            }

            step(2, "Allow Input Monitoring", detail: "So Hush notices when you double-tap \(macSettings.triggerKey.shortName), whatever app you're in. Hush doesn't record what you type. Turn on Hush in the list.", done: mac.isListeningForKey) {
                Button("Open Settings") {
                    InputAccess.requestListen()
                    InputAccess.openInputMonitoringSettings()
                }
            }

            step(3, "Allow Accessibility", detail: "So Hush can paste the text where you're typing. Turn on Hush in the list.", done: accessibility) {
                Button("Open Settings") {
                    InputAccess.requestPost()
                    InputAccess.openAccessibilitySettings()
                }
            }

            step(4, "Speech model", detail: modelDetail, done: parakeet.isReady) {
                if case .failed = parakeet.status {
                    Button("Retry") { Task { await parakeet.prepare() } }
                }
            }
            if case .downloading(let progress) = parakeet.status {
                ProgressView(value: progress).padding(.leading, 34)
            }

            step(5, "Try it", detail: "Click below, double-tap \(macSettings.triggerKey.shortName), say something, then tap \(macSettings.triggerKey.shortName) again.", done: !tryText.isEmpty) {
                EmptyView()
            }
            TextEditor(text: $tryText)
                .font(.body)
                .frame(height: 70)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                .padding(.leading, 34)
                .disabled(!(microphone && mac.isListeningForKey && accessibility && parakeet.isReady))

            HStack {
                Spacer()
                Button("Done") {
                    settings.hasCompletedSetup = true
                    dismissWindow(id: Self.windowID)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .task {
            // Permissions granted in System Settings don't notify the app; check every second.
            while !Task.isCancelled {
                microphone = Permissions.microphoneGranted
                accessibility = InputAccess.canPost
                mac.startListening() // starts watching the key once Input Monitoring is allowed
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var modelDetail: String {
        switch parakeet.status {
        case .ready: "Ready."
        case .downloading(let progress): "Downloading (~0.5 GB, once)… \(progress.formatted(.percent.precision(.fractionLength(0))))"
        case .notLoaded, .loading: "Loading…"
        case .failed(let message): "Failed: \(message)"
        }
    }

    private func step<Action: View>(
        _ number: Int, _ title: String, detail: String? = nil, done: Bool, @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if !done { action() }
        }
    }
}
