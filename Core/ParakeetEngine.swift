import FluidAudio
import Foundation
#if os(iOS)
import UIKit
#endif

/// On-device Parakeet TDT v3 (via FluidAudio): downloads the model once, keeps it loaded,
/// and transcribes finished recordings.
@MainActor @Observable
final class ParakeetEngine {
    enum Status: Equatable {
        case notLoaded
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    private(set) var status: Status = .notLoaded
    private var manager: AsrManager?
    private var prepareTask: Task<Void, Never>?

    var isReady: Bool { status == .ready }
    var isDownloading: Bool { if case .downloading = status { true } else { false } }

    /// True if the model files are already on disk (no download needed).
    nonisolated static var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3), version: .v3)
    }

    /// Downloads (if needed) and loads the model. Safe to call repeatedly; concurrent calls share one load.
    func prepare() async {
        if isReady { return }
        if let prepareTask { return await prepareTask.value }
        let task = Task { await self.load() }
        prepareTask = task
        await task.value
        prepareTask = nil
    }

    /// Call when the app comes back to the foreground: a download that died while the app was
    /// suspended picks up again (FluidAudio resumes from the partial files on disk).
    func resumeIfNeeded() {
        if case .failed = status { Task { await prepare() } }
    }

    private func load() async {
        // Regular (non-background) downloads stall once iOS suspends the app; ask for the
        // extra ~30 s iOS allows so a quick app switch doesn't interrupt the download.
        #if os(iOS)
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Parakeet download")
        defer { UIApplication.shared.endBackgroundTask(backgroundTask) }
        #endif
        status = Self.isDownloaded ? .loading : .downloading(0)
        do {
            let models = try await AsrModels.downloadAndLoad(version: .v3) { [weak self] progress in
                Task { @MainActor in
                    guard let self, case .downloading = self.status else { return }
                    if progress.fractionCompleted >= 1 {
                        self.status = .loading
                    } else {
                        self.status = .downloading(progress.fractionCompleted)
                    }
                }
            }
            status = .loading
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            self.manager = manager
            status = .ready
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func transcribe(_ audio: RecordedAudio) async throws -> String {
        guard let manager else { throw ParakeetError.notReady }
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(audio.samples, decoderState: &decoderState)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum ParakeetError: LocalizedError {
        case notReady
        var errorDescription: String? { "The on-device speech model isn't loaded yet." }
    }
}
