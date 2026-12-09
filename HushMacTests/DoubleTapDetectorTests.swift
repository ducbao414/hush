import Foundation
import Testing

struct DoubleTapDetectorTests {
    let start = Date(timeIntervalSince1970: 1000)

    @Test func twoQuickTapsAreADoubleTap() {
        var detector = DoubleTapDetector()
        detector.keyDown(at: start)
        #expect(detector.keyUp(at: start + 0.08) == .tap)
        detector.keyDown(at: start + 0.2)
        #expect(detector.keyUp(at: start + 0.28) == .doubleTap)
        // The next tap starts over.
        detector.keyDown(at: start + 0.4)
        #expect(detector.keyUp(at: start + 0.45) == .tap)
    }

    @Test func slowSecondTapIsJustATap() {
        var detector = DoubleTapDetector()
        detector.keyDown(at: start)
        #expect(detector.keyUp(at: start + 0.1) == .tap)
        detector.keyDown(at: start + 1)
        #expect(detector.keyUp(at: start + 1.1) == .tap)
    }

    @Test func holdingIsNotATap() {
        var detector = DoubleTapDetector()
        detector.keyDown(at: start)
        #expect(detector.keyUp(at: start + 1) == nil)
    }

    @Test func usingTheKeyInAShortcutCancels() {
        var detector = DoubleTapDetector()
        detector.keyDown(at: start)
        #expect(detector.keyUp(at: start + 0.1) == .tap)
        detector.keyDown(at: start + 0.2)
        detector.interrupt() // e.g. ⌥← while the key is down
        #expect(detector.keyUp(at: start + 0.3) == nil)
    }

    @Test func triggerKeysAreDistinct() {
        #expect(Set(TriggerKey.allCases.map(\.keyCode)).count == TriggerKey.allCases.count)
        #expect(Set(TriggerKey.allCases.map(\.downMask)).count == TriggerKey.allCases.count)
    }
}
