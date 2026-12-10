import UIKit

/// The dictation side of the keyboard: the keyboard records (`WebMic`), Hush transcribes. Tracks what
/// Hush is doing plus the keyboard's own transient state (a request waiting for Hush, the last insertion
/// for Undo, local notices). Typing lives in `TypingEngine`.
@MainActor @Observable
final class KeyboardModel {
    /// Everything the dictation UI can be showing, in priority order.
    enum DisplayState: Equatable {
        /// No Full Access: can't reach the App Group, so can't talk to Hush.
        case needsFullAccess
        /// Hush isn't running a session; tapping the mic opens Hush.
        case noSession
        /// Hush is running but can't transcribe yet (model downloading, etc.).
        case notReady(String)
        case ready
        /// The mic is starting or stopping, or Hush hasn't picked up a request yet.
        case waiting
        case listening
        case transcribing
        case cleaning
    }

    private enum Request { case wake, transcribe }

    @ObservationIgnored private(set) weak var controller: UIInputViewController?

    private(set) var appState = KeyboardBridge.AppState()
    private(set) var now = Date()
    private(set) var hasFullAccess = true
    private(set) var micState: WebMic.State = .idle
    /// A notice from the keyboard itself (e.g. Hush didn't respond); shown for a few seconds.
    private(set) var localMessage: (text: String, at: Date)?
    /// The last inserted dictation, for Undo, while the text before the cursor still ends with it.
    private(set) var lastInsertion: String?

    /// Waiting on Hush: to start up (after the mic opened it), or to pick up a recording.
    private var pending: (request: Request, at: Date)?
    @ObservationIgnored private var observer: DarwinObserver?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// Called after a dictation result is inserted (or undone).
    @ObservationIgnored var onInserted: (() -> Void)?
    /// Predictions from Hush arrived: (words, the text they're for).
    @ObservationIgnored var onPredictions: (([String], String) -> Void)?
    @ObservationIgnored private var predictionObserver: DarwinObserver?
    /// The latest text the typing engine wants predictions for, and the request sent for it.
    @ObservationIgnored private var predictionText: String?
    @ObservationIgnored private var sentPrediction: KeyboardBridge.PredictionRequest?

    @ObservationIgnored private lazy var mic: WebMic = {
        let mic = WebMic()
        mic.onChange = { [weak self, weak mic] in self?.micState = mic?.state ?? .idle }
        return mic
    }()

    init(controller: UIInputViewController) {
        self.controller = controller
    }

    // MARK: - Lifecycle

    func activate() {
        refreshTraits()
        if hasFullAccess {
            // A fresh web view each time the keyboard appears (a kept one can come back with a dead mic),
            // loaded early since starting its process takes a moment.
            if let view = controller?.view { mic.prepare(in: view) }
        }
        observer = DarwinObserver(KeyboardBridge.stateNotification) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        predictionObserver = DarwinObserver(KeyboardBridge.predictionResultNotification) { [weak self] in
            Task { @MainActor in self?.receivePredictions() }
        }
        // Also poll: a stale heartbeat (Hush killed) or an expired notice posts nothing.
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.reload()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// The keyboard went away. A recording in progress is lost (the web view can't record without the
    /// keyboard); one already sent finishes in Hush, and its text is inserted if the keyboard comes back
    /// within two minutes.
    func deactivate() {
        mic.tearDown()
        observer = nil
        predictionObserver = nil
        sentPrediction = nil
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refreshTraits() {
        guard let controller else { return }
        hasFullAccess = controller.hasFullAccess
        // Undo only makes sense while the cursor is right after the inserted text.
        if let inserted = lastInsertion, controller.textDocumentProxy.documentContextBeforeInput?.hasSuffix(inserted) != true {
            lastInsertion = nil
        }
    }

    private func reload() {
        now = .now
        guard hasFullAccess else { return }
        appState = KeyboardBridge.readState()
        resolvePending()
        insertResultIfReady()
        sendPredictionRequestIfNeeded() // Hush may have just become able to predict
    }

    // MARK: - Predictions

    /// Hush predicts while it's running with its model loaded; otherwise the bar shows only the
    /// spell checker's suggestions.
    var canPredict: Bool { hasFullAccess && sessionAlive && appState.canPredict }

    func requestPredictions(for text: String) {
        predictionText = text
        sendPredictionRequestIfNeeded()
    }

    private func sendPredictionRequestIfNeeded() {
        guard canPredict, let text = predictionText, sentPrediction?.text != text else { return }
        // Increasing IDs, also across keyboard launches, so Hush never skips a new request as old.
        let id = max((sentPrediction?.id ?? 0) + 1, Int(Date().timeIntervalSince1970 * 1000))
        let request = KeyboardBridge.PredictionRequest(id: id, text: text)
        sentPrediction = request
        KeyboardBridge.writePredictionRequest(request)
        KeyboardBridge.post(KeyboardBridge.predictionRequestNotification)
    }

    private func receivePredictions() {
        guard let result = KeyboardBridge.readPredictionResult(), result.id == sentPrediction?.id else { return }
        onPredictions?(result.words, result.text)
    }

    // MARK: - Derived state

    var sessionAlive: Bool { appState.isSessionAlive(now: now) }

    var display: DisplayState {
        guard hasFullAccess else { return .needsFullAccess }
        switch micState {
        case .starting, .finishing: return .waiting
        case .recording: return .listening
        case .idle: break
        }
        guard sessionAlive else { return pending?.request == .wake ? .waiting : .noSession }
        if pending != nil { return .waiting }
        switch appState.phase {
        case .transcribing: return .transcribing
        case .cleaning: return .cleaning
        case .idle:
            if let reason = appState.notReadyReason { return .notReady(reason) }
            return .ready
        }
    }

    /// A dictation is starting, running or being processed: the dictation panel replaces the keys.
    var isDictating: Bool {
        switch display {
        case .waiting, .listening, .transcribing, .cleaning: true
        default: false
        }
    }

    /// The line in the dictation panel.
    var dictationStatus: String {
        if let local = localMessage, now.timeIntervalSince(local.at) < 5 { return local.text }
        switch display {
        case .waiting:
            if micState == .finishing || pending?.request == .transcribe { return "Finishing…" }
            return pending?.request == .wake ? "Waiting for Hush…" : "Starting…"
        case .listening: return "Listening… tap Done when you're finished."
        case .transcribing: return "Transcribing…"
        case .cleaning: return "Cleaning up…"
        default: return ""
        }
    }

    /// A short notice for the suggestion bar (errors, "Didn't catch anything", processing details).
    var banner: String? {
        if let local = localMessage, now.timeIntervalSince(local.at) < 5 { return local.text }
        return appState.recentMessage(now: now)
    }

    // MARK: - Actions

    func micTapped() {
        haptic(.medium)
        localMessage = nil
        switch display {
        case .needsFullAccess:
            // Without Full Access iOS doesn't let the keyboard open apps, so say where the switch is.
            localMessage = ("Go to Settings › Apps › Hush › Keyboards and turn on Allow Full Access.", .now)
        case .noSession:
            // Hush must be running to transcribe; open it, and start listening once it's up.
            pending = (.wake, .now)
            if !open(KeyboardBridge.sessionURL) {
                pending = nil
                localMessage = ("Couldn't open Hush. Open it yourself, then come back.", .now)
            }
        case .ready:
            startRecording()
        case .listening:
            finishRecording()
        case .notReady(let reason):
            localMessage = (reason, .now)
        case .waiting, .transcribing, .cleaning:
            break
        }
    }

    func cancelTapped() {
        haptic(.light)
        mic.cancel()
        pending = nil
    }

    func undoTapped() {
        guard let inserted = lastInsertion, let proxy = controller?.textDocumentProxy,
              proxy.documentContextBeforeInput?.hasSuffix(inserted) == true else { return }
        for _ in inserted { proxy.deleteBackward() }
        lastInsertion = nil
        haptic(.light)
        onInserted?()
    }

    // MARK: - Recording

    private func startRecording() {
        guard let view = controller?.view else { return }
        mic.prepare(in: view)
        mic.start { [weak self] message in
            self?.localMessage = (Self.describe(micError: message), .now)
        }
    }

    private func finishRecording() {
        Task {
            switch await mic.stop() {
            case .success(let data):
                guard let url = KeyboardBridge.captureURL else {
                    localMessage = ("Can't reach Hush's shared folder.", .now)
                    return
                }
                do {
                    try data.write(to: url, options: .atomic)
                    pending = (.transcribe, .now)
                    KeyboardBridge.post(KeyboardBridge.transcribeNotification)
                } catch {
                    localMessage = ("Couldn't save the recording: \(error.localizedDescription)", .now)
                }
            case .failure(let error):
                if error.message != WebMic.canceled { localMessage = (Self.describe(micError: error.message), .now) }
            }
        }
    }

    private static func describe(micError message: String) -> String {
        message.hasPrefix("NotAllowedError")
            ? "Microphone access is off. Turn on Microphone for Hush in Settings."
            : "The keyboard's mic failed: \(message)"
    }

    // MARK: - Talking to Hush

    /// Clears `pending` once Hush has reacted, or gives up after a while.
    private func resolvePending() {
        guard let pending else { return }
        switch pending.request {
        case .wake:
            // Hush is up: start listening right away, so the trip to Hush costs one tap.
            if sessionAlive {
                self.pending = nil
                startRecording()
            } else if now.timeIntervalSince(pending.at) > 30 {
                self.pending = nil
            }
        case .transcribe:
            if appState.phase != .idle || appState.recentMessage(now: now) != nil {
                self.pending = nil
            } else if now.timeIntervalSince(pending.at) > (sessionAlive ? 4 : 1) {
                self.pending = nil
                localMessage = ("Hush didn't respond. Open Hush and try again.", now)
            }
        }
    }

    private func insertResultIfReady() {
        guard var result = KeyboardBridge.readResult(), result.isDeliverable(now: now),
              let proxy = controller?.textDocumentProxy else { return }
        // Mark it first so another keyboard instance can't insert it twice.
        result.consumed = true
        KeyboardBridge.writeResult(result)
        var text = result.text
        if let last = proxy.documentContextBeforeInput?.last, !last.isWhitespace {
            text = " " + text
        }
        proxy.insertText(text)
        pending = nil // a fast result can land before its request is seen as picked up
        lastInsertion = text
        haptic(.success)
        onInserted?()
    }

    /// Keyboards can't call `UIApplication.open` directly (it's unavailable to extensions), so find
    /// the application object in the responder chain and send it the message at runtime.
    @discardableResult
    private func open(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = controller
        while let current = responder {
            if current.responds(to: selector), current.isKind(of: UIApplication.self) {
                typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let open = unsafeBitCast(current.method(for: selector), to: OpenURL.self)
                open(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    // MARK: - Helpers

    private enum Haptic { case light, medium, success }

    private func haptic(_ kind: Haptic) {
        guard hasFullAccess else { return } // keyboards get haptics only with Full Access
        switch kind {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
