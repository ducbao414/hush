import Foundation
import UIKit
import UserNotifications

/// Keeps Hush running in the background so the Hush keyboard can dictate into any app.
///
/// The keyboard records the audio itself (`WebMic`) and asks Hush to transcribe it; Hush only has to
/// be alive, which it does by playing silence (`BackgroundAudio`), so no mic is held and there's no
/// orange dot while idle. Starts when Hush opens (if set) or when the keyboard opens `hush://session`,
/// and lasts until it's turned off, Hush is closed, or iOS stops Hush's audio.
@MainActor @Observable
final class KeyboardSession {
    /// For callbacks that can't capture `self` (Darwin notifications, termination).
    private(set) static weak var current: KeyboardSession?

    private(set) var isActive = false
    /// The last start failure, for the Home screen.
    private(set) var lastError: String?

    let dictation: DictationController
    @ObservationIgnored private let audio: BackgroundAudio
    @ObservationIgnored private let predictions: PredictionService
    @ObservationIgnored private var transcribeObserver: DarwinObserver?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    /// True while a recording the keyboard sent is being processed; only those results go back.
    @ObservationIgnored private var awaitingResult = false
    @ObservationIgnored private var lastMessage: (text: String, at: Date)?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    init(dictation: DictationController, audio: BackgroundAudio, predictions: PredictionService) {
        self.dictation = dictation
        self.audio = audio
        self.predictions = predictions
        Self.current = self
        dictation.onPhaseChange = { [weak self] in self?.publish() }
        dictation.onFinish = { [weak self] outcome in self?.finished(outcome) }
        // A previous run may have been killed mid-session: clear its state.
        KeyboardBridge.writeState(.init())
        // Swiping Hush away during a session stops the keyboard's dictation; leave a note explaining it.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if KeyboardSession.current?.isActive == true { Self.scheduleClosedNotice() }
            }
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !isActive else { return publish() }
        do {
            try audio.holdForKeyboard()
        } catch {
            lastError = "Couldn't keep Hush running in the background: \(error.localizedDescription)"
            return
        }
        lastError = nil
        isActive = true
        transcribeObserver = DarwinObserver(KeyboardBridge.transcribeNotification) {
            Task { @MainActor in KeyboardSession.current?.transcribeCapture() }
        }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.publish()
                try? await Task.sleep(for: .seconds(KeyboardBridge.heartbeatInterval))
            }
        }
        publish()
    }

    func end() {
        guard isActive else { return }
        isActive = false
        awaitingResult = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        transcribeObserver = nil
        audio.releaseForKeyboard()
        publish()
    }

    // MARK: - Keyboard → app

    /// The keyboard saved a recording to the App Group: transcribe it.
    private func transcribeCapture() {
        guard isActive, dictation.phase == .idle, let url = KeyboardBridge.captureURL else { return publish() }
        awaitingResult = true
        lastMessage = nil
        do {
            let audio = try AudioFileLoader.load(url)
            try? FileManager.default.removeItem(at: url)
            dictation.transcribe(audio)
        } catch {
            awaitingResult = false
            lastMessage = ("Couldn't read the keyboard's recording: \(error.localizedDescription)", .now)
        }
        publish()
    }

    private func finished(_ outcome: DictationController.Outcome) {
        guard isActive, awaitingResult else { return }
        awaitingResult = false
        if let text = outcome.text, !text.isEmpty {
            KeyboardBridge.writeResult(.init(text: text))
        }
        if let message = outcome.message { lastMessage = (message, .now) }
        publish()
    }

    // MARK: - App → keyboard

    private var bridgePhase: KeyboardBridge.Phase {
        switch dictation.phase {
        case .idle: .idle
        case .transcribing: .transcribing
        case .cleaning: .cleaning
        }
    }

    private func publish() {
        var state = KeyboardBridge.AppState()
        if isActive {
            state.phase = bridgePhase
            state.heartbeat = .now
            state.notReadyReason = dictation.notReadyReason
            state.message = lastMessage?.text
            state.messageAt = lastMessage?.at
            state.canPredict = predictions.isReady
        }
        KeyboardBridge.writeState(state)
        KeyboardBridge.post(KeyboardBridge.stateNotification)
    }

    // MARK: - "Hush was closed" notice

    private static let closedNoticeID = "keyboard-session-closed"

    /// Asked in the setup guide, right after the microphone.
    static func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// The user has answered the notification prompt, so iOS won't show it again.
    static func notificationPermissionDecided() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus != .notDetermined
    }

    /// Called during termination: iOS delivers it a moment later, after Hush is gone. Tapping it opens
    /// Hush, which starts a new session.
    private static func scheduleClosedNotice() {
        let content = UNMutableNotificationContent()
        content.title = "Hush keyboard paused"
        content.body = "Hush was closed, so the keyboard can't dictate. Tap to turn it back on. Leave Hush open in the background to keep dictating."
        let request = UNNotificationRequest(
            identifier: closedNoticeID, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        // The process ends right after this returns; wait briefly so the request is actually registered.
        let done = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(request) { _ in done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    /// Clears a stale notice once Hush is running again.
    static func clearClosedNotice() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [closedNoticeID])
        center.removePendingNotificationRequests(withIdentifiers: [closedNoticeID])
    }
}
