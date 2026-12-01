import Foundation

/// Любой источник манги: сайт с API, локальные файлы, в будущем — расширения.
protocol MangaSource: AnyObject {
    var id: String { get }
    var name: String { get }
    var subtitle: String { get }
    var iconSystemName: String { get }

    /// Каталог или поиск. `query == nil` — популярное. `page` начинается с 0.
    func browse(query: String?, page: Int) async throws -> SearchResult
    func details(for manga: MangaSummary) async throws -> MangaDetails
    /// Главы в порядке «новые сверху».
    func chapters(for manga: MangaSummary) async throws -> [Chapter]
    /// URL страниц (https:// или file://) по порядку.
    func pages(for chapter: Chapter) async throws -> [URL]
}

final class SourceRegistry {
    static let shared = SourceRegistry()

    let sources: [any MangaSource]

    private init() {
        sources = [LocalSource.shared, MangaDexSource()]
    }

    func source(id: String) -> (any MangaSource)? {
        sources.first { $0.id == id }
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
