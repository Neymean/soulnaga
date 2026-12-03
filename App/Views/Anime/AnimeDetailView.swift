import SwiftUI
import SwiftData

struct PlayerTarget: Identifiable {
    let id = UUID()
    /// Индекс в массиве серий по возрастанию.
    let index: Int
}

struct AnimeDetailView: View {
    let source: any AnimeSource
    let anime: MangaSummary

    @Environment(\.modelContext) private var context
    @Query private var libraryMatches: [LibraryItem]
    @Query private var progress: [WatchProgress]

    @State private var details: MangaDetails?
    /// По возрастанию номера.
    @State private var episodes: [Episode] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var newestFirst = false
    @State private var playerTarget: PlayerTarget?

    init(source: any AnimeSource, anime: MangaSummary) {
        self.source = source
        self.anime = anime
        let key = anime.key
        _libraryMatches = Query(filter: #Predicate<LibraryItem> { $0.key == key })
        _progress = Query(filter: #Predicate<WatchProgress> { $0.animeKey == key })
    }

    private var summary: MangaSummary { details?.summary ?? anime }
    private var inLibrary: Bool { !libraryMatches.isEmpty }

    private var progressByEpisode: [String: WatchProgress] {
        Dictionary(progress.map { ($0.episodeID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var displayed: [(offset: Int, element: Episode)] {
        let list = Array(episodes.enumerated()).map { (offset: $0.offset, element: $0.element) }
        return newestFirst ? list.reversed() : list
    }

    var body: some View {
        List {
            TitleHeader(summary: summary,
                        kind: .anime,
                        sourceName: source.name,
                        meta: metaItems,
                        primaryTitle: continueTitle,
                        primaryEnabled: !episodes.isEmpty,
                        primaryAction: continueWatching,
                        inLibrary: inLibrary,
                        toggleLibrary: toggleLibrary,
                        description: details?.description.flatMap { $0.isEmpty ? nil : AttributedString($0) },
                        tags: details?.tags ?? [])
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if let errorText {
                ErrorBanner(message: errorText) { Task { await load() } }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            Section {
                if isLoading && episodes.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if episodes.isEmpty && errorText == nil {
                    Text("Серий пока нет.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(displayed, id: \.element.id) { item in
                    Button {
                        playerTarget = PlayerTarget(index: item.offset)
                    } label: {
                        EpisodeRow(episode: item.element, progress: progressByEpisode[item.element.id],
                                   sourceID: source.id,
                                   isNext: !progress.isEmpty && continueIndex == item.offset)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing) {
                        let watched = progressByEpisode[item.element.id]?.isWatched == true
                        Button {
                            WatchStore.setWatched(!watched, anime: summary, episode: item.element, in: context)
                        } label: {
                            Label(watched ? "Не просмотрено" : "Просмотрено",
                                  systemImage: watched ? "eye.slash" : "eye")
                        }
                        .tint(watched ? .gray : Theme.violet)
                    }
                    .contextMenu {
                        Button {
                            markWatched(upTo: item.offset)
                        } label: {
                            Label("Отметить эту и предыдущие просмотренными", systemImage: "checkmark.circle")
                        }
                    }
                }
            } header: {
                if !episodes.isEmpty {
                    HStack {
                        Text("Серии")
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                        Text("\(episodes.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            withAnimation { newestFirst.toggle() }
                        } label: {
                            Label(newestFirst ? "С последней" : "С первой",
                                  systemImage: "arrow.up.arrow.down")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .textCase(nil)
                    .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $playerTarget) { target in
            PlayerView(source: source, anime: summary, episodes: episodes, startIndex: target.index)
        }
    }

    private var metaItems: [(icon: String, text: String)] {
        var items: [(icon: String, text: String)] = []
        if let status = details?.status, status != .unknown {
            items.append(("clock", status == .ongoing ? "Онгоинг" : "Вышло"))
        }
        if !episodes.isEmpty {
            let watched = progress.filter(\.isWatched).count
            items.append(("eye", watched > 0 ? "\(watched) из \(episodes.count)" : "\(episodes.count) сер."))
        }
        return items
    }

    // MARK: - Логика

    /// Серия, с которой продолжить: последняя открытая (если не досмотрена) или следующая за ней.
    private var continueIndex: Int? {
        guard !episodes.isEmpty else { return nil }
        guard let latest = progress.max(by: { $0.updatedAt < $1.updatedAt }),
              let index = episodes.firstIndex(where: { $0.id == latest.episodeID }) else { return 0 }
        if latest.isWatched && index + 1 < episodes.count { return index + 1 }
        return index
    }

    private var continueTitle: String {
        guard let index = continueIndex else { return "Смотреть" }
        let episode = episodes[index]
        let numberText = episode.number.map { "серия \(Chapter.format($0))" } ?? episode.displayTitle
        return progress.isEmpty ? "Смотреть: \(numberText)" : "Продолжить: \(numberText)"
    }

    private func continueWatching() {
        guard let index = continueIndex else { return }
        playerTarget = PlayerTarget(index: index)
    }

    private func toggleLibrary() {
        if let item = libraryMatches.first {
            context.delete(item)
        } else {
            context.insert(LibraryItem(summary: summary))
        }
        try? context.save()
    }

    private func markWatched(upTo index: Int) {
        for episode in episodes[...index] {
            WatchStore.upsert(anime: summary, episode: episode, in: context).isWatched = true
        }
        try? context.save()
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            async let detailsTask = source.details(for: anime)
            async let episodesTask = source.episodes(for: anime)
            let (loadedDetails, loadedEpisodes) = try await (detailsTask, episodesTask)
            details = loadedDetails
            episodes = loadedEpisodes
            libraryMatches.first?.update(from: loadedDetails.summary)
        } catch {
            if !isCancellation(error) { errorText = error.localizedDescription }
        }
        isLoading = false
    }
}

struct EpisodeRow: View {
    let episode: Episode
    let progress: WatchProgress?
    let sourceID: String
    var isNext = false

    private var isWatched: Bool { progress?.isWatched == true }

    private var subtitle: String {
        var parts: [String] = []
        if let duration = episode.duration, duration > 0 { parts.append(DurationFormat.short(duration)) }
        if let date = episode.publishedAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private var numberText: String {
        episode.number.map { Chapter.format($0) } ?? "•"
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                if episode.thumbnailURL != nil {
                    RemoteImage(url: episode.thumbnailURL, sourceID: sourceID, targetWidth: 260)
                } else {
                    LinearGradient(colors: [Theme.violet.opacity(0.55), Theme.accent.opacity(0.35)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            Text(numberText)
                                .font(.system(size: 26, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                }

                Image(systemName: isWatched ? "checkmark.circle.fill" : "play.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let progress, !progress.isWatched, progress.fraction > 0.01 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.5))
                            Rectangle().fill(Theme.animeGradient)
                                .frame(width: geo.size.width * progress.fraction)
                        }
                    }
                    .frame(height: 4)
                }
            }
            .frame(width: 128, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if isNext {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.animeGradient, lineWidth: 2)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(episode.displayTitle)
                    .font(.subheadline.weight(isNext ? .bold : .semibold))
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if isNext {
                    Text("Продолжить")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.animeGradient)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .opacity(isWatched ? 0.5 : 1)
        .contentShape(Rectangle())
    }
}
