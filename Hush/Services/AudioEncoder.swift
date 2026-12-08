@preconcurrency import AVFoundation
import Foundation

/// Audio ready to send to Gemini.
struct EncodedAudio: Sendable {
    var data: Data
    var mimeType: String
}

enum AudioEncoder {
    /// AAC in an M4A container at 32 kbps: about 4 KB/s, 7x smaller than 16-bit WAV.
    /// In testing on real dictation its accuracy with Gemini was within noise of lossless.
    static func aac(_ audio: RecordedAudio) throws -> EncodedAudio {
        let url = URL.temporaryDirectory.appending(path: "hush-upload-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: RecordedAudio.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        try write(audio, to: url, settings: settings)
        return EncodedAudio(data: try Data(contentsOf: url), mimeType: "audio/aac")
    }

    /// 16-bit PCM WAV (used for saved recordings and the Apple fallback).
    static func writeWAV(_ audio: RecordedAudio, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: RecordedAudio.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try write(audio, to: url, settings: settings)
    }

    private static func write(_ audio: RecordedAudio, to url: URL, settings: [String: Any]) throws {
        let format = RecordedAudio.format
        // The file converts from the Float32 processing format to `settings` as it writes.
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 16_000
        var offset = 0
        while offset < audio.samples.count {
            let count = min(chunk, audio.samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            audio.samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress! + offset, count: count)
            }
            try file.write(from: buffer)
            offset += count
        }
    }
}
