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

@MainActor
struct ReinstallTests {
    @Test func freshInstallForgetsKeychainButUpgradeKeepsIt() throws {
        let suite = "hush.tests.reinstall.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); KeychainStore.set(nil, for: .geminiAPIKey) }

        // Upgrade from a build before the marker: setup flag present → key kept.
        KeychainStore.set("old-key", for: .geminiAPIKey)
        defaults.set(true, forKey: "hasCompletedSetup")
        AppSettings.forgetKeychainAfterReinstall(defaults)
        #expect(KeychainStore.string(for: .geminiAPIKey) == "old-key")

        // Reinstall: UserDefaults wiped, Keychain survived → key forgotten, once.
        defaults.removePersistentDomain(forName: suite)
        AppSettings.forgetKeychainAfterReinstall(defaults)
        #expect(KeychainStore.string(for: .geminiAPIKey) == nil)
        KeychainStore.set("new-key", for: .geminiAPIKey)
        AppSettings.forgetKeychainAfterReinstall(defaults)
        #expect(KeychainStore.string(for: .geminiAPIKey) == "new-key")
    }
}
