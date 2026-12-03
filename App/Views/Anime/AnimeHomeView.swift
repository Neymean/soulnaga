import SwiftUI
import SwiftData

/// Вкладка «Аниме»: продолжить просмотр + источники.
struct AnimeHomeView: View {
    @State private var registry = SourceRegistry.shared
    @Query(sort: \WatchProgress.updatedAt, order: .reverse) private var recent: [WatchProgress]

    /// Последняя серия по каждому тайтлу, не досмотренная до конца.
    private var continueItems: [WatchProgress] {
        var seen = Set<String>()
        var result: [WatchProgress] = []
        for item in recent where !seen.contains(item.animeKey) {
            seen.insert(item.animeKey)
            if !item.isWatched { result.append(item) }
            if result.count == 15 { break }
        }
        return result
    }

    var body: some View {
        List {
            if !continueItems.isEmpty {
                Section("Продолжить просмотр") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(continueItems) { item in
                                NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.animeSummary)) {
                                    ContinueCard(item: item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
            }

            Section {
                if registry.animeSources.isEmpty {
                    Text("Нет аниме-источников. Установите расширение в разделе «Расширения».")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(registry.animeSources, id: \.id) { source in
                    NavigationLink(value: SourceRoute(sourceID: source.id)) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                Text(source.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: source.iconSystemName)
                        }
                    }
                }
            } header: {
                Text("Источники")
            } footer: {
                Text("Озвучку делают команды энтузиастов. Поддерживайте их и легальные сервисы.")
            }

            Section {
                NavigationLink {
                    ExtensionsView()
                } label: {
                    Label("Расширения", systemImage: "puzzlepiece.extension")
                }
            }
        }
        .navigationTitle("Аниме")
    }
}

private struct ContinueCard: View {
    let item: WatchProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                CoverImage(url: item.coverURLString.flatMap(URL.init(string:)), sourceID: item.sourceID)
                ProgressView(value: item.fraction)
                    .tint(.white)
                    .padding(6)
                    .opacity(item.fraction > 0.01 ? 1 : 0)
            }
            .frame(width: 110)
            Text(item.animeTitle)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Text(item.episodeNumber.map { "Серия \(Chapter.format($0))" } ?? item.episodeTitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 110)
    }
}
