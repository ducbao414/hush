import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Query(sort: \DictationEntry.createdAt, order: .reverse) private var entries: [DictationEntry]
    @State private var copiedID: PersistentIdentifier?

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "No dictations yet",
                        systemImage: "waveform",
                        description: Text("Your last \(DictationEntry.historyLimit) dictations show up here.")
                    )
                } else {
                    List {
                        ForEach(entries) { entry in
                            row(entry)
                        }
                        .onDelete(perform: delete)
                    }
                }
            }
            .navigationTitle("History")
            .toolbar {
                if !entries.isEmpty { EditButton() }
            }
            .sensoryFeedback(.success, trigger: copiedID)
        }
    }

    private func row(_ entry: DictationEntry) -> some View {
        Button {
            UIPasteboard.general.string = entry.bestText
            withAnimation { copiedID = entry.persistentModelID }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.bestText)
                    .lineLimit(4)
                    .foregroundStyle(.primary)
                if settings.showProcessingDetails, let note = entry.processingNote {
                    Text(note)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(entry.createdAt, format: .relative(presentation: .named))
                    if entry.audioFileName != nil {
                        Image(systemName: "waveform")
                    }
                    if entry.cleaned == nil {
                        Text("·")
                        Text(entry.errorMessage == nil ? "Raw" : "Raw (cleanup failed)")
                    }
                    Spacer()
                    if copiedID == entry.persistentModelID {
                        Label("Copied", systemImage: "checkmark")
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        .contextMenu {
            if let cleaned = entry.cleaned {
                Button("Copy cleaned", systemImage: "doc.on.doc") { UIPasteboard.general.string = cleaned }
            }
            Button("Copy raw", systemImage: "text.alignleft") { UIPasteboard.general.string = entry.raw }
            ShareLink(item: entry.bestText)
            if let name = entry.audioFileName, let url = RecordingStore.url(forFileName: name) {
                ShareLink(item: url) { Label("Share recording", systemImage: "waveform") }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                if let name = entry.audioFileName { RecordingStore.delete(fileName: name) }
                context.delete(entry)
                try? context.save()
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            if let name = entries[index].audioFileName { RecordingStore.delete(fileName: name) }
            context.delete(entries[index])
        }
        try? context.save()
    }
}
