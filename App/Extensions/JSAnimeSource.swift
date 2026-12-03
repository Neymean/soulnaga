import Foundation

/// Аниме-источник на JS-расширении (manifest.type == "anime").
/// Контракт скрипта: browse, details, episodes({id}), streams({id, animeId, number}).
final class JSAnimeSource: AnimeSource {
    let manifest: ExtensionManifest
    private let runtime: JSRuntime
    private let envProvider: () -> [String: Any]

    var id: String { manifest.id }
    var name: String { manifest.name }
    var subtitle: String { manifest.description ?? "Расширение · v\(manifest.version)" }
    var iconSystemName: String { manifest.icon ?? "play.tv" }
    var imageHeaders: [String: String] { manifest.imageHeaders ?? [:] }
    var loginURL: URL? { manifest.loginURL.flatMap(URL.init(string:)) }

    init(manifest: ExtensionManifest,
         script: String,
         transport: HTTPTransport = URLSessionTransport(),
         envProvider: @escaping () -> [String: Any] = JSSource.defaultEnv) throws {
        self.manifest = manifest
        self.envProvider = envProvider
        self.runtime = try JSRuntime(name: manifest.id, script: script, transport: transport)
    }

    private func call<T: Decodable>(_ method: String, _ args: [String: Any]) async throws -> T {
        try await runtime.call(method, args: args, env: envProvider())
    }

    private func animeArgs(_ anime: MangaSummary) -> [String: Any] {
        ["id": anime.id, "title": anime.title, "cover": anime.coverURL?.absoluteString ?? NSNull()]
    }

    func browse(query: String?, page: Int) async throws -> SearchResult {
        let result: JSBrowseResult = try await call("browse", ["query": query ?? NSNull(), "page": page])
        let items = result.items.map {
            MangaSummary(id: $0.id, sourceID: id, title: $0.title, coverURL: $0.cover.flatMap(URL.init(string:)))
        }
        return SearchResult(items: items, hasMore: result.hasMore ?? false)
    }

    func details(for anime: MangaSummary) async throws -> MangaDetails {
        let d: JSDetails = try await call("details", animeArgs(anime))
        let summary = MangaSummary(
            id: anime.id,
            sourceID: id,
            title: d.title ?? anime.title,
            coverURL: d.cover.flatMap(URL.init(string:)) ?? anime.coverURL
        )
        return MangaDetails(
            summary: summary,
            description: d.description,
            authors: d.authors ?? [],
            status: PublicationStatus(rawValue: d.status ?? "") ?? .unknown,
            tags: d.tags ?? []
        )
    }

    func episodes(for anime: MangaSummary) async throws -> [Episode] {
        let list: [JSEpisode] = try await call("episodes", animeArgs(anime))
        let episodes = list.map { e in
            Episode(
                id: e.id,
                sourceID: id,
                animeID: anime.id,
                number: e.number,
                title: e.title,
                thumbnailURL: e.thumbnail.flatMap(URL.init(string:)),
                duration: e.duration,
                publishedAt: e.date.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }
        return Episode.sortedAscending(episodes)
    }

    func streams(for episode: Episode, variant: String?) async throws -> StreamSet {
        let set: JSStreamSet = try await call("streams", [
            "id": episode.id,
            "animeId": episode.animeID,
            "number": episode.number ?? NSNull(),
            "variant": variant ?? NSNull(),
            "preferredVariant": AppSettings.preferredVariant(sourceID: id) ?? NSNull(),
        ])
        let streams = set.streams.compactMap { s -> VideoStream? in
            guard let url = URL(string: s.url) else { return nil }
            return VideoStream(url: url, quality: s.quality ?? "Авто", headers: s.headers ?? [:])
        }
        guard !streams.isEmpty else { throw AnimeError.noStreams }
        func range(_ skip: JSSkip?) -> SkipRange? {
            guard let skip, skip.stop > skip.start else { return nil }
            return SkipRange(start: skip.start, stop: skip.stop)
        }
        return StreamSet(
            streams: streams,
            opening: range(set.opening),
            ending: range(set.ending),
            variants: (set.variants ?? []).map { StreamVariant(id: $0.id, title: $0.title) },
            variantID: set.variant,
            subtitlesURL: set.subtitles.flatMap(URL.init(string:))
        )
    }
}

enum AnimeError: LocalizedError {
    case noStreams

    var errorDescription: String? {
        switch self {
        case .noStreams: return "Для этой серии нет видео"
        }
    }
}
