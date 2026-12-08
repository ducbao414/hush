import Foundation
import SwiftData
import Testing
@testable import Hush

@MainActor @Suite struct HistoryTests {
    @Test func insertKeepsEntriesUnderLimit() throws {
        let container = try ModelContainer(for: DictationEntry.self, configurations: .init(isStoredInMemoryOnly: true))
        let context = container.mainContext
        for i in 0..<3 {
            DictationEntry.insert(DictationEntry(createdAt: .now.addingTimeInterval(Double(i)), raw: "e\(i)", cleaned: nil, mode: .off), into: context)
        }
        #expect(try context.fetchCount(FetchDescriptor<DictationEntry>()) == 3)
    }

    @Test func insertTrimsOldestBeyondLimit() throws {
        let container = try ModelContainer(for: DictationEntry.self, configurations: .init(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let base = Date.now
        for i in 0..<(DictationEntry.historyLimit + 5) {
            DictationEntry.insert(DictationEntry(createdAt: base.addingTimeInterval(Double(i)), raw: "e\(i)", cleaned: nil, mode: .off), into: context)
        }
        let remaining = try context.fetch(FetchDescriptor<DictationEntry>(sortBy: [SortDescriptor(\.createdAt)]))
        #expect(remaining.count == DictationEntry.historyLimit)
        #expect(remaining.first?.raw == "e5") // the 5 oldest were removed
    }
}
