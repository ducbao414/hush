import AppKit
import ApplicationServices
import CoreGraphics

/// The two privacy permissions Hush needs to work across apps. Both work in the App Sandbox:
/// - Input Monitoring ("listen event"): to notice the trigger key's double-tap in any app.
/// - Accessibility ("post event"): to send ⌘V, which pastes the dictation where you're typing.
///   (With it, macOS may also allow a tap that can swallow Esc while dictating.)
enum InputAccess {
    /// `AXIsProcessTrusted`, not `CGPreflightPostEventAccess`: the latter keeps its first answer for the
    /// life of the process (tested in the sandbox), so a grant in System Settings went unnoticed.
    /// Accessibility covers posting events.
    static var canPost: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt once per app; afterwards only System Settings can change it.
    static func requestListen() { _ = CGRequestListenEventAccess() }
    static func requestPost() { _ = CGRequestPostEventAccess() }

    static func openInputMonitoringSettings() { open("Privacy_ListenEvent") }
    static func openAccessibilitySettings() { open("Privacy_Accessibility") }
    static func openMicrophoneSettings() { open("Privacy_Microphone") }

    private static func open(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
