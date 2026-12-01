import Foundation

/// Источник MangaDex через официальное публичное API.
/// Правила API: указывать MangaDex и группы-переводчики, не монетизировать их контент,
/// соблюдать лимит ~5 запросов в секунду.
final class MangaDexSource: MangaSource {
    static let sourceID = "mangadex"

    let id = MangaDexSource.sourceID
    let name = "MangaDex"
    let subtitle = "Сканлейты от групп-переводчиков · mangadex.org"
    let iconSystemName = "globe"

    private let apiBase = URL(string: "https://api.mangadex.org")!
    private let client: HTTPClient
    private let pageSize = 30
    /// MangaDex не отдаёт выдачу дальше offset + limit > 10 000.
    private let maxWindow = 10_000

    init(client: HTTPClient = .shared) {
        self.client = client
    }

    private var languages: [String] { AppSettings.mangaDexLanguages }

    private var contentRatings: [String] {
        AppSettings.showAdult ? ["safe", "suggestive", "erotica"] : ["safe", "suggestive"]
    }

    // MARK: - MangaSource

    func browse(query: String?, page: Int) async throws -> SearchResult {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(pageSize)),
            URLQueryItem(name: "offset", value: String(page * pageSize)),
            URLQueryItem(name: "includes[]", value: "cover_art"),
        ]
        items += contentRatings.map { URLQueryItem(name: "contentRating[]", value: $0) }
        items += languages.map { URLQueryItem(name: "availableTranslatedLanguage[]", value: $0) }

        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items.append(URLQueryItem(name: "title", value: query))
            items.append(URLQueryItem(name: "order[relevance]", value: "desc"))
        } else {
            items.append(URLQueryItem(name: "order[followedCount]", value: "desc"))
        }

        let url = try makeURL(path: "/manga", items: items)
        let response = try await client.decode(MangaDexDTO.ListResponse<MangaDexDTO.Manga>.self, from: url)
        let mangas = response.data.map { Self.makeSummary($0, languages: languages) }
        let loaded = response.offset + response.data.count
        let hasMore = !response.data.isEmpty
            && loaded < response.total
            && loaded + pageSize <= maxWindow
        return SearchResult(items: mangas, hasMore: hasMore)
    }

    func details(for manga: MangaSummary) async throws -> MangaDetails {
        let url = try makeURL(path: "/manga/\(manga.id)", items: [
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist"),
        ])
        let response = try await client.decode(MangaDexDTO.EntityResponse<MangaDexDTO.Manga>.self, from: url)
        return Self.makeDetails(response.data, languages: languages)
    }

    func chapters(for manga: MangaSummary) async throws -> [Chapter] {
        var result: [Chapter] = []
        var offset = 0
        let limit = 500

        while true {
            var items: [URLQueryItem] = [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "includes[]", value: "scanlation_group"),
                URLQueryItem(name: "order[volume]", value: "desc"),
                URLQueryItem(name: "order[chapter]", value: "desc"),
            ]
            items += languages.map { URLQueryItem(name: "translatedLanguage[]", value: $0) }
            items += ["safe", "suggestive", "erotica", "pornographic"].map {
                URLQueryItem(name: "contentRating[]", value: $0)
            }

            let url = try makeURL(path: "/manga/\(manga.id)/feed", items: items)
            let response = try await client.decode(MangaDexDTO.ListResponse<MangaDexDTO.Chapter>.self, from: url)
            result += response.data.compactMap { Self.makeChapter($0, mangaID: manga.id) }
            offset += response.data.count

            if response.data.isEmpty || offset >= response.total || offset + limit > maxWindow {
                break
            }
        }
        return Chapter.sortedDescending(result)
    }

    func pages(for chapter: Chapter) async throws -> [URL] {
        let url = try makeURL(path: "/at-home/server/\(chapter.id)", items: [])
        let response = try await client.decode(MangaDexDTO.AtHome.self, from: url)
        let pages = Self.pageURLs(from: response, dataSaver: AppSettings.dataSaver)
        if pages.isEmpty { throw SourceError.noPages }
        return pages
    }

    // MARK: - Маппинг (static — чтобы удобно тестировать)

    private func makeURL(path: String, items: [URLQueryItem]) throws -> URL {
        var components = URLComponents(url: apiBase.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = items.isEmpty ? nil : items
        guard let url = components?.url else { throw HTTPError.invalidURL }
        return url
    }

    static func title(of attributes: MangaDexDTO.MangaAttributes, languages: [String]) -> String {
        // Языки по приоритету: для каждого сначала основной заголовок,
        // потом альтернативные (русское название обычно лежит в altTitles).
        for lang in languages {
            if let t = attributes.title.value(preferring: [lang]) { return t }
            if let t = attributes.altTitles?.lazy.compactMap({ $0.value(preferring: [lang]) }).first {
                return t
            }
        }
        // 3) что угодно
        return attributes.title.best(preferring: languages) ?? "Без названия"
    }

    static func coverURL(mangaID: String, relationships: [MangaDexDTO.Relationship]) -> URL? {
        guard let fileName = relationships.first(where: { $0.type == "cover_art" })?.attributes?.fileName else {
            return nil
        }
        return URL(string: "https://uploads.mangadex.org/covers/\(mangaID)/\(fileName).256.jpg")
    }

    static func makeSummary(_ manga: MangaDexDTO.Manga, languages: [String]) -> MangaSummary {
        MangaSummary(
            id: manga.id,
            sourceID: sourceID,
            title: title(of: manga.attributes, languages: languages),
            coverURL: coverURL(mangaID: manga.id, relationships: manga.relationships)
        )
    }

    static func makeDetails(_ manga: MangaDexDTO.Manga, languages: [String]) -> MangaDetails {
        let people = manga.relationships
            .filter { $0.type == "author" || $0.type == "artist" }
            .compactMap { $0.attributes?.name }
        var uniquePeople: [String] = []
        for person in people where !uniquePeople.contains(person) { uniquePeople.append(person) }

        return MangaDetails(
            summary: makeSummary(manga, languages: languages),
            description: manga.attributes.description?.best(preferring: languages),
            authors: uniquePeople,
            status: PublicationStatus(rawValue: manga.attributes.status ?? "") ?? .unknown,
            tags: (manga.attributes.tags ?? []).compactMap { $0.attributes.name.best(preferring: languages) }
        )
    }

    private static let isoFormatter = ISO8601DateFormatter()

    /// nil — если глава только на внешнем сайте (externalUrl) или без страниц.
    static func makeChapter(_ dto: MangaDexDTO.Chapter, mangaID: String) -> Chapter? {
        let a = dto.attributes
        if let external = a.externalUrl, !external.isEmpty { return nil }
        if let pages = a.pages, pages == 0 { return nil }

        let number = a.chapter.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        let group = dto.relationships.first { $0.type == "scanlation_group" }?.attributes?.name

        return Chapter(
            id: dto.id,
            sourceID: sourceID,
            mangaID: mangaID,
            number: number,
            volume: a.volume,
            title: a.title,
            language: a.translatedLanguage,
            scanlator: group,
            publishedAt: a.publishAt.flatMap { isoFormatter.date(from: $0) }
        )
    }

    static func pageURLs(from atHome: MangaDexDTO.AtHome, dataSaver: Bool) -> [URL] {
        let folder = dataSaver ? "data-saver" : "data"
        let files = dataSaver ? atHome.chapter.dataSaver : atHome.chapter.data
        return files.compactMap { URL(string: "\(atHome.baseUrl)/\(folder)/\(atHome.chapter.hash)/\($0)") }
    }
}
