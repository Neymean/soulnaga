import Foundation
import Observation

/// Ссылка на картинку страницы: URL и заголовки (например Referer).
struct PageRef: Hashable {
    let url: URL
    var headers: [String: String] = [:]
}

/// Общее для любого каталога (манга, аниме): поиск и карточка тайтла.
protocol CatalogSource: AnyObject {
    var id: String { get }
    var name: String { get }
    var subtitle: String { get }
    var iconSystemName: String { get }
    /// Заголовки по умолчанию для картинок этого источника.
    var imageHeaders: [String: String] { get }
    /// Страница входа на сайт (если источнику нужен аккаунт).
    var loginURL: URL? { get }

    /// Каталог или поиск. `query == nil` — популярное. `page` начинается с 0.
    func browse(query: String?, page: Int) async throws -> SearchResult
    func details(for manga: MangaSummary) async throws -> MangaDetails
}

extension CatalogSource {
    var imageHeaders: [String: String] { [:] }
    var loginURL: URL? { nil }
}

/// Источник манги: локальные файлы или JS-расширение.
protocol MangaSource: CatalogSource {
    /// Главы в порядке «новые сверху».
    func chapters(for manga: MangaSummary) async throws -> [Chapter]
    /// Страницы по порядку.
    func pages(for chapter: Chapter) async throws -> [PageRef]
}

/// Источник аниме (JS-расширение с type = "anime").
protocol AnimeSource: CatalogSource {
    /// Серии в любом порядке (экран сам отсортирует).
    func episodes(for anime: MangaSummary) async throws -> [Episode]
    /// `variant` — id озвучки/субтитров из `StreamSet.variants`; nil — на выбор источника.
    func streams(for episode: Episode, variant: String?) async throws -> StreamSet
}

extension AnimeSource {
    func streams(for episode: Episode) async throws -> StreamSet {
        try await streams(for: episode, variant: nil)
    }
}

/// Список доступных источников: локальные файлы + установленные расширения.
@Observable
final class SourceRegistry {
    static let shared = SourceRegistry()

    private(set) var sources: [any MangaSource] = []
    private(set) var animeSources: [any AnimeSource] = []
    private(set) var loadErrors: [String: String] = [:]

    private init() {
        reload()
    }

    /// Пересоздаёт источники после установки/удаления расширений.
    func reload() {
        var list: [any MangaSource] = [LocalSource.shared]
        var anime: [any AnimeSource] = []
        var errors: [String: String] = [:]
        let manager = ExtensionManager.shared

        for manifest in manager.installed {
            do {
                let script = try String(contentsOf: manager.scriptURL(for: manifest.id), encoding: .utf8)
                switch manifest.type ?? "manga" {
                case "anime": anime.append(try JSAnimeSource(manifest: manifest, script: script))
                case "manga": list.append(try JSSource(manifest: manifest, script: script))
                default: errors[manifest.id] = "Неизвестный тип расширения: \(manifest.type ?? "")"
                }
            } catch {
                errors[manifest.id] = error.localizedDescription
            }
        }
        sources = list
        animeSources = anime
        loadErrors = errors
    }

    func source(id: String) -> (any MangaSource)? {
        sources.first { $0.id == id }
    }

    func animeSource(id: String) -> (any AnimeSource)? {
        animeSources.first { $0.id == id }
    }

    func catalog(id: String) -> (any CatalogSource)? {
        source(id: id) ?? animeSource(id: id)
    }

    /// Картинка с заголовками источника (для обложек).
    func imageRef(_ url: URL?, sourceID: String) -> PageRef? {
        guard let url else { return nil }
        return PageRef(url: Self.migrateLegacyHost(url), headers: catalog(id: sourceID)?.imageHeaders ?? [:])
    }

    /// Сайты, которые переехали: старые ссылки на обложки из библиотеки и истории
    /// перенаправляем на новый домен.
    static let legacyHosts: [String: String] = [
        "smotret-anime.ru": "smotret-anime.com",
        "anime365.ru": "smotret-anime.com",
    ]

    static func migrateLegacyHost(_ url: URL) -> URL {
        guard let host = url.host, let newHost = legacyHosts[host],
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.host = newHost
        return components.url ?? url
    }

    /// Все источники одного вида.
    func catalogs(of kind: ContentKind) -> [any CatalogSource] {
        switch kind {
        case .manga: return sources.map { $0 as any CatalogSource }
        case .anime: return animeSources.map { $0 as any CatalogSource }
        }
    }

    /// Вид контента источника (для библиотеки и истории).
    func kind(ofSourceID id: String) -> ContentKind {
        animeSource(id: id) != nil ? .anime : .manga
    }
}

enum SourceError: LocalizedError {
    case notFound
    case noPages

    var errorDescription: String? {
        switch self {
        case .notFound: return "Не найдено"
        case .noPages: return "В главе нет страниц"
        }
    }
}

func isCancellation(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return false
}
