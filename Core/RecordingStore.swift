import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Saved dictation audio + metadata for accuracy testing, in Application Support/Recordings.
enum RecordingStore {
    struct Sidecar: Codable {
        var id: String
        var createdAt: Date
        var durationSeconds: Double
        /// Which recognizer produced the draft (currently always "parakeet").
        var engine: String
        var draft: String
        /// The draft with numbers written as digits, when that changed it.
        var formatted: String? = nil
        var model: String
        var mode: String
        var vocabulary: [String]
        var cleaned: String?
        var cleanupError: String?
        /// Stages and timings, e.g. "4.2s audio → Parakeet 0.08s → gemini-3.5-flash-lite 1.9s".
        var processingNote: String? = nil
    }

    static var directory: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func newRecordingURL(date: Date = .now) -> URL {
        let stamp = date.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))
        return directory.appending(path: "hush-\(stamp)-\(UUID().uuidString.prefix(4)).wav")
    }

    static func url(forFileName name: String) -> URL? {
        let url = directory.appending(path: name)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Saves the recording as WAV plus a JSON sidecar; returns the audio file name.
    @discardableResult
    static func save(_ audio: RecordedAudio, sidecar: Sidecar) -> String? {
        let url = newRecordingURL(date: sidecar.createdAt)
        do {
            try AudioEncoder.writeWAV(audio, to: url)
        } catch {
            return nil
        }
        var sidecar = sidecar
        sidecar.id = url.deletingPathExtension().lastPathComponent
        writeSidecar(sidecar, nextTo: url)
        return url.lastPathComponent
    }

    static func writeSidecar(_ sidecar: Sidecar, nextTo audioURL: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sidecar) else { return }
        try? data.write(to: audioURL.deletingPathExtension().appendingPathExtension("json"), options: .atomic)
    }

    /// Deletes a recording's audio and sidecar.
    static func delete(fileName: String) {
        let audio = directory.appending(path: fileName)
        try? FileManager.default.removeItem(at: audio)
        try? FileManager.default.removeItem(at: audio.deletingPathExtension().appendingPathExtension("json"))
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func summary() -> (count: Int, bytes: Int64) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        let count = files.filter { $0.pathExtension == "wav" }.count
        let bytes = files.reduce(Int64(0)) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return (count, bytes)
    }

    /// Zips the Recordings folder (via NSFileCoordinator's `.forUploading`) into a temp file.
    static func exportArchive() throws -> URL {
        var coordinatorError: NSError?
        var result: Result<URL, Error> = .failure(CocoaError(.fileNoSuchFile))
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading, error: &coordinatorError) { zipURL in
            let name = "Hush-recordings-\(Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))).zip"
            let destination = URL.temporaryDirectory.appending(path: name)
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zipURL, to: destination)
                result = .success(destination)
            } catch {
                result = .failure(error)
            }
        }
        if let coordinatorError { throw coordinatorError }
        return try result.get()
    }
}

/// Lazily zips recordings when the share sheet asks for the file.
struct RecordingsArchive: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { _ in
            SentTransferredFile(try RecordingStore.exportArchive())
        }
    }
}
