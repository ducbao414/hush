@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import Hush

/// Downloads Parakeet (~0.5 GB) on first run, then transcribes the bundled clip and reports timing.
@MainActor @Suite(.serialized) struct ParakeetTests {
    @Test(.timeLimit(.minutes(10))) func transcribesBundledClip() async throws {
        let url = try #require(Bundle(for: Token.self).url(forResource: "sample-en", withExtension: "caf"))
        let audio = try AudioFileLoader.load(url)

        let engine = ParakeetEngine()
        await engine.prepare()
        try #require(engine.isReady, "Parakeet failed to load: \(engine.status)")

        let clock = ContinuousClock()
        let start = clock.now
        let text = try await engine.transcribe(audio)
        let elapsed = clock.now - start
        print("PARAKEET \(String(format: "%.1f", audio.duration))s audio in \(elapsed): \(text)")
        #expect(text.lowercased().contains("tomorrow"))
    }
}

private final class Token {}
