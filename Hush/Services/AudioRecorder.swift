@preconcurrency import AVFoundation
import Foundation

/// A finished recording: 16 kHz mono Float32 samples, the format Parakeet expects.
struct RecordedAudio: Sendable {
    static let sampleRate: Double = 16_000

    var samples: [Float]
    var duration: TimeInterval { Double(samples.count) / Self.sampleRate }

    /// True when there's nothing worth transcribing (too short, or near-silent throughout).
    var isEffectivelyEmpty: Bool {
        guard duration >= 0.3 else { return true }
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        return peak < 0.003 // about -50 dBFS
    }

    static var format: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    }
}

/// Collects samples from the audio thread while armed; drops them otherwise (standby).
private final class SampleSink: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var armed = false

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
        lock.withLock { if armed { samples.append(contentsOf: chunk) } }
    }

    func arm() {
        lock.withLock {
            samples = []
            samples.reserveCapacity(Int(RecordedAudio.sampleRate) * 60)
            armed = true
        }
    }

    func disarmAndTake() -> [Float] {
        lock.withLock {
            armed = false
            defer { samples = [] }
            return samples
        }
    }
}

/// Records the mic to memory as 16 kHz mono, with a level meter and interruption handling.
/// No transcription happens while recording.
///
/// Standby (keyboard sessions): the mic stays open with samples discarded, so recording can start
/// while the app is in the background, which iOS only allows if audio input is already running.
@MainActor @Observable
final class AudioRecorder {
    enum State: Equatable { case idle, standby, recording }

    private(set) var state: State = .idle
    /// Normalized mic level, 0...1.
    private(set) var audioLevel: Float = 0
    private(set) var startedAt: Date?

    /// Called when the system cuts recording short (phone call, Siri, route loss).
    var onInterruption: (() -> Void)?
    /// Called when standby ends because of an interruption (not when `stopStandby()` is called).
    var onStandbyEnded: (() -> Void)?

    private var capture: AudioCapture?
    private let sink = SampleSink()
    private var keepAlive = false
    private var observerTasks: [Task<Void, Never>] = []

    /// Opens the mic without recording, and keeps it open between recordings until `stopStandby()`.
    func startStandby() throws {
        keepAlive = true
        guard state == .idle else { return }
        do {
            try startEngine()
        } catch {
            keepAlive = false
            throw error
        }
        state = .standby
    }

    func stopStandby() {
        keepAlive = false
        if state == .standby { stopEngine() }
    }

    func start() throws {
        switch state {
        case .recording: return
        case .idle: try startEngine()
        case .standby: break
        }
        sink.arm()
        audioLevel = 0
        startedAt = .now
        state = .recording
    }

    /// Stops recording and returns everything recorded. In a session the mic stays open (standby).
    func stop() -> RecordedAudio {
        guard state == .recording else { return RecordedAudio(samples: []) }
        let samples = sink.disarmAndTake()
        audioLevel = 0
        startedAt = nil
        if keepAlive {
            state = .standby
        } else {
            stopEngine()
        }
        return RecordedAudio(samples: samples)
    }

    private func startEngine() throws {
        try Self.activateAudioSession(longLived: keepAlive)
        let capture = AudioCapture()
        let sink = sink
        do {
            try capture.start(
                targetFormat: RecordedAudio.format,
                onBuffer: { sink.append($0) },
                onLevel: { [weak self] level in
                    Task { @MainActor in self?.updateLevel(level) }
                }
            )
        } catch {
            Self.deactivateAudioSession()
            throw error
        }
        self.capture = capture
        observeInterruptions()
    }

    private func stopEngine() {
        stopObserving()
        capture?.stop()
        capture = nil
        _ = sink.disarmAndTake()
        state = .idle
        Self.deactivateAudioSession()
    }

    private func updateLevel(_ level: Float) {
        guard state == .recording else { return }
        // Fast attack, slower release, so the meter looks alive but not jittery.
        audioLevel = level > audioLevel ? level : audioLevel * 0.75 + level * 0.25
    }

    // MARK: - Audio session

    /// A long-lived (keyboard session) mic mixes with other audio instead of ducking it for minutes.
    private static func activateAudioSession(longLived: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = longLived
            ? [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            : [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP]
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: options)
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
    }

    private static func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Interruptions

    private func observeInterruptions() {
        let center = NotificationCenter.default
        let interruption = Task { [weak self] in
            for await note in center.notifications(named: AVAudioSession.interruptionNotification) {
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began {
                    self?.handleInterruption()
                }
            }
        }
        let mediaReset = Task { [weak self] in
            for await _ in center.notifications(named: AVAudioSession.mediaServicesWereResetNotification) {
                self?.handleInterruption()
            }
        }
        let engineChange = Task { [weak self] in
            // Fired when the input route changes underneath the engine (e.g. AirPods connect).
            for await _ in center.notifications(named: .AVAudioEngineConfigurationChange) {
                if self?.capture?.isRunning == false { self?.handleInterruption() }
            }
        }
        observerTasks = [interruption, mediaReset, engineChange]
    }

    private func stopObserving() {
        observerTasks.forEach { $0.cancel() }
        observerTasks = []
    }

    /// The mic is gone: deliver what was recorded, and end standby.
    private func handleInterruption() {
        let hadStandby = keepAlive
        keepAlive = false
        if state == .recording { onInterruption?() } // stops recording, which now also stops the engine
        if state != .idle { stopEngine() }
        if hadStandby { onStandbyEnded?() }
    }
}
