import AppKit
import ApplicationServices

/// Puts dictated text into whatever app has focus, at the cursor: through the clipboard and a synthetic
/// ⌘V, which works in native, Electron and web apps alike. The previous clipboard is restored afterwards.
/// Needs Accessibility permission (to post the keystroke).
@MainActor
enum TextInserter {
    /// Marks the clipboard item as temporary so clipboard managers skip it (nspasteboard.org convention).
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    static func insert(_ text: String) {
        var text = text
        if needsLeadingSpace() { text = " " + text }

        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: transientType)
        let ours = pasteboard.changeCount

        pressCommandV()

        // Give the app time to read the clipboard before putting the old contents back (unless
        // something else has used the clipboard since).
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard pasteboard.changeCount == ours else { return }
            pasteboard.clearContents()
            guard !saved.isEmpty else { return }
            let items = saved.map { pairs in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: type) }
                return item
            }
            pasteboard.writeObjects(items)
        }
    }

    /// Copies without pasting (from the menu's recent dictations).
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: isDown)
            event?.flags = .maskCommand // only ⌘, even if another modifier is still held
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Whether the character before the cursor is part of a word, so the dictation needs a space before
    /// it ("Hello." + "Next sentence"). Best effort: apps that don't expose their text get no space, and
    /// so does everything if macOS doesn't let the sandboxed app read other apps' text fields.
    private static func needsLeadingSpace() -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        var value: CFTypeRef?
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String,
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
              let range, CFGetTypeID(range) == AXValueGetTypeID() else { return false }
        var selection = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &selection), selection.location > 0 else { return false }
        // The range counts UTF-16 units.
        let before = String(decoding: Array(text.utf16.prefix(selection.location)), as: UTF16.self)
        guard let last = before.last else { return false }
        return !last.isWhitespace && !"([{\"'“‘".contains(last)
    }
}
