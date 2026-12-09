@preconcurrency import AVFoundation

/// Records the default microphone into memory as 16 kHz mono (what Parakeet takes) and reports a level
/// for the meter. Adapted from the iOS app's recorder from before the keyboard recorded by itself.
///
/// Deliberately not MainActor-isolated: the tap block runs on a realtime audio thread.
final class MicRecorder: @unchecked Sendable {
    enum RecorderError: LocalizedError {
        case noInput
        case converterUnavailable

        var errorDescription: String? {
            switch self {
            case .noInput: "No microphone is available."
            case .converterUnavailable: "Can't convert the microphone's audio."
            }
        }
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var running = false

    /// `onLevel` (0…1) is called on the audio thread, about 20 times a second.
    func start(onLevel: @escaping @Sendable (Float) -> Void) throws {
        let input = engine.inputNode
        let sourceFormat = input.outputFormat(forBus: 0)
        guard sourceFormat.sampleRate > 0, sourceFormat.channelCount > 0 else { throw RecorderError.noInput }
        let targetFormat = RecordedAudio.format
        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw RecorderError.converterUnavailable
        }
        converter.primeMethod = .none // don't drop samples at the start of each chunk

        lock.withLock { samples = []; samples.reserveCapacity(16_000 * 60) }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: sourceFormat) { [weak self] buffer, _ in
            onLevel(Self.level(of: buffer))
            guard let self, let converted = Self.convert(buffer, using: converter, to: targetFormat),
                  let data = converted.floatChannelData?[0] else { return }
            let chunk = UnsafeBufferPointer(start: data, count: Int(converted.frameLength))
            self.lock.withLock { self.samples.append(contentsOf: chunk) }
        }
        engine.prepare()
        try engine.start()
        lock.withLock { running = true }
    }

    /// Stops and returns what was recorded.
    func stop() -> RecordedAudio {
        let wasRunning = lock.withLock {
            defer { running = false }
            return running
        }
        if wasRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        return RecordedAudio(samples: lock.withLock { samples })
    }

    // MARK: - Helpers

    private static func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        // The input block runs synchronously inside convert(); the box just satisfies Sendable checking.
        final class Flag: @unchecked Sendable { var consumed = false }
        let flag = Flag()
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if flag.consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            flag.consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }

    /// RMS level mapped from -50 dBFS…0 dBFS to 0…1.
    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let data = buffer.floatChannelData?[0] else { return 0 }
        var sum: Float = 0
        for i in 0..<frames { sum += data[i] * data[i] }
        let rms = (sum / Float(frames)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        return min(max((db + 50) / 50, 0), 1)
    }
}
