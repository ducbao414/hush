import Foundation

/// The key you double-tap to start dictating (and tap once to stop). Right-hand modifiers, since
/// they're rarely pressed on their own; detected by key code, so left and right are told apart.
enum TriggerKey: String, CaseIterable, Identifiable, Sendable {
    case rightOption, rightCommand, rightShift, rightControl, fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightOption: "Right Option ⌥"
        case .rightCommand: "Right Command ⌘"
        case .rightShift: "Right Shift ⇧"
        case .rightControl: "Right Control ⌃"
        case .fn: "Fn / 🌐"
        }
    }

    var shortName: String {
        switch self {
        case .rightOption: "right ⌥"
        case .rightCommand: "right ⌘"
        case .rightShift: "right ⇧"
        case .rightControl: "right ⌃"
        case .fn: "Fn"
        }
    }

    /// The virtual key code macOS reports in flags-changed events.
    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .rightShift: 60
        case .rightControl: 62
        case .fn: 63
        }
    }

    /// The bit in the event flags that says this exact key is down (device-dependent masks tell the
    /// right-hand key from the left one).
    var downMask: UInt64 {
        switch self {
        case .rightOption: 0x40 // NX_DEVICERALTKEYMASK
        case .rightCommand: 0x10 // NX_DEVICERCMDKEYMASK
        case .rightShift: 0x04 // NX_DEVICERSHIFTKEYMASK
        case .rightControl: 0x2000 // NX_DEVICERCTLKEYMASK
        case .fn: 0x800000 // NX_SECONDARYFNMASK
        }
    }
}

/// Turns presses and releases of the trigger key into taps and double taps. A tap is a short press
/// with nothing else typed in between; two taps close together are a double tap.
struct DoubleTapDetector {
    enum Gesture: Equatable { case tap, doubleTap }

    /// Longest press that still counts as a tap.
    var maxPress: TimeInterval = 0.35
    /// Longest gap between the first release and the second press of a double tap.
    var maxGap: TimeInterval = 0.4

    private var pressedAt: Date?
    private var lastTapAt: Date?

    /// The trigger key went down.
    mutating func keyDown(at time: Date) {
        if let lastTapAt, time.timeIntervalSince(lastTapAt) > maxGap { self.lastTapAt = nil }
        pressedAt = time
    }

    /// The trigger key came up; returns the gesture it completed, if any.
    mutating func keyUp(at time: Date) -> Gesture? {
        guard let pressedAt, time.timeIntervalSince(pressedAt) <= maxPress else {
            reset()
            return nil
        }
        self.pressedAt = nil
        if lastTapAt != nil {
            lastTapAt = nil
            return .doubleTap
        }
        lastTapAt = time
        return .tap
    }

    /// Any other key or modifier: the trigger key is being used in a shortcut, not tapped.
    mutating func interrupt() {
        reset()
    }

    private mutating func reset() {
        pressedAt = nil
        lastTapAt = nil
    }
}
