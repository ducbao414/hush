import Foundation
import UIKit
import UserNotifications

/// Keeps Hush's mic open in the background so the Hush keyboard can dictate into any app.
///
/// Starts when Hush opens (if set up) or when the keyboard opens `hush://session` (then it records
/// right away). While on, the keyboard sends start/stop/cancel through `KeyboardBridge`; results go back
/// through the App Group and the keyboard inserts them. Ends after `settings.keyboardSessionMinutes`
/// without use, from Hush, or when the system takes the mic away.
@MainActor @Observable
final class KeyboardSession {
    /// For callbacks that can't capture `self` (Darwin notifications, termination).
    private(set) static weak var current: KeyboardSession?

    private(set) var isActive = false
    private(set) var endsAt: Date?
    /// The last start failure (e.g. mic denied), for the Home screen.
    private(set) var lastError: String?

    let dictation: DictationController
    private let settings: AppSettings
    @ObservationIgnored private var commandObservers: [DarwinObserver] = []
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    /// True while a dictation the keyboard started is in flight; only those results go to the keyboard.
    @ObservationIgnored private var awaitingResult = false
    @ObservationIgnored private var lastMessage: (text: String, at: Date)?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    init(dictation: DictationController, settings: AppSettings) {
        self.dictation = dictation
        self.settings = settings
        Self.current = self
        dictation.onPhaseChange = { [weak self] in self?.publish() }
        dictation.onFinish = { [weak self] outcome in self?.finished(outcome) }
        dictation.recorder.onStandbyEnded = { [weak self] in self?.end() }
        // A previous run may have been killed mid-session: clear its state.
        KeyboardBridge.writeState(.init())
        // Swiping Hush away during a session kills the keyboard's mic; leave a note explaining it.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if KeyboardSession.current?.isActive == true { Self.scheduleClosedNotice() }
            }
        }
    }

    // MARK: - Lifecycle

    /// Turns the session on (mic open), then optionally starts recording.
    func start(recordNow: Bool) async {
        if !isActive {
            guard await Permissions.requestMicrophone() else {
                lastError = "Hush needs microphone access for the keyboard to work."
                return
            }
            do {
                try dictation.recorder.startStandby()
            } catch {
                lastError = "Couldn't turn on the microphone: \(error.localizedDescription)"
                return
            }
            lastError = nil
            isActive = true
            commandObservers = KeyboardBridge.Command.allCases.map { command in
                DarwinObserver(command.notificationName) {
                    Task { @MainActor in KeyboardSession.current?.handle(command) }
                }
            }
            heartbeatTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    self.tick()
                    try? await Task.sleep(for: .seconds(KeyboardBridge.heartbeatInterval))
                }
            }
            extend()
        }
        if recordNow { handle(.start) }
        publish()
    }

    func end() {
        guard isActive else { return }
        isActive = false
        endsAt = nil
        awaitingResult = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        commandObservers = []
        // A dictation in progress still finishes and lands in History.
        dictation.recorder.stopStandby()
        publish()
    }

    private func extend() {
        let minutes = settings.keyboardSessionMinutes
        endsAt = minutes > 0 ? .now.addingTimeInterval(TimeInterval(minutes * 60)) : nil
    }

    private func tick() {
        guard isActive else { return }
        if dictation.phase == .idle, let endsAt, endsAt <= .now {
            end()
        } else {
            publish()
        }
    }

    // MARK: - Keyboard → app

    private func handle(_ command: KeyboardBridge.Command) {
        guard isActive else { return }
        extend()
        switch command {
        case .start:
            guard dictation.phase == .idle else { return publish() }
            awaitingResult = true
            lastMessage = nil
            dictation.start()
        case .stop:
            dictation.stop()
        case .cancel:
            awaitingResult = false
            dictation.cancel()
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
        extend()
        publish()
    }

    // MARK: - App → keyboard

    private var bridgePhase: KeyboardBridge.Phase {
        switch dictation.phase {
        case .idle: .idle
        case .starting, .recording: .listening
        case .transcribing: .transcribing
        case .cleaning: .cleaning
        }
    }

    private func publish() {
        var state = KeyboardBridge.AppState()
        if isActive {
            state.phase = bridgePhase
            state.heartbeat = .now
            state.sessionEndsAt = endsAt
            state.notReadyReason = dictation.notReadyReason
            state.message = lastMessage?.text
            state.messageAt = lastMessage?.at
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

    /// Called during termination: iOS delivers it a moment later, after Hush is gone. Tapping it opens
    /// Hush, which starts a new session.
    private static func scheduleClosedNotice() {
        let content = UNMutableNotificationContent()
        content.title = "Hush keyboard paused"
        content.body = "Hush was closed, so the keyboard can't use the mic. Tap to turn it back on. Leave Hush open in the background to keep dictating."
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
