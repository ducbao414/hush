@preconcurrency import AVFoundation

/// Owns the AVAudioEngine mic tap. Deliberately *not* MainActor-isolated: the tap block runs on a
/// realtime audio thread, and in Swift 6 a closure formed inside a @MainActor context would trap
/// with an isolation assertion when invoked off the main thread.
final class AudioCapture: @unchecked Sendable {
    enum CaptureError: LocalizedError {
        case noInput
        case converterUnavailable(from: AVAudioFormat, to: AVAudioFormat)

        var errorDescription: String? {
            switch self {
            case .noInput: "No microphone input is available."
            case .converterUnavailable(let from, let to): "Can't convert audio from \(from) to \(to)."
            }
        }
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var running = false

    var isRunning: Bool { engine.isRunning }

    /// The microphone's native format (valid once the audio session is active).
    var inputFormat: AVAudioFormat { engine.inputNode.outputFormat(forBus: 0) }

    /// Starts the mic and hands each buffer, converted to `targetFormat`, to `onBuffer`.
    /// Both callbacks run on the realtime audio thread; `onLevel` gets a normalized 0...1 level.
    func start(
        targetFormat: AVAudioFormat,
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) throws {
        let input = engine.inputNode
        let sourceFormat = input.outputFormat(forBus: 0)
        guard sourceFormat.sampleRate > 0, sourceFormat.channelCount > 0 else { throw CaptureError.noInput }

        let converter: AVAudioConverter?
        if sourceFormat == targetFormat {
            converter = nil
        } else {
            guard let c = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
                throw CaptureError.converterUnavailable(from: sourceFormat, to: targetFormat)
            }
            c.primeMethod = .none // avoid dropping/priming samples at the start of each chunk
            converter = c
        }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: sourceFormat) { buffer, _ in
            onLevel(Self.level(of: buffer))
            if let out = Self.convert(buffer, using: converter, to: targetFormat) {
                onBuffer(out)
            }
        }

        engine.prepare()
        try engine.start()
        lock.withLock { running = true }
    }

    func stop() {
        let wasRunning = lock.withLock {
            defer { running = false }
            return running
        }
        guard wasRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    // MARK: - Pure helpers (unit-tested)

    /// Converts one buffer to `format`. Returns the input untouched if no converter is needed.
    static func convert(
        _ buffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter?,
        to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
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

    /// RMS level mapped from -50 dBFS...0 dBFS to 0...1.
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        var sum: Float = 0
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<frames { sum += data[i] * data[i] }
        } else if let data = buffer.int16ChannelData?[0] {
            for i in 0..<frames {
                let s = Float(data[i]) / Float(Int16.max)
                sum += s * s
            }
        } else {
            return 0
        }
        let rms = (sum / Float(frames)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        return min(max((db + 50) / 50, 0), 1)
    }
}
