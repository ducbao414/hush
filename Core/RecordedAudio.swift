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

/// Loads an audio file (the keyboard's m4a, or a test clip) as 16 kHz mono samples for Parakeet.
enum AudioFileLoader {
    static func load(_ url: URL) throws -> RecordedAudio {
        let file = try AVAudioFile(forReading: url)
        let input = file.processingFormat
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: inBuffer)
        let output = RecordedAudio.format
        guard let converter = AVAudioConverter(from: input, to: output) else { throw CocoaError(.fileReadCorruptFile) }
        let capacity = AVAudioFrameCount(Double(inBuffer.frameLength) * output.sampleRate / input.sampleRate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true
            status.pointee = .haveData
            return inBuffer
        }
        if let error { throw error }
        let samples = Array(UnsafeBufferPointer(start: outBuffer.floatChannelData![0], count: Int(outBuffer.frameLength)))
        return RecordedAudio(samples: samples)
    }
}
