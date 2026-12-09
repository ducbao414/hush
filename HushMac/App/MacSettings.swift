import Foundation
import ServiceManagement

/// The Mac app's own options (the shared ones, like cleanup, are in `AppSettings`).
@MainActor @Observable
final class MacSettings {
    private enum Keys {
        static let triggerKey = "mac.triggerKey"
        static let playSounds = "mac.playSounds"
    }

    private let defaults: UserDefaults

    var triggerKey: TriggerKey {
        didSet { defaults.set(triggerKey.rawValue, forKey: Keys.triggerKey) }
    }

    /// A soft sound when recording starts and stops.
    var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Keys.playSounds) }
    }

    /// Start Hush when you log in (a Login Item in System Settings).
    var launchAtLogin: Bool {
        get {
            _ = launchAtLoginRevision // so views refresh after a change
            return SMAppService.mainApp.status == .enabled
        }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                launchAtLoginError = error.localizedDescription
            }
            launchAtLoginRevision += 1
        }
    }
    private(set) var launchAtLoginError: String?
    /// Bumped so views re-read `launchAtLogin`, which lives in the system, not here.
    private var launchAtLoginRevision = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        triggerKey = defaults.string(forKey: Keys.triggerKey).flatMap(TriggerKey.init(rawValue:)) ?? .rightOption
        playSounds = defaults.object(forKey: Keys.playSounds) as? Bool ?? true
    }
}
