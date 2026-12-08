@preconcurrency import AVFoundation
import Foundation

/// Keeps Hush running in the background without the mic, by playing silence (the background audio
/// mode keeps an app alive while its audio session plays). Nothing records, so there's no orange dot;
/// the keyboard does the recording.
@MainActor
final class SilentKeepAlive {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private(set) var isRunning = false
    private var interruptionObserver: NSObjectProtocol?

    init() {
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start() throws {
        guard !isRunning else { return }
        let session = AVAudioSession.sharedInstance()
        // Mix with others: Hush must never interrupt or duck the user's music.
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        try play()
        isRunning = true
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            MainActor.assumeIsolated {
                // After a call or Siri, start the silence again so Hush stays alive.
                if ended { try? self.play() }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000)!
        buffer.frameLength = 16_000 // one second of zeros, looped
        if !engine.isRunning { try engine.start() }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
    }
}
