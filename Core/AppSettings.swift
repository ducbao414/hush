import Foundation

/// User preferences shared by the iOS and Mac apps (each has its own copy). Non-secret values live in
/// UserDefaults; the API key lives in the Keychain. The Mac app's own options are in `MacSettings`.
@MainActor @Observable
final class AppSettings {
    private enum Keys {
        static let model = "modelID"
        static let mode = "cleanupMode"
        static let vocabulary = "vocabulary"
        static let hasCompletedSetup = "hasCompletedSetup"
        static let saveRecordings = "saveRecordings"
        static let keyboardAutoStart = "keyboardAutoStart"
        static let showProcessingDetails = "showProcessingDetails"
        static let keepHistory = "keepHistory"
        static let installed = "installed"
        static let cleanupSendsAudio = "cleanupSendsAudio"
        static let numbersAsDigits = "numbersAsDigits"
    }

    private let defaults: UserDefaults

    var apiKey: String {
        didSet { KeychainStore.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: .geminiAPIKey) }
    }
    var modelID: String {
        didSet { defaults.set(modelID, forKey: Keys.model) }
    }
    var cleanupMode: CleanupMode {
        didSet { defaults.set(cleanupMode.rawValue, forKey: Keys.mode) }
    }
    /// Send the recording to Gemini along with Parakeet's text. Off by default: on real dictations
    /// text-only cleanup was as accurate (1.6% vs 1.8% words wrong) and ~0.9 s faster (Dec 2026);
    /// the audio only helps with real-but-wrong words ("worse" for "rushed").
    var cleanupSendsAudio: Bool {
        didSet { defaults.set(cleanupSendsAudio, forKey: Keys.cleanupSendsAudio) }
    }
    /// Write spoken numbers, times and money in Parakeet's text as digits ("12:30 a.m.", "$40"). On by default.
    /// Gemini cleanup formats numbers itself; this matters when cleanup is off or fails.
    var numbersAsDigits: Bool {
        didSet { defaults.set(numbersAsDigits, forKey: Keys.numbersAsDigits) }
    }
    /// One term per line.
    var vocabularyText: String {
        didSet { defaults.set(vocabularyText, forKey: Keys.vocabulary) }
    }
    /// The first-run setup guide was finished or skipped.
    var hasCompletedSetup: Bool {
        didSet { defaults.set(hasCompletedSetup, forKey: Keys.hasCompletedSetup) }
    }
    /// Keep each dictation's audio + metadata on-device for accuracy testing. Off by default.
    var saveRecordings: Bool {
        didSet { defaults.set(saveRecordings, forKey: Keys.saveRecordings) }
    }

    #if os(iOS)
    /// Start the keyboard session whenever Hush comes to the foreground (Wispr Flow style). On by default.
    var keyboardAutoStart: Bool {
        didSet { defaults.set(keyboardAutoStart, forKey: Keys.keyboardAutoStart) }
    }
    #endif

    /// Keep the last 50 dictations (Home › Recent dictations). On by default: it's how to recover a
    /// dictation that didn't make it into the text field.
    var keepHistory: Bool {
        didSet { defaults.set(keepHistory, forKey: Keys.keepHistory) }
    }

    #if os(iOS)
    /// Keyboard typing options; stored in the App Group so the keyboard can read them.
    var typing: TypingPreferences {
        didSet { KeyboardBridge.writeTypingPreferences(typing) }
    }
    #endif

    /// Developer aid: show which stages produced each result, with timings.
    var showProcessingDetails: Bool {
        didSet { defaults.set(showProcessingDetails, forKey: Keys.showProcessingDetails) }
    }

    var vocabulary: [String] {
        CleanupService.normalizedVocabulary(vocabularyText.components(separatedBy: .newlines))
    }

    var hasAPIKey: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var effectiveModelID: String {
        let m = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? CleanupService.defaultModel : m
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if os(iOS)
        Self.forgetKeychainAfterReinstall(defaults)
        #endif
        apiKey = KeychainStore.string(for: .geminiAPIKey) ?? ""
        // Users still on the previous default move to the new one; a custom model ID is kept.
        let storedModel = defaults.string(forKey: Keys.model)
        modelID = (storedModel == nil || storedModel == "gemini-3.1-flash-lite") ? CleanupService.defaultModel : storedModel!
        cleanupMode = defaults.string(forKey: Keys.mode).flatMap(CleanupMode.init(rawValue:)) ?? .off
        vocabularyText = defaults.string(forKey: Keys.vocabulary) ?? ""
        hasCompletedSetup = defaults.bool(forKey: Keys.hasCompletedSetup)
        saveRecordings = defaults.bool(forKey: Keys.saveRecordings)
        #if os(iOS)
        keyboardAutoStart = defaults.object(forKey: Keys.keyboardAutoStart) as? Bool ?? true
        typing = KeyboardBridge.readTypingPreferences()
        #endif
        showProcessingDetails = defaults.object(forKey: Keys.showProcessingDetails) as? Bool ?? true
        keepHistory = defaults.object(forKey: Keys.keepHistory) as? Bool ?? true
        cleanupSendsAudio = defaults.bool(forKey: Keys.cleanupSendsAudio)
        numbersAsDigits = defaults.object(forKey: Keys.numbersAsDigits) as? Bool ?? true
    }

    /// (iOS only.) iOS deletes UserDefaults when the app is uninstalled but keeps its Keychain items, so a reinstall
    /// would still have the old API key. No "installed" marker means a fresh install: forget the Keychain.
    /// (Installs from before the marker existed are recognized by their setup flag, so they keep their key.)
    static func forgetKeychainAfterReinstall(_ defaults: UserDefaults) {
        guard defaults.object(forKey: Keys.installed) == nil else { return }
        if defaults.object(forKey: Keys.hasCompletedSetup) == nil { KeychainStore.removeAll() }
        defaults.set(true, forKey: Keys.installed)
    }

    func makeCleanupService() -> CleanupService {
        CleanupService(apiKey: apiKey, model: effectiveModelID, vocabulary: vocabulary)
    }
}
