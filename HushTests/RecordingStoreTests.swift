@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import Hush

@Suite(.serialized) struct RecordingStoreTests {
    init() { RecordingStore.deleteAll() }

    private func tone(seconds: Double) -> RecordedAudio {
        let n = Int(seconds * RecordedAudio.sampleRate)
        return RecordedAudio(samples: (0..<n).map { Float(sin(Double($0) * 2 * .pi * 440 / RecordedAudio.sampleRate) * 0.5) })
    }

    @Test func emptinessHeuristic() {
        #expect(RecordedAudio(samples: []).isEffectivelyEmpty)
        #expect(RecordedAudio(samples: Array(repeating: 0, count: 16_000)).isEffectivelyEmpty) // 1 s silence
        #expect(tone(seconds: 0.1).isEffectivelyEmpty) // too short
        #expect(!tone(seconds: 1).isEffectivelyEmpty)
    }

    @Test func wavRoundTrip() throws {
        let url = URL.temporaryDirectory.appending(path: "t-\(UUID()).wav")
        try AudioEncoder.writeWAV(tone(seconds: 2), to: url)
        let file = try AVAudioFile(forReading: url)
        #expect(file.length == 32_000)
        #expect(file.fileFormat.sampleRate == 16_000)
        #expect(file.fileFormat.channelCount == 1)
    }

    @Test func aacIsCompactAndDecodable() throws {
        let audio = tone(seconds: 5)
        let encoded = try AudioEncoder.aac(audio)
        #expect(encoded.mimeType == "audio/aac")
        // 32 kbps ≈ 4 KB/s; WAV would be 160 KB.
        #expect(encoded.data.count < 40_000)
        let url = URL.temporaryDirectory.appending(path: "t-\(UUID()).m4a")
        try encoded.data.write(to: url)
        let file = try AVAudioFile(forReading: url)
        #expect(abs(Double(file.length) / file.fileFormat.sampleRate - 5) < 0.2)
    }

    @Test func saveSummaryExportAndDelete() throws {
        let name = try #require(RecordingStore.save(tone(seconds: 1), sidecar: .init(
            id: "", createdAt: .now, durationSeconds: 1, engine: "parakeet", draft: "the Cuban Eats pod",
            model: "m", mode: "light", vocabulary: ["Hush"], cleaned: "the Kubernetes pod", cleanupError: nil
        )))
        let url = try #require(RecordingStore.url(forFileName: name))
        let sidecarURL = url.deletingPathExtension().appendingPathExtension("json")
        let json = try String(contentsOf: sidecarURL, encoding: .utf8)
        #expect(json.contains("Cuban Eats"))
        #expect(json.contains("\"engine\" : \"parakeet\""))
        #expect(json.contains(url.deletingPathExtension().lastPathComponent)) // id filled in

        let summary = RecordingStore.summary()
        #expect(summary.count == 1)
        #expect(summary.bytes > 30_000)

        let zip = try RecordingStore.exportArchive()
        #expect(try Data(contentsOf: zip).prefix(2) == Data("PK".utf8))

        RecordingStore.delete(fileName: name)
        #expect(RecordingStore.url(forFileName: name) == nil)
        #expect(!FileManager.default.fileExists(atPath: sidecarURL.path(percentEncoded: false)))
    }
}
