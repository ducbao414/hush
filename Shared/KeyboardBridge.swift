import Foundation

/// The contract between the Hush app and the Hush keyboard, through the shared App Group.
///
/// The keyboard records (through a web view) and saves the audio to the App Group; the app, kept alive
/// in the background by a "keyboard session", transcribes it and hands the text back. They talk through
/// shared UserDefaults (the app's state, the last result, the keyboard's check-in), a shared file, and
/// Darwin notifications, which carry no payload and only say "something changed" or "do this".
enum KeyboardBridge {
    static let appGroupID = "group.com.baonguyen.hush"
    static let keyboardBundleID = "com.baonguyen.hush.keyboard"

    /// Keyboard → app: a recording is waiting at `captureURL`; transcribe it.
    static let transcribeNotification = "com.baonguyen.hush.keyboard.transcribe"
    /// Keyboard → app: the text before the cursor changed; predict the next words (`PredictionRequest`).
    static let predictionRequestNotification = "com.baonguyen.hush.keyboard.predict"
    /// App → keyboard: predictions are ready (`PredictionResult`).
    static let predictionResultNotification = "com.baonguyen.hush.app.predictions"
    /// App → keyboard: state or result changed.
    static let stateNotification = "com.baonguyen.hush.app.state"
    /// Keyboard → app: the keyboard just ran with Full Access (so the setup checklist can tick it off live).
    static let fullAccessNotification = "com.baonguyen.hush.keyboard.fullAccess"
    /// Opened by the keyboard when Hush isn't running a session: starts one (the keyboard then records).
    static let sessionURL = URL(string: "hush://session")!
    /// Opened by the keyboard when setup is incomplete (e.g. no Full Access).
    static let setupURL = URL(string: "hush://setup")!

    /// The app refreshes `heartbeat` this often while a session is on.
    static let heartbeatInterval: TimeInterval = 2
    /// The keyboard treats the session as gone once the heartbeat is older than this (app killed, etc.).
    static let heartbeatTimeout: TimeInterval = 6
    /// Results older than this aren't inserted, so a late result never lands in an unrelated field.
    static let resultMaxAge: TimeInterval = 120

    enum Phase: String, Codable, Hashable, Sendable { case idle, transcribing, cleaning }

    struct AppState: Codable, Equatable, Sendable {
        var phase: Phase = .idle
        var heartbeat: Date = .distantPast
        /// Why dictation can't start right now (e.g. "Speech model downloading… 40%"); nil when ready.
        var notReadyReason: String?
        var message: String?
        var messageAt: Date?
        /// Hush has its prediction model loaded and predictive text is on.
        var canPredict = false

        func isSessionAlive(now: Date = .now) -> Bool {
            now.timeIntervalSince(heartbeat) < KeyboardBridge.heartbeatTimeout
        }

        /// A short notice ("Didn't catch anything") shown for a few seconds after it happens.
        func recentMessage(now: Date = .now) -> String? {
            guard let message, let messageAt, now.timeIntervalSince(messageAt) < 6 else { return nil }
            return message
        }
    }

    struct Result: Codable, Equatable, Sendable {
        var id = UUID()
        var text: String
        var createdAt: Date = .now
        var consumed = false

        func isDeliverable(now: Date = .now) -> Bool {
            !consumed && now.timeIntervalSince(createdAt) < KeyboardBridge.resultMaxAge
        }
    }

    /// The text before the cursor (its tail), for next-word prediction.
    struct PredictionRequest: Codable, Equatable, Sendable {
        var id: Int
        var text: String
    }

    /// Suggestions for `PredictionRequest.text`: next words, or completions of the word being typed.
    struct PredictionResult: Codable, Equatable, Sendable {
        var id: Int
        var text: String
        var words: [String]
    }

    private enum Keys {
        static let state = "keyboard.appState"
        static let result = "keyboard.result"
        static let predictionRequest = "keyboard.predictionRequest"
        static let predictionResult = "keyboard.predictionResult"
        static let predictiveText = "typing.predictiveText"
        static let keyboardSeenWithFullAccess = "keyboard.seenWithFullAccess"
        static let autoCorrection = "typing.autoCorrection"
        static let autoCapitalization = "typing.autoCapitalization"
        static let periodShortcut = "typing.periodShortcut"
        static let keyHaptics = "typing.keyHaptics"
    }

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    static func readState(from defaults: UserDefaults? = defaults) -> AppState {
        decode(defaults?.data(forKey: Keys.state)) ?? AppState()
    }

    static func writeState(_ state: AppState, to defaults: UserDefaults? = defaults) {
        defaults?.set(try? JSONEncoder().encode(state), forKey: Keys.state)
    }

    static func readResult(from defaults: UserDefaults? = defaults) -> Result? {
        decode(defaults?.data(forKey: Keys.result))
    }

    static func writeResult(_ result: Result, to defaults: UserDefaults? = defaults) {
        defaults?.set(try? JSONEncoder().encode(result), forKey: Keys.result)
    }

    static func readPredictionRequest(from defaults: UserDefaults? = defaults) -> PredictionRequest? {
        decode(defaults?.data(forKey: Keys.predictionRequest))
    }

    static func writePredictionRequest(_ request: PredictionRequest, to defaults: UserDefaults? = defaults) {
        defaults?.set(try? JSONEncoder().encode(request), forKey: Keys.predictionRequest)
    }

    static func readPredictionResult(from defaults: UserDefaults? = defaults) -> PredictionResult? {
        decode(defaults?.data(forKey: Keys.predictionResult))
    }

    static func writePredictionResult(_ result: PredictionResult, to defaults: UserDefaults? = defaults) {
        defaults?.set(try? JSONEncoder().encode(result), forKey: Keys.predictionResult)
    }

    /// The keyboard records that it has run with Full Access (it can only write here if it has it),
    /// so the app's setup guide can tick that step off.
    static func markKeyboardSeenWithFullAccess(in defaults: UserDefaults? = defaults) {
        defaults?.set(true, forKey: Keys.keyboardSeenWithFullAccess)
        post(fullAccessNotification)
    }

    static func keyboardSeenWithFullAccess(in defaults: UserDefaults? = defaults) -> Bool {
        defaults?.bool(forKey: Keys.keyboardSeenWithFullAccess) ?? false
    }

    /// Where the keyboard leaves its latest recording for the app.
    static var captureURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: "keyboard-capture.m4a")
    }

    /// Typing options are set in the app and read by the keyboard (which falls back to the defaults
    /// without Full Access, since it can't read the App Group then).
    static func readTypingPreferences(from defaults: UserDefaults? = defaults) -> TypingPreferences {
        var prefs = TypingPreferences()
        guard let defaults else { return prefs }
        prefs.autoCorrection = defaults.object(forKey: Keys.autoCorrection) as? Bool ?? prefs.autoCorrection
        prefs.autoCapitalization = defaults.object(forKey: Keys.autoCapitalization) as? Bool ?? prefs.autoCapitalization
        prefs.periodShortcut = defaults.object(forKey: Keys.periodShortcut) as? Bool ?? prefs.periodShortcut
        prefs.keyHaptics = defaults.object(forKey: Keys.keyHaptics) as? Bool ?? prefs.keyHaptics
        prefs.predictiveText = defaults.object(forKey: Keys.predictiveText) as? Bool ?? prefs.predictiveText
        return prefs
    }

    static func writeTypingPreferences(_ prefs: TypingPreferences, to defaults: UserDefaults? = defaults) {
        defaults?.set(prefs.autoCorrection, forKey: Keys.autoCorrection)
        defaults?.set(prefs.autoCapitalization, forKey: Keys.autoCapitalization)
        defaults?.set(prefs.periodShortcut, forKey: Keys.periodShortcut)
        defaults?.set(prefs.keyHaptics, forKey: Keys.keyHaptics)
        defaults?.set(prefs.predictiveText, forKey: Keys.predictiveText)
    }

    private static func decode<T: Decodable>(_ data: Data?) -> T? {
        data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true
        )
    }
}

extension DarwinObserver {
    /// The named Darwin notification as an async sequence; observing stops when iteration ends.
    static func notifications(_ name: String) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let observer = DarwinObserver(name) { continuation.yield() }
            continuation.onTermination = { _ in _ = observer }
        }
    }
}

/// Calls `handler` whenever the named Darwin notification is posted, until deallocated.
final class DarwinObserver: Sendable {
    private let handler: @Sendable () -> Void

    init(_ name: String, handler: @escaping @Sendable () -> Void) {
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue().handler()
            },
            name as CFString, nil, .deliverImmediately
        )
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque()
        )
    }
}
