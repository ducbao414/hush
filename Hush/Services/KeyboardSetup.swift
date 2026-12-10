import UIKit

/// What's still missing before the Hush keyboard works.
@MainActor
enum KeyboardSetup {
    /// True if the Hush keyboard is in the user's keyboard list. `UITextInputMode` has no public
    /// identifier, so read it by key (works for this personal app; worst case the step stays unticked).
    static var isKeyboardAdded: Bool {
        UITextInputMode.activeInputModes.contains { mode in
            (mode.value(forKey: "identifier") as? String)?.hasPrefix(KeyboardBridge.keyboardBundleID) == true
        }
    }

    /// Hush's page in the Settings app, which lists Keyboards › Hush and Allow Full Access.
    static let settingsURL = URL(string: UIApplication.openSettingsURLString)!
}
