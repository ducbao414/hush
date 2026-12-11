import SwiftData
import SwiftUI

/// The menu bar menu: status, start/stop, recent dictations to copy, Settings, Quit.
struct MenuContent: View {
    @Environment(MacDictation.self) private var mac
    @Environment(MacSettings.self) private var macSettings
    @Environment(ParakeetEngine.self) private var parakeet
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \DictationEntry.createdAt, order: .reverse) private var history: [DictationEntry]

    var body: some View {
        Text(status)

        switch mac.state {
        case .idle:
            Button("Start Dictation") { mac.start() }
                .disabled(!parakeet.isReady)
        case .recording:
            Button("Stop Dictation") { mac.stop() }
            Button("Cancel Dictation") { mac.cancel() }
        case .transcribing, .cleaning:
            Button("Transcribing…") {}.disabled(true)
        }

        if !history.isEmpty {
            Divider()
            Section("Recent (click to copy)") {
                ForEach(history.prefix(5)) { entry in
                    Button(Self.title(for: entry.bestText)) { TextInserter.copy(entry.bestText) }
                }
            }
        }

        Divider()
        if !SetupView.isComplete || !mac.isListeningForKey || !InputAccess.canPost {
            Button("Finish Setup…") { show { openWindow(id: SetupView.windowID) } }
        }
        Button("Settings…") { show { openSettings() } }
            .keyboardShortcut(",")
        Button("Quit Hush") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        if let reason = mac.dictation.notReadyReason { return reason }
        if !mac.isListeningForKey { return "Allow Input Monitoring to dictate with \(macSettings.triggerKey.shortName)" }
        return "Ready: double-tap \(macSettings.triggerKey.shortName) to dictate"
    }

    /// A menu bar app's windows open behind other apps unless it activates first.
    private func show(_ open: () -> Void) {
        NSApp.activate()
        open()
    }

    private static func title(for text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }
}
