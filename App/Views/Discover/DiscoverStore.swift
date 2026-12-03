import Foundation
import Observation

/// Состояние загрузки одной подборки.
enum LoadState {
    case idle
    case loading
    case loaded([MangaSummary])
    case failed(String)

    var items: [MangaSummary] {
        if case .loaded(let items) = self { return items }
        return []
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

/// Кэш первых страниц каталогов, чтобы витрина не перезагружалась при каждом переключении вкладок.
@Observable
@MainActor
final class DiscoverStore {
    static let shared = DiscoverStore()

    private(set) var states: [String: LoadState] = [:]
    private var loadedAt: [String: Date] = [:]

    func state(for sourceID: String) -> LoadState {
        states[sourceID] ?? .idle
    }

    /// Загружает популярное, если ещё не загружено (или устарело больше чем на 30 минут).
    func loadIfNeeded(_ source: any CatalogSource) async {
        switch state(for: source.id) {
        case .loading:
            return
        case .loaded:
            if let date = loadedAt[source.id], Date().timeIntervalSince(date) < 30 * 60 { return }
        case .idle, .failed:
            break
        }
        await load(source)
    }

    func load(_ source: any CatalogSource) async {
        let id = source.id
        if case .loaded = state(for: id) {
            // Оставляем старые карточки на экране, пока грузятся новые.
        } else {
            states[id] = .loading
        }
        do {
            let result = try await source.browse(query: nil, page: 0)
            states[id] = .loaded(result.items)
            loadedAt[id] = Date()
        } catch {
            if isCancellation(error) {
                if case .loading = state(for: id) { states[id] = .idle }
            } else {
                states[id] = .failed(error.localizedDescription)
            }
        }
    }
}

/// Глобальный поиск: один запрос сразу во все источники.
@Observable
@MainActor
final class SearchModel {
    private(set) var results: [String: LoadState] = [:]
    private(set) var query = ""
    private var tasks: [Task<Void, Never>] = []

    func search(_ query: String, in sources: [any CatalogSource]) {
        cancel()
        self.query = query
        results = [:]
        guard !query.isEmpty else { return }
        for source in sources {
            let id = source.id
            results[id] = .loading
            tasks.append(Task { [weak self] in
                do {
                    let result = try await source.browse(query: query, page: 0)
                    guard !Task.isCancelled, self?.query == query else { return }
                    self?.results[id] = .loaded(result.items)
                } catch {
                    guard !Task.isCancelled, self?.query == query, !isCancellation(error) else { return }
                    self?.results[id] = .failed(error.localizedDescription)
                }
            })
        }
    }

    func cancel() {
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    var isSearching: Bool { results.values.contains { $0.isLoading } }

    var totalFound: Int { results.values.reduce(0) { $0 + $1.items.count } }
}
