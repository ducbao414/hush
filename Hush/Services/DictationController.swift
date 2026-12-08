import Foundation
import SwiftData

/// The dictation pipeline, driven by the keyboard: record → Parakeet draft → Gemini cleanup → history.
/// Has no UI of its own; `KeyboardSession` mirrors its progress to the keyboard and delivers the text.
@MainActor @Observable
final class DictationController {
    enum Phase: Equatable { case idle, starting, recording, transcribing, cleaning }

    /// What one dictation attempt produced.
    struct Outcome {
        /// Text to insert (cleaned, or the Parakeet draft if cleanup was off or failed); nil if nothing.
        var text: String?
        /// A short notice for the keyboard (an error, or processing details when enabled).
        var message: String?
    }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhaseChange?() } }
    }

    @ObservationIgnored var onPhaseChange: (() -> Void)?
    /// Called once per attempt that got past starting (and on start failures), never on cancel.
    @ObservationIgnored var onFinish: ((Outcome) -> Void)?

    let recorder = AudioRecorder()
    let settings: AppSettings
    let parakeet: ParakeetEngine
    private let modelContext: ModelContext
    @ObservationIgnored private var task: Task<Void, Never>?

    init(settings: AppSettings, parakeet: ParakeetEngine, modelContext: ModelContext) {
        self.settings = settings
        self.parakeet = parakeet
        self.modelContext = modelContext
        recorder.onInterruption = { [weak self] in self?.stop(interrupted: true) }
    }

    /// Why dictation can't start right now, or nil.
    var notReadyReason: String? {
        switch parakeet.status {
        case .ready: nil
        case .downloading(let p): "Speech model downloading… \(p.formatted(.percent.precision(.fractionLength(0))))"
        case .notLoaded, .loading: "Speech model loading…"
        case .failed: "Speech model failed to load. Open Hush to retry."
        }
    }

    // MARK: - Commands

    func start() {
        guard phase == .idle else { return }
        if let reason = notReadyReason { return finish(.init(message: reason)) }
        phase = .starting
        task = Task {
            guard await Permissions.requestMicrophone() else {
                return finish(.init(message: "Hush doesn't have microphone access. Open Hush to allow it."))
            }
            guard phase == .starting, !Task.isCancelled else { return } // canceled meanwhile
            do {
                try recorder.start()
                phase = .recording
            } catch {
                finish(.init(message: "Couldn't start recording: \(error.localizedDescription)"))
            }
        }
    }

    func stop(interrupted: Bool = false) {
        guard phase == .recording else { return }
        let audio = recorder.stop()
        phase = .transcribing
        task = Task { await process(audio, interrupted: interrupted) }
    }

    /// Discards the recording in progress.
    func cancel() {
        guard phase == .recording || phase == .starting else { return }
        task?.cancel()
        _ = recorder.stop()
        phase = .idle
    }

    // MARK: - Pipeline

    private func process(_ audio: RecordedAudio, interrupted: Bool) async {
        guard !audio.isEffectivelyEmpty else { return nothingHeard(interrupted: interrupted) }

        // 1. On-device draft with Parakeet.
        let clock = ContinuousClock()
        let parakeetStart = clock.now
        let draft: String
        do {
            draft = try await parakeet.transcribe(audio)
        } catch {
            return finish(.init(message: "Transcription failed: \(error.localizedDescription)"))
        }
        guard !draft.isEmpty else { return nothingHeard(interrupted: interrupted) }
        var stages = [String(format: "%.1fs audio", audio.duration), "Parakeet " + Self.seconds(clock.now - parakeetStart)]

        // 2. Cleanup: Gemini cleans up the draft (and, if enabled, listens to the audio too).
        let mode = settings.cleanupMode
        var cleaned: String?
        var errorMessage: String?
        var notice: String?
        if mode == .off {
            stages.append("cleanup off")
        } else if !settings.hasAPIKey {
            stages.append("Gemini skipped: no API key")
            errorMessage = CleanupError.missingAPIKey.localizedDescription
            notice = "No Gemini key, so the text wasn't cleaned up. Add one in Hush › Settings."
        } else {
            phase = .cleaning
            let geminiStart = clock.now
            do {
                var service = settings.makeCleanupService()
                // Longer dictations take Gemini longer; never wait less than the 8 s baseline.
                service.timeout = max(8, 5 + audio.duration * 0.15)
                let encoded = settings.cleanupSendsAudio ? try? AudioEncoder.aac(audio) : nil
                cleaned = try await service.clean(draft, audio: encoded, mode: mode)
            } catch {
                errorMessage = error.localizedDescription
                notice = "Cleanup failed, inserted the raw transcript. \(error.localizedDescription)"
            }
            let input = settings.cleanupSendsAudio ? "text+audio" : "text"
            stages.append("\(settings.effectiveModelID) (\(input))\(cleaned == nil ? " failed" : "") " + Self.seconds(clock.now - geminiStart))
        }
        let processingNote = stages.joined(separator: " → ")
        if interrupted, notice == nil { notice = "Recording was interrupted. Kept what was said so far." }

        // 3. History (+ saved recording for accuracy testing, which works with history off too).
        let entry = DictationEntry(raw: draft, cleaned: cleaned, mode: mode, errorMessage: errorMessage)
        entry.processingNote = processingNote
        if settings.saveRecordings {
            entry.audioFileName = RecordingStore.save(audio, sidecar: .init(
                id: "", createdAt: entry.createdAt, durationSeconds: audio.duration, engine: "parakeet",
                draft: draft, model: settings.effectiveModelID, mode: mode.rawValue,
                vocabulary: settings.vocabulary, cleaned: cleaned, cleanupError: errorMessage,
                processingNote: processingNote
            ))
        }
        if settings.keepHistory { DictationEntry.insert(entry, into: modelContext) }

        finish(.init(text: cleaned ?? draft, message: notice ?? (settings.showProcessingDetails ? processingNote : nil)))
    }

    private func nothingHeard(interrupted: Bool) {
        finish(.init(message: interrupted
            ? "Recording was interrupted before any speech was heard."
            : "Didn't catch anything. Try again?"))
    }

    private func finish(_ outcome: Outcome) {
        phase = .idle
        onFinish?(outcome)
    }

    private static func seconds(_ duration: Duration) -> String {
        let s = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: s < 1 ? "%.2fs" : "%.1fs", s)
    }
}
