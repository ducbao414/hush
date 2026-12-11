import AppKit
import ApplicationServices
import CoreGraphics

/// Accessibility, the one privacy permission Hush needs to work across apps (it works in the App Sandbox):
/// it lets Hush watch the trigger key in any app (an event tap) and send ⌘V to paste the dictation.
/// Input Monitoring isn't needed: Accessibility covers event taps too (tested in the sandbox).
enum InputAccess {
    /// `AXIsProcessTrusted`, not `CGPreflightPostEventAccess`: the latter keeps its first answer for the
    /// life of the process (tested in the sandbox), so a grant in System Settings went unnoticed.
    static var canPost: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt once per app; afterwards only System Settings can change it.
    static func requestPost() { _ = CGRequestPostEventAccess() }

    static func openAccessibilitySettings() { open("Privacy_Accessibility") }
    static func openMicrophoneSettings() { open("Privacy_Microphone") }

    private static func open(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
