@preconcurrency import AVFoundation
import Foundation

/// Hush's background audio: a looped noise buffer through an audio engine, running whenever the
/// keyboard session needs Hush alive or white noise is on.
///
/// The background audio mode keeps an app running while its audio session plays, so the keyboard
/// session plays the loop at volume 0 (silence; no mic, so no orange dot) and white noise makes it
/// audible. It mixes with other audio, so it never pauses or ducks the user's music.
@MainActor @Observable
final class BackgroundAudio {
    /// Plays white noise (Settings › White noise). Not remembered across launches, so opening Hush never
    /// starts noise by surprise.
    var playsWhiteNoise = false {
        didSet { if playsWhiteNoise != oldValue { refresh() } }
    }

    /// 0…1. Remembered.
    var whiteNoiseVolume: Float {
        didSet {
            UserDefaults.standard.set(whiteNoiseVolume, forKey: Self.volumeKey)
            applyVolume()
        }
    }

    /// Why white noise couldn't start, for Home.
    private(set) var error: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let player = AVAudioPlayerNode()
    @ObservationIgnored private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    @ObservationIgnored private lazy var noise = Self.makeNoise(format: format, seconds: 6)
    @ObservationIgnored private var heldForKeyboard = false
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?

    private static let volumeKey = "whiteNoiseVolume"

    init() {
        whiteNoiseVolume = UserDefaults.standard.object(forKey: Self.volumeKey) as? Float ?? 0.5
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        applyVolume()
    }

    // MARK: - Keyboard session

    /// Keeps Hush running for the keyboard (silently, unless white noise is on).
    func holdForKeyboard() throws {
        heldForKeyboard = true
        do {
            try startIfNeeded()
        } catch {
            heldForKeyboard = false
            throw error
        }
    }

    func releaseForKeyboard() {
        heldForKeyboard = false
        refresh()
    }

    // MARK: - Engine

    private func refresh() {
        applyVolume()
        guard heldForKeyboard || playsWhiteNoise else { return stop() }
        do {
            try startIfNeeded()
            error = nil
        } catch {
            self.error = "Couldn't play white noise: \(error.localizedDescription)"
        }
    }

    private func applyVolume() {
        player.volume = playsWhiteNoise ? whiteNoiseVolume : 0
    }

    private func startIfNeeded() throws {
        guard !isRunning else { return }
        let session = AVAudioSession.sharedInstance()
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
                // After a call or Siri, play again so Hush stays alive (and the noise comes back).
                if ended { try? self.play() }
            }
        }
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play() throws {
        if !engine.isRunning { try engine.start() }
        if !player.isPlaying {
            player.scheduleBuffer(noise, at: nil, options: .loops)
            player.play()
        }
    }

    /// A few seconds of white noise, long enough that the loop isn't noticeable.
    private static func makeNoise(format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        var rng = SystemRandomNumberGenerator()
        for i in 0..<Int(frames) {
            samples[i] = Float.random(in: -0.25...0.25, using: &rng)
        }
        return buffer
    }
}
