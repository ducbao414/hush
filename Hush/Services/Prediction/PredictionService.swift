import CryptoKit
import Foundation
import UIKit

/// Predictive text for the Hush keyboard: downloads the language model once, keeps it loaded while
/// predictive text is on, and answers the keyboard's requests (which only come while Hush is running).
@MainActor @Observable
final class PredictionService {
    enum Status: Equatable {
        case off
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    private(set) var status: Status = .off
    var isReady: Bool { status == .ready }

    @ObservationIgnored private var predictor: WordPredictor?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var requestObserver: DarwinObserver?
    @ObservationIgnored private var isPredicting = false
    @ObservationIgnored private var lastHandledID: Int?

    /// SmolLM2 360M (base), 4-bit (Q4_K_M), from QuantFactory's GGUF conversion. Apache 2.0.
    private static let modelURL = URL(string: "https://huggingface.co/QuantFactory/SmolLM2-360M-GGUF/resolve/main/SmolLM2-360M.Q4_K_M.gguf")!
    private static let modelSize: Int64 = 270_589_952
    private nonisolated static let modelSHA256 = "be3035f2b21abe1038dbb1b9212791353715020bbc71265bde00da129ec320e6"
    /// Disk space needed, for Settings.
    static let downloadSizeText = ByteCountFormatter.string(fromByteCount: modelSize, countStyle: .file)

    nonisolated static var modelFile: URL {
        URL.applicationSupportDirectory.appending(path: "Models/SmolLM2-360M.Q4_K_M.gguf")
    }

    // MARK: - On/off

    /// Follows Settings › Typing › Predictive Text.
    func setEnabled(_ enabled: Bool) {
        if enabled {
            Task { await prepare() }
        } else {
            prepareTask?.cancel()
            requestObserver = nil
            predictor = nil // frees the model
            status = .off
        }
    }

    /// After coming back to the foreground: retry a download that failed while suspended.
    func resumeIfNeeded(enabled: Bool) {
        if enabled, case .failed = status { Task { await prepare() } }
    }

    private func prepare() async {
        if isReady { return }
        if let prepareTask { return await prepareTask.value }
        let task = Task { await load() }
        prepareTask = task
        await task.value
        prepareTask = nil
    }

    private func load() async {
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Prediction model download")
        defer { UIApplication.shared.endBackgroundTask(backgroundTask) }
        do {
            if !FileManager.default.fileExists(atPath: Self.modelFile.path) {
                status = .downloading(0)
                try await download()
            }
            try Task.checkCancellation()
            status = .loading
            let file = Self.modelFile
            let predictor = try await Task.detached(priority: .userInitiated) { try WordPredictor(modelURL: file) }.value
            try Task.checkCancellation()
            self.predictor = predictor
            Self.current = self
            requestObserver = DarwinObserver(KeyboardBridge.predictionRequestNotification) {
                Task { @MainActor in PredictionService.current?.handleRequests() }
            }
            status = .ready
        } catch is CancellationError {
            status = .off
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// For the Darwin notification callback, which can't capture `self`.
    private static weak var current: PredictionService?

    // MARK: - Download

    private func download() async throws {
        let (temporary, response) = try await downloadWithProgress()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DownloadError("The download failed (\((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        let file = Self.modelFile
        try await Task.detached(priority: .utility) {
            // Check the file before keeping it: a truncated or wrong model would crash or mispredict.
            guard try Self.sha256(of: temporary) == Self.modelSHA256 else {
                throw DownloadError("The downloaded model didn't match. Try again.")
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: temporary, to: file)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }.value
    }

    private func downloadWithProgress() async throws -> (URL, URLResponse) {
        let delegate = DownloadProgress { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading = self.status else { return }
                self.status = .downloading(fraction)
            }
        }
        let (url, response) = try await URLSession.shared.download(from: Self.modelURL, delegate: delegate)
        // The system deletes the temporary file when this returns; move it somewhere we own first.
        let kept = URL.temporaryDirectory.appending(path: UUID().uuidString + ".gguf")
        try FileManager.default.moveItem(at: url, to: kept)
        return (kept, response)
    }

    private nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private struct DownloadError: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    // MARK: - Requests

    /// Answers the newest request only: while one prediction runs, requests from fast typing pile up,
    /// and only the last one still matches the text.
    private func handleRequests() {
        guard !isPredicting, let predictor else { return }
        isPredicting = true
        Task {
            defer { isPredicting = false }
            while let request = KeyboardBridge.readPredictionRequest(), request.id != lastHandledID {
                lastHandledID = request.id
                var words: [String] = []
                if let query = PredictionQuery.parse(request.text) {
                    words = await predictor.predict(query)
                }
                KeyboardBridge.writePredictionResult(.init(id: request.id, text: request.text, words: words))
                KeyboardBridge.post(KeyboardBridge.predictionResultNotification)
            }
        }
    }
}

/// Reports download progress (the async download API has no progress of its own).
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let onProgress = onProgress
        let lastReported = LockedValue(-1.0)
        observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            let fraction = progress.fractionCompleted
            // Every whole percent is plenty for a progress bar.
            if lastReported.exchangeIfChanged((fraction * 100).rounded(.down)) { onProgress(fraction) }
        }
    }
}

private final class LockedValue: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double
    init(_ value: Double) { self.value = value }

    /// Stores `new` and returns true if it differs from the stored value.
    func exchangeIfChanged(_ new: Double) -> Bool {
        lock.withLock {
            guard value != new else { return false }
            value = new
            return true
        }
    }
}
