import SwiftUI
import SwiftData

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ReadingProgress.updatedAt, order: .reverse) private var reading: [ReadingProgress]
    @Query(sort: \WatchProgress.updatedAt, order: .reverse) private var watching: [WatchProgress]
    @AppStorage("history.kind") private var kindRaw = ContentKind.manga.rawValue
    @State private var confirmClear = false

    private var kind: ContentKind { ContentKind(rawValue: kindRaw) ?? .manga }

    /// Последняя глава каждой манги.
    private var latestReading: [ReadingProgress] {
        var seen = Set<String>()
        return reading.filter { seen.insert($0.mangaKey).inserted }
    }

    /// Последняя серия каждого аниме.
    private var latestWatching: [WatchProgress] {
        var seen = Set<String>()
        return watching.filter { seen.insert($0.animeKey).inserted }
    }

    private var isEmpty: Bool { kind == .manga ? reading.isEmpty : watching.isEmpty }

    var body: some View {
        List {
            Picker("Раздел", selection: $kindRaw) {
                ForEach(ContentKind.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            if isEmpty {
                EmptyStateView(systemImage: "clock",
                               title: "История пуста",
                               message: kind == .manga
                                   ? "Здесь появятся главы, которые вы читали."
                                   : "Здесь появятся серии, которые вы смотрели.",
                               gradient: kind.gradient)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if kind == .manga {
                ForEach(latestReading) { item in
                    NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.mangaSummary)) {
                        HistoryRow(title: item.mangaTitle,
                                   subtitle: item.chapterTitle,
                                   coverURL: item.mangaSummary.coverURL,
                                   sourceID: item.sourceID,
                                   date: item.updatedAt,
                                   status: item.isRead ? "прочитано" : (item.pageCount > 0 ? "стр. \(item.page + 1) из \(item.pageCount)" : nil),
                                   progress: item.isRead ? 1 : (item.pageCount > 0 ? Double(item.page + 1) / Double(item.pageCount) : nil))
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions {
                        Button(role: .destructive) {
                            deleteReading(mangaKey: item.mangaKey)
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
            } else {
                ForEach(latestWatching) { item in
                    NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.animeSummary)) {
                        HistoryRow(title: item.animeTitle,
                                   subtitle: item.episodeTitle,
                                   coverURL: item.animeSummary.coverURL,
                                   sourceID: item.sourceID,
                                   date: item.updatedAt,
                                   status: item.isWatched ? "просмотрено" : (item.duration > 0 ? "\(DurationFormat.clock(item.position)) из \(DurationFormat.clock(item.duration))" : nil),
                                   progress: item.isWatched ? 1 : item.fraction)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions {
                        Button(role: .destructive) {
                            deleteWatching(animeKey: item.animeKey)
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle("История")
        .toolbar {
            if !isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Очистить") { confirmClear = true }
                }
            }
        }
        .mainToolbar(showExtensions: false)
        .confirmationDialog(kind == .manga ? "Удалить всю историю чтения?" : "Удалить всю историю просмотра?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) {
                if kind == .manga {
                    for item in reading { context.delete(item) }
                } else {
                    for item in watching { context.delete(item) }
                }
                try? context.save()
            }
        }
    }

    private func deleteReading(mangaKey: String) {
        for item in reading where item.mangaKey == mangaKey { context.delete(item) }
        try? context.save()
    }

    private func deleteWatching(animeKey: String) {
        for item in watching where item.animeKey == animeKey { context.delete(item) }
        try? context.save()
    }
}

private struct HistoryRow: View {
    let title: String
    let subtitle: String
    let coverURL: URL?
    let sourceID: String
    let date: Date
    let status: String?
    let progress: Double?

    var body: some View {
        HStack(spacing: 14) {
            CoverImage(url: coverURL, sourceID: sourceID, title: title, cornerRadius: 10, targetWidth: 200)
                .frame(width: 62)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let status {
                        Text(status)
                        Text("·")
                    }
                    Text(date, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                if let progress, progress > 0.01 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.surfaceHighlight)
                            Capsule().fill(Theme.gradient)
                                .frame(width: max(4, geo.size.width * min(progress, 1)))
                        }
                    }
                    .frame(height: 4)
                    .padding(.top, 2)
                }
            }
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
