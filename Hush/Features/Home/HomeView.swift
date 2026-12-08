import SwiftData
import SwiftUI

/// Hush's main screen: anything left to set up, a field to try the keyboard, and recent dictations.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(KeyboardSession.self) private var keyboard
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(\.scenePhase) private var scenePhase
    @State private var setup = SetupStatus.current()
    @State private var tryText = ""
    @Query(sort: \DictationEntry.createdAt, order: .reverse) private var history: [DictationEntry]

    var body: some View {
        NavigationStack {
            Form {
                if !setup.isComplete {
                    Section {
                        ForEach(setup.missing, id: \.self) { item in
                            Label(item, systemImage: "circle")
                                .foregroundStyle(.secondary)
                        }
                        Button("Continue setup") { settings.hasCompletedSetup = false }
                    } header: {
                        Text("Finish setting up")
                    }
                }

                if keyboard.lastError != nil || parakeet.status != .ready {
                    Section {
                        if let error = keyboard.lastError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        modelRow
                    }
                }

                Section {
                    TextField("Tap here, switch to the Hush keyboard with 🌐, and dictate.", text: $tryText, axis: .vertical)
                        .lineLimit(3...8)
                    if !tryText.isEmpty {
                        Button("Clear", role: .destructive) { tryText = "" }
                    }
                } header: {
                    Text("Try it")
                } footer: {
                    Text("Opening Hush readies the keyboard's mic. If it has turned off, tapping the mic opens Hush for a moment; tap ◀ to go back. Leave Hush in the background afterwards: swiping it away turns the mic off.")
                }

                if settings.keepHistory || !history.isEmpty {
                    Section {
                        if history.isEmpty {
                            Text("Your dictations show up here, so you can copy one again if it didn't land where you were typing.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(history.prefix(3)) { entry in
                                HistoryRow(entry: entry)
                            }
                            if history.count > 3 {
                                NavigationLink("See all \(history.count)") { HistoryView() }
                            }
                        }
                    } header: {
                        Text("Recent dictations")
                    } footer: {
                        if !history.isEmpty {
                            Text(settings.keepHistory ? "Tap to copy; touch and hold for more." : "History is off; these are from before. Clear them in Settings.")
                        }
                    }
                }
            }
            .navigationTitle("Hush")
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { setup = .current() }
            }
            .onAppear { setup = .current() }
            .task {
                // The keyboard checks in when it runs with Full Access (e.g. in the Try it field below).
                for await _ in DarwinObserver.notifications(KeyboardBridge.fullAccessNotification) {
                    setup = .current()
                }
            }
        }
    }

    @ViewBuilder
    private var modelRow: some View {
        switch parakeet.status {
        case .ready:
            EmptyView()
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading speech model… \(progress.formatted(.percent.precision(.fractionLength(0))))")
                    .font(.subheadline)
                ProgressView(value: progress)
                Text("One-time download (~0.5 GB). Keep Hush open until it finishes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .notLoaded, .loading:
            Label("Loading speech model…", systemImage: "cpu")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label("Speech model failed: \(message)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Retry") { Task { await parakeet.prepare() } }
            }
        }
    }
}

/// The setup steps the app can check.
struct SetupStatus: Equatable {
    var microphone: Bool
    var keyboardAdded: Bool
    var fullAccess: Bool

    @MainActor static func current() -> SetupStatus {
        SetupStatus(
            microphone: Permissions.microphoneGranted,
            keyboardAdded: KeyboardSetup.isKeyboardAdded,
            fullAccess: KeyboardSetup.hasFullAccess
        )
    }

    var isComplete: Bool { microphone && keyboardAdded && fullAccess }

    var missing: [String] {
        var items: [String] = []
        if !microphone { items.append("Allow microphone access") }
        if !keyboardAdded { items.append("Add the Hush keyboard") }
        if !fullAccess { items.append(keyboardAdded ? "Allow Full Access, then use the keyboard once" : "Allow Full Access") }
        return items
    }
}
