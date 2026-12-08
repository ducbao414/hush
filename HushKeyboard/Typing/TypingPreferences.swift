/// Typing options, set in Hush › Settings and read by the keyboard through `KeyboardBridge`.
struct TypingPreferences: Equatable, Sendable {
    var autoCorrection = true
    var autoCapitalization = true
    /// Double-tap space for ". ".
    var periodShortcut = true
    var keyHaptics = true
}
