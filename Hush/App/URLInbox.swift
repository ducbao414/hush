import Foundation

/// Inbox for `hush://` URLs from the keyboard. Requests wait here until the scene is active, which
/// makes cold launches work: the URL may arrive before any view exists.
@MainActor @Observable
final class URLInbox {
    enum Request: Equatable {
        /// `hush://session`: start a keyboard session (the keyboard records once it's up).
        case session
        /// `hush://setup`: show the setup guide (keyboard without Full Access, etc.).
        case setup
    }

    private(set) var pending: Request?

    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "hush" else { return false }
        switch url.host()?.lowercased() {
        case "session": pending = .session
        case "setup": pending = .setup
        default: return false
        }
        return true
    }

    /// Returns the pending request (once).
    func take() -> Request? {
        defer { pending = nil }
        return pending
    }
}
