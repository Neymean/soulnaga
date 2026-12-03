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
    @State private var descriptionExpanded = false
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
            Section {
                header.listRowSeparator(.hidden)
            }

            if let errorText {
                Section {
                    ErrorBanner(message: errorText) { Task { await load() } }
                }
            }

            Section {
                if isLoading && episodes.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if episodes.isEmpty && errorText == nil {
                    Text("Серий пока нет.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(displayed, id: \.element.id) { item in
                    Button {
                        playerTarget = PlayerTarget(index: item.offset)
                    } label: {
                        EpisodeRow(episode: item.element, progress: progressByEpisode[item.element.id],
                                   sourceID: source.id)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        let watched = progressByEpisode[item.element.id]?.isWatched == true
                        Button {
                            WatchStore.setWatched(!watched, anime: summary, episode: item.element, in: context)
                        } label: {
                            Label(watched ? "Не просмотрено" : "Просмотрено",
                                  systemImage: watched ? "eye.slash" : "eye")
                        }
                        .tint(watched ? .gray : .blue)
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
                        Text("Серии: \(episodes.count)")
                        Spacer()
                        Button {
                            withAnimation { newestFirst.toggle() }
                        } label: {
                            Image(systemName: newestFirst ? "arrow.down" : "arrow.up")
                        }
                        .accessibilityLabel(newestFirst ? "Сначала новые" : "Сначала первые")
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleLibrary) {
                    Image(systemName: inLibrary ? "heart.fill" : "heart")
                }
                .accessibilityLabel(inLibrary ? "Убрать из библиотеки" : "Добавить в библиотеку")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $playerTarget) { target in
            PlayerView(source: source, anime: summary, episodes: episodes, startIndex: target.index)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                CoverImage(url: summary.coverURL, sourceID: source.id)
                    .frame(width: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary.title)
                        .font(.title3.bold())
                        .lineLimit(4)
                    if let status = details?.status, status != .unknown {
                        Label(status == .ongoing ? "Онгоинг" : status.localized, systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !episodes.isEmpty {
                        let watched = progress.filter(\.isWatched).count
                        Label("Просмотрено \(watched) из \(episodes.count)", systemImage: "eye")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Label(source.name, systemImage: source.iconSystemName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button(action: continueWatching) {
                    Label(continueTitle, systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(episodes.isEmpty)

                Button(action: toggleLibrary) {
                    Label(inLibrary ? "В библиотеке" : "В библиотеку",
                          systemImage: inLibrary ? "checkmark" : "plus")
                }
                .buttonStyle(.bordered)
            }

            if let description = details?.description, !description.isEmpty {
                Text(description)
                    .font(.callout)
                    .lineLimit(descriptionExpanded ? nil : 4)
                    .onTapGesture { withAnimation { descriptionExpanded.toggle() } }
            }

            if let tags = details?.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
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

    private var isWatched: Bool { progress?.isWatched == true }

    private var subtitle: String {
        var parts: [String] = []
        if let duration = episode.duration, duration > 0 { parts.append(DurationFormat.short(duration)) }
        if let date = episode.publishedAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                LoadedImage(page: SourceRegistry.shared.imageRef(episode.thumbnailURL, sourceID: sourceID),
                            targetWidth: 120) { image in
                    Image(uiImage: image).resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.15)
                }
                .frame(width: 120, height: 68)
                .clipped()

                if let progress, !progress.isWatched, progress.fraction > 0.01 {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(.tint)
                            .frame(width: geo.size.width * progress.fraction, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .frame(width: 120, height: 68)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(episode.displayTitle)
                    .font(.body)
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if isWatched {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isWatched ? 0.55 : 1)
        .contentShape(Rectangle())
    }
}
