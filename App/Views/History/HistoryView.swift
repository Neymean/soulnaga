import SwiftUI
import SwiftData

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ReadingProgress.updatedAt, order: .reverse) private var all: [ReadingProgress]
    @State private var confirmClear = false

    /// Последняя прочитанная глава каждой манги.
    private var latestPerManga: [ReadingProgress] {
        var seen = Set<String>()
        return all.filter { seen.insert($0.mangaKey).inserted }
    }

    var body: some View {
        Group {
            if all.isEmpty {
                ContentUnavailableView("История пуста", systemImage: "clock",
                                       description: Text("Здесь появятся главы, которые вы читали."))
            } else {
                List {
                    ForEach(latestPerManga) { item in
                        NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.mangaSummary)) {
                            HStack(spacing: 12) {
                                CoverImage(url: item.mangaSummary.coverURL, sourceID: item.sourceID)
                                    .frame(width: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.mangaTitle)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text(item.chapterTitle)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if item.isRead {
                                            Text("прочитано")
                                        } else if item.pageCount > 0 {
                                            Text("стр. \(item.page + 1)/\(item.pageCount)")
                                        }
                                        Text(item.updatedAt, format: .relative(presentation: .named))
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                deleteHistory(mangaKey: item.mangaKey)
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("История")
        .toolbar {
            if !all.isEmpty {
                Button("Очистить") { confirmClear = true }
            }
        }
        .confirmationDialog("Удалить всю историю и прогресс чтения?", isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) {
                for item in all { context.delete(item) }
                try? context.save()
            }
        }
    }

    private func deleteHistory(mangaKey: String) {
        for item in all where item.mangaKey == mangaKey {
            context.delete(item)
        }
        try? context.save()
    }
}
