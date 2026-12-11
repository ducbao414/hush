import AppKit
import CoreGraphics

/// Watches the keyboard system-wide for the trigger key (double tap to start, tap to stop) and Esc.
///
/// Uses a Quartz event tap. Every key press on the Mac passes through it, so it runs on its own thread
/// and does as little as possible there: a slow tap would make all typing lag (and macOS disables taps
/// that are too slow). Nothing is recorded: key-downs only tell a double-tap from typing, and catch Esc.
///
/// A tap that can swallow events (so Esc cancels without also reaching the app you're in) needs more
/// than macOS may give a sandboxed app; then it falls back to a listen-only tap, which needs only
/// Input Monitoring, and Esc cancels the dictation and also reaches the app.
final class TriggerMonitor: @unchecked Sendable {
    enum Event: Sendable { case doubleTap, tap, escape }

    private let lock = NSLock()
    private var triggerKey: TriggerKey
    private var detector = DoubleTapDetector()
    private var swallowsEscape = false
    private var tap: CFMachPort?
    private var thread: Thread?
    private let onEvent: @Sendable (Event) -> Void

    /// `onEvent` is called on the main thread.
    init(triggerKey: TriggerKey, onEvent: @escaping @Sendable (Event) -> Void) {
        self.triggerKey = triggerKey
        self.onEvent = onEvent
    }

    var isRunning: Bool { lock.withLock { tap != nil } }

    func setTriggerKey(_ key: TriggerKey) {
        lock.withLock {
            triggerKey = key
            detector.interrupt()
        }
    }

    /// While recording, Esc cancels instead of reaching the app you're in.
    func setSwallowsEscape(_ on: Bool) {
        lock.withLock { swallowsEscape = on }
    }

    /// Installs the tap. Returns false until macOS allows it (Input Monitoring); try again once granted.
    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        func create(_ options: CGEventTapOptions) -> CFMachPort? {
            CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: options,
                eventsOfInterest: mask, callback: triggerTapCallback, userInfo: userInfo
            )
        }
        guard let tap = create(.defaultTap) ?? create(.listenOnly) else { return false }
        lock.withLock { self.tap = tap }
        let thread = Thread { [self] in
            guard let tap = lock.withLock({ self.tap }) else { return }
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Hush trigger key"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread
        return true
    }

    // MARK: - On the tap thread

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = lock.withLock({ tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        var gesture: DoubleTapDetector.Gesture?
        var escape = false
        lock.withLock {
            switch type {
            case .flagsChanged where keyCode == triggerKey.keyCode:
                let isDown = event.flags.rawValue & triggerKey.downMask != 0
                if isDown {
                    detector.keyDown(at: .now)
                } else {
                    gesture = detector.keyUp(at: .now)
                }
            case .flagsChanged, .keyDown:
                // Another key while the trigger is down or between taps: it's a shortcut, not a tap.
                detector.interrupt()
                escape = type == .keyDown && keyCode == 53 && swallowsEscape
            default:
                break
            }
        }
        if let gesture { deliver(gesture == .doubleTap ? .doubleTap : .tap) }
        if escape {
            deliver(.escape)
            return nil // don't let Esc close the dialog or field you're dictating into
        }
        return Unmanaged.passUnretained(event)
    }

    private func deliver(_ event: Event) {
        let onEvent = onEvent
        DispatchQueue.main.async { onEvent(event) }
    }
}

private func triggerTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<TriggerMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.handle(type, event)
}
