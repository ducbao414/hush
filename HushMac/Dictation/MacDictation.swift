import AppKit
import SwiftData

/// Dictation on the Mac: double-tap the trigger key to start, tap it to stop (Esc cancels); the text is
/// pasted where you were typing. Owns the key monitor, the recorder and the floating pill, and runs the
/// shared pipeline (`DictationController`).
@MainActor @Observable
final class MacDictation {
    enum State: Equatable {
        case idle
        case recording
        case transcribing
        case cleaning
    }

    private(set) var state: State = .idle
    /// Mic level while recording, 0…1.
    private(set) var level: Float = 0
    /// A short notice in the pill ("Didn't catch anything", errors), shown for a few seconds.
    private(set) var notice: String?
    /// Accessibility is granted and the trigger key is being watched.
    private(set) var isListeningForKey = false

    let dictation: DictationController
    let settings: MacSettings
    @ObservationIgnored private let recorder = MicRecorder()
    @ObservationIgnored private var monitor: TriggerMonitor?
    @ObservationIgnored private lazy var pill = PillPanel(dictation: self)
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var stoppedAt: Date?
    @ObservationIgnored private var accessibilityPoll: Task<Void, Never>?

    init(dictation: DictationController, settings: MacSettings) {
        self.dictation = dictation
        self.settings = settings
        dictation.onPhaseChange = { [weak self] in self?.syncPhase() }
        dictation.onFinish = { [weak self] outcome in self?.finished(outcome) }
        Self.current = self
    }

    // MARK: - Trigger key

    /// Starts watching the trigger key, now or as soon as Accessibility is granted.
    func startListening() {
        if monitor == nil {
            monitor = TriggerMonitor(triggerKey: settings.triggerKey) { event in
                MainActor.assumeIsolated { MacDictation.current?.handle(event) }
            }
        }
        guard !isListeningForKey else { return }
        if AccessibilityAccess.isTrusted, monitor?.start() == true {
            isListeningForKey = true
            return
        }
        // Granting it in System Settings doesn't notify the app; check every second until then.
        guard accessibilityPoll == nil else { return }
        accessibilityPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if AccessibilityAccess.isTrusted, self.monitor?.start() == true {
                    self.isListeningForKey = true
                    self.accessibilityPoll = nil
                    return
                }
            }
        }
    }

    func triggerKeyChanged() {
        monitor?.setTriggerKey(settings.triggerKey)
    }

    /// For the key monitor's and recorder's callbacks, which can't capture `self`.
    private static weak var current: MacDictation?

    private func handle(_ event: TriggerMonitor.Event) {
        switch (event, state) {
        case (.doubleTap, .idle):
            // The second tap of a "double tap to stop" mustn't start a new recording right away.
            if let stoppedAt, Date.now.timeIntervalSince(stoppedAt) < 1 { return }
            start()
        case (.tap, .recording):
            stop()
        case (.escape, .recording):
            cancel()
        default:
            break
        }
    }

    // MARK: - Recording

    /// Also used by the menu's Start Dictation.
    func start() {
        guard state == .idle else { return }
        if let reason = dictation.notReadyReason { return show(reason) }
        guard !Permissions.microphoneDenied else {
            return show("Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone.")
        }
        do {
            try recorder.start { level in
                Task { @MainActor in MacDictation.current?.level = level }
            }
        } catch {
            return show("Couldn't start the microphone: \(error.localizedDescription)")
        }
        noticeTask?.cancel()
        notice = nil
        state = .recording
        monitor?.setSwallowsEscape(true)
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Dictating")
        if settings.playSounds { NSSound(named: "Tink")?.play() }
        pill.show()
    }

    func stop() {
        guard state == .recording else { return }
        let audio = recorder.stop()
        monitor?.setSwallowsEscape(false)
        stoppedAt = .now
        level = 0
        if settings.playSounds { NSSound(named: "Pop")?.play() }
        state = .transcribing
        dictation.transcribe(audio)
    }

    func cancel() {
        guard state == .recording else { return }
        _ = recorder.stop()
        monitor?.setSwallowsEscape(false)
        stoppedAt = .now
        level = 0
        state = .idle
        endActivity()
        pill.hide()
    }

    // MARK: - Results

    private func syncPhase() {
        switch dictation.phase {
        case .transcribing: if state != .idle { state = .transcribing }
        case .cleaning: if state != .idle { state = .cleaning }
        case .idle: break
        }
    }

    private func finished(_ outcome: DictationController.Outcome) {
        state = .idle
        endActivity()
        if let text = outcome.text, !text.isEmpty {
            if AccessibilityAccess.isTrusted {
                TextInserter.insert(text)
            } else {
                TextInserter.copy(text)
                return show("Copied. Allow Accessibility for Hush to paste automatically.")
            }
        }
        if let message = outcome.message {
            show(message)
        } else {
            pill.hide()
        }
    }

    private func show(_ message: String) {
        notice = message
        pill.show()
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.notice = nil
            if self.state == .idle { self.pill.hide() }
        }
    }

    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
