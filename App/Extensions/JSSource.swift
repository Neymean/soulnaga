import Foundation

/// Источник, реализованный JS-расширением.
final class JSSource: MangaSource {
    let manifest: ExtensionManifest
    private let runtime: JSRuntime
    private let envProvider: () -> [String: Any]

    var id: String { manifest.id }
    var name: String { manifest.name }
    var subtitle: String { manifest.description ?? "Расширение · v\(manifest.version)" }
    var iconSystemName: String { manifest.icon ?? "puzzlepiece.extension" }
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

    /// Настройки, которые видит расширение в глобальной переменной `env`.
    static func defaultEnv() -> [String: Any] {
        [
            "languages": AppSettings.mangaDexLanguages,
            "showAdult": AppSettings.showAdult,
            "dataSaver": AppSettings.dataSaver,
            "appVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
        ]
    }

    private func call<T: Decodable>(_ method: String, _ args: [String: Any]) async throws -> T {
        try await runtime.call(method, args: args, env: envProvider())
    }

    private func mangaArgs(_ manga: MangaSummary) -> [String: Any] {
        ["id": manga.id, "title": manga.title, "cover": manga.coverURL?.absoluteString ?? NSNull()]
    }

    private func summary(_ item: JSMangaItem) -> MangaSummary {
        MangaSummary(id: item.id, sourceID: id, title: item.title, coverURL: item.cover.flatMap(URL.init(string:)))
    }

    // MARK: - MangaSource

    func browse(query: String?, page: Int) async throws -> SearchResult {
        let result: JSBrowseResult = try await call("browse", ["query": query ?? NSNull(), "page": page])
        return SearchResult(items: result.items.map(summary), hasMore: result.hasMore ?? false)
    }

    func details(for manga: MangaSummary) async throws -> MangaDetails {
        let d: JSDetails = try await call("details", mangaArgs(manga))
        let summary = MangaSummary(
            id: manga.id,
            sourceID: id,
            title: d.title ?? manga.title,
            coverURL: d.cover.flatMap(URL.init(string:)) ?? manga.coverURL
        )
        return MangaDetails(
            summary: summary,
            description: d.description,
            authors: d.authors ?? [],
            status: PublicationStatus(rawValue: d.status ?? "") ?? .unknown,
            tags: d.tags ?? []
        )
    }

    func chapters(for manga: MangaSummary) async throws -> [Chapter] {
        let list: [JSChapter] = try await call("chapters", mangaArgs(manga))
        let chapters = list.map { c in
            Chapter(
                id: c.id,
                sourceID: id,
                mangaID: manga.id,
                number: c.number,
                volume: c.volume,
                title: c.title,
                language: c.lang,
                scanlator: c.scanlator,
                publishedAt: c.date.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }
        return Chapter.sortedDescending(chapters)
    }

    func pages(for chapter: Chapter) async throws -> [PageRef] {
        let list: [JSPage] = try await call("pages", [
            "id": chapter.id,
            "mangaId": chapter.mangaID,
            "number": chapter.number ?? NSNull(),
        ])
        let defaults = imageHeaders
        let pages = list.compactMap { page -> PageRef? in
            guard let url = URL(string: page.url) else { return nil }
            return PageRef(url: url, headers: defaults.merging(page.headers ?? [:]) { _, new in new })
        }
        if pages.isEmpty { throw SourceError.noPages }
        return pages
    }
}
