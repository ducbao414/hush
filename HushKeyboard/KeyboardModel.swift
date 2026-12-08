import UIKit

/// The keyboard's view of the world: what Hush is doing, plus the keyboard's own transient state
/// (a command waiting for Hush to react, the last insertion for Undo, local notices).
@MainActor @Observable
final class KeyboardModel {
    /// Everything the UI can be showing, in priority order.
    enum DisplayState: Equatable {
        /// No Full Access: can't reach the App Group, so can't talk to Hush.
        case needsFullAccess
        /// Hush isn't running a session; tapping the mic opens Hush.
        case noSession
        /// Hush is running but can't dictate yet (model downloading, etc.).
        case notReady(String)
        case ready
        /// A start/stop was sent and Hush hasn't reflected it yet.
        case waiting
        case listening
        case transcribing
        case cleaning
    }

    @ObservationIgnored private(set) weak var controller: UIInputViewController?

    private(set) var appState = KeyboardBridge.AppState()
    private(set) var now = Date()
    private(set) var hasFullAccess = true
    private(set) var needsGlobe = true
    private(set) var returnKeyTitle = "return"
    /// A notice from the keyboard itself (e.g. Hush didn't respond); shown for a few seconds.
    private(set) var localMessage: (text: String, at: Date)?
    /// The last inserted dictation, for Undo, while the text before the cursor still ends with it.
    private(set) var lastInsertion: String?

    /// A command sent to Hush that hasn't shown up in its state yet.
    private var pending: (command: KeyboardBridge.Command, at: Date)?
    @ObservationIgnored private var observer: DarwinObserver?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(controller: UIInputViewController) {
        self.controller = controller
    }

    // MARK: - Lifecycle

    func activate() {
        refreshTraits()
        if hasFullAccess { KeyboardBridge.markKeyboardSeenWithFullAccess() }
        observer = DarwinObserver(KeyboardBridge.stateNotification) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        // Also poll: a stale heartbeat (Hush killed) or an expired notice posts nothing.
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.reload()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// The keyboard went away. A dictation in progress keeps going in Hush; its result is inserted if
    /// the keyboard comes back within two minutes (Wispr Flow behaves the same way).
    func deactivate() {
        observer = nil
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refreshTraits() {
        guard let controller else { return }
        hasFullAccess = controller.hasFullAccess
        needsGlobe = controller.needsInputModeSwitchKey
        returnKeyTitle = Self.title(for: controller.textDocumentProxy.returnKeyType)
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
    }

    // MARK: - Derived state

    var sessionAlive: Bool { appState.isSessionAlive(now: now) }

    var display: DisplayState {
        guard hasFullAccess else { return .needsFullAccess }
        guard sessionAlive else { return pending?.command == .start ? .waiting : .noSession }
        if pending != nil { return .waiting }
        switch appState.phase {
        case .listening: return .listening
        case .transcribing: return .transcribing
        case .cleaning: return .cleaning
        case .idle:
            if let reason = appState.notReadyReason { return .notReady(reason) }
            return .ready
        }
    }

    /// One line above the mic.
    var statusText: String {
        if let local = localMessage, now.timeIntervalSince(local.at) < 5 { return local.text }
        switch display {
        case .needsFullAccess: return "Allow Full Access so the keyboard can reach Hush."
        case .noSession: return "Tap the mic to start. Hush opens briefly; tap ◀ to come back."
        case .notReady(let reason): return reason
        case .waiting: return pending?.command == .stop ? "Finishing…" : "Starting…"
        case .listening: return "Listening…"
        case .transcribing: return "Transcribing…"
        case .cleaning: return "Cleaning up…"
        case .ready:
            if let message = appState.recentMessage(now: now) { return message }
            return "Tap the mic and speak."
        }
    }

    // MARK: - Actions

    func micTapped() {
        haptic(.medium)
        localMessage = nil
        switch display {
        case .needsFullAccess:
            open(KeyboardBridge.setupURL)
        case .noSession:
            pending = (.start, .now)
            if !open(KeyboardBridge.sessionURL) {
                pending = nil
                localMessage = ("Couldn't open Hush. Open it yourself, then come back.", .now)
            }
        case .ready:
            send(.start)
        case .listening:
            send(.stop)
        case .notReady, .waiting, .transcribing, .cleaning:
            break
        }
    }

    func cancelTapped() {
        haptic(.light)
        send(.cancel)
        pending = nil
    }

    func undoTapped() {
        guard let inserted = lastInsertion, let proxy = controller?.textDocumentProxy,
              proxy.documentContextBeforeInput?.hasSuffix(inserted) == true else { return }
        for _ in inserted { proxy.deleteBackward() }
        lastInsertion = nil
        haptic(.light)
    }

    func insert(_ text: String) {
        controller?.textDocumentProxy.insertText(text)
        lastInsertion = nil
    }

    func deleteBackward() {
        controller?.textDocumentProxy.deleteBackward()
        lastInsertion = nil
    }

    // MARK: - Talking to Hush

    private func send(_ command: KeyboardBridge.Command) {
        if command != .cancel { pending = (command, .now) }
        KeyboardBridge.post(command.notificationName)
    }

    /// Clears `pending` once Hush's state reflects it, or gives up after a few seconds.
    private func resolvePending() {
        guard let pending else { return }
        let reflected = switch pending.command {
        case .start: appState.phase != .idle || appState.recentMessage(now: now) != nil
        case .stop: appState.phase != .listening
        case .cancel: true
        }
        // Opening Hush (cold launch, model load) can take a while; a running session answers at once.
        let timeout: TimeInterval = sessionAlive ? 3 : 15
        if reflected && sessionAlive {
            self.pending = nil
        } else if now.timeIntervalSince(pending.at) > timeout {
            self.pending = nil
            localMessage = ("Hush didn't respond. Open Hush and try again.", now)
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
        lastInsertion = text
        haptic(.success)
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

    private static func title(for type: UIReturnKeyType?) -> String {
        switch type {
        case .go: "go"
        case .google, .yahoo, .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        case .emergencyCall: "call"
        default: "return"
        }
    }
}
