import Foundation
import Observation

/// Ссылка на картинку страницы: URL и заголовки (например Referer).
struct PageRef: Hashable {
    let url: URL
    var headers: [String: String] = [:]
}

/// Любой источник манги: локальные файлы или JS-расширение.
protocol MangaSource: AnyObject {
    var id: String { get }
    var name: String { get }
    var subtitle: String { get }
    var iconSystemName: String { get }
    /// Заголовки по умолчанию для картинок этого источника.
    var imageHeaders: [String: String] { get }

    /// Каталог или поиск. `query == nil` — популярное. `page` начинается с 0.
    func browse(query: String?, page: Int) async throws -> SearchResult
    func details(for manga: MangaSummary) async throws -> MangaDetails
    /// Главы в порядке «новые сверху».
    func chapters(for manga: MangaSummary) async throws -> [Chapter]
    /// Страницы по порядку.
    func pages(for chapter: Chapter) async throws -> [PageRef]
}

extension MangaSource {
    var imageHeaders: [String: String] { [:] }
}

/// Список доступных источников: локальные файлы + установленные расширения.
@Observable
final class SourceRegistry {
    static let shared = SourceRegistry()

    private(set) var sources: [any MangaSource] = []
    private(set) var loadErrors: [String: String] = [:]

    private init() {
        reload()
    }

    /// Пересоздаёт источники после установки/удаления расширений.
    func reload() {
        var list: [any MangaSource] = [LocalSource.shared]
        var errors: [String: String] = [:]
        let manager = ExtensionManager.shared

        for manifest in manager.installed where (manifest.type ?? "manga") == "manga" {
            do {
                let script = try String(contentsOf: manager.scriptURL(for: manifest.id), encoding: .utf8)
                list.append(try JSSource(manifest: manifest, script: script))
            } catch {
                errors[manifest.id] = error.localizedDescription
            }
        }
        sources = list
        loadErrors = errors
    }

    func source(id: String) -> (any MangaSource)? {
        sources.first { $0.id == id }
    }

    /// Картинка с заголовками источника (для обложек).
    func imageRef(_ url: URL?, sourceID: String) -> PageRef? {
        guard let url else { return nil }
        return PageRef(url: url, headers: source(id: sourceID)?.imageHeaders ?? [:])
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
