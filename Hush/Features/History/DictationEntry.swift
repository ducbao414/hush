import Foundation
import SwiftData

@Model
final class DictationEntry {
    var createdAt: Date
    var raw: String
    /// Nil when cleanup was off or failed.
    var cleaned: String?
    var modeRaw: String
    var errorMessage: String?
    /// File name in RecordingStore, when "Save recordings" was on.
    var audioFileName: String?
    /// Developer detail: stages and timings (nil for entries made before it existed).
    var processingNote: String?

    init(createdAt: Date = .now, raw: String, cleaned: String?, mode: CleanupMode, errorMessage: String? = nil) {
        self.createdAt = createdAt
        self.raw = raw
        self.cleaned = cleaned
        self.modeRaw = mode.rawValue
        self.errorMessage = errorMessage
    }

    var bestText: String { cleaned ?? raw }
    var mode: CleanupMode { CleanupMode(rawValue: modeRaw) ?? .off }

    static let historyLimit = 50

    /// Deletes every entry and the recordings linked to them.
    @MainActor
    static func deleteAll(in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<DictationEntry>())) ?? []
        for entry in all {
            if let name = entry.audioFileName { RecordingStore.delete(fileName: name) }
            context.delete(entry)
        }
        try? context.save()
    }

    /// Inserts `entry` and deletes everything beyond the newest `historyLimit`.
    @MainActor
    static func insert(_ entry: DictationEntry, into context: ModelContext) {
        context.insert(entry)
        try? context.save()
        // Trim in memory: `fetchOffset` is unreliable here (it returned *every* row, wiping history).
        let newestFirst = (try? context.fetch(
            FetchDescriptor<DictationEntry>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []
        let overflow = newestFirst.dropFirst(historyLimit)
        guard !overflow.isEmpty else { return }
        for old in overflow {
            if let name = old.audioFileName { RecordingStore.delete(fileName: name) }
            context.delete(old)
        }
        try? context.save()
    }
}
