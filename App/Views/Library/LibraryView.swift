import SwiftUI
import SwiftData

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, title, added

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Недавно открытые"
        case .title: return "По названию"
        case .added: return "Недавно добавленные"
        }
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, manga, anime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Всё"
        case .manga: return "Манга"
        case .anime: return "Аниме"
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Query private var items: [LibraryItem]
    @Query(sort: \ReadingProgress.updatedAt, order: .reverse) private var reading: [ReadingProgress]
    @Query(sort: \WatchProgress.updatedAt, order: .reverse) private var watching: [WatchProgress]
    @AppStorage(AppSettings.Key.librarySort) private var sortRaw = LibrarySort.recent.rawValue
    @AppStorage("library.filter") private var filterRaw = LibraryFilter.all.rawValue

    @State private var showImporter = false
    @State private var isImporting = false
    @State private var importMessage: String?
    @State private var searchText = ""

    private var filter: LibraryFilter { LibraryFilter(rawValue: filterRaw) ?? .all }

    private var filteredItems: [LibraryItem] {
        let registry = SourceRegistry.shared
        var list = items.filter { item in
            switch filter {
            case .all: return true
            case .manga: return registry.kind(ofSourceID: item.sourceID) == .manga
            case .anime: return registry.kind(ofSourceID: item.sourceID) == .anime
            }
        }
        let needle = searchText.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(needle) }
        }
        switch LibrarySort(rawValue: sortRaw) ?? .recent {
        case .title:
            return list.sorted { NaturalSort.less($0.title, $1.title) }
        case .added:
            return list.sorted { $0.dateAdded > $1.dateAdded }
        case .recent:
            return list.sorted {
                ($0.lastReadAt ?? $0.dateAdded) > ($1.lastReadAt ?? $1.dateAdded)
            }
        }
    }

    /// Подпись под обложкой: где остановился.
    private var progressLabels: [String: String] {
        var labels: [String: String] = [:]
        for item in reading where labels[item.mangaKey] == nil {
            labels[item.mangaKey] = item.chapterTitle
        }
        for item in watching where labels[item.animeKey] == nil {
            labels[item.animeKey] = item.episodeNumber.map { "Серия \(Chapter.format($0))" } ?? item.episodeTitle
        }
        return labels
    }

    var body: some View {
        Group {
            if items.isEmpty {
                ScrollView {
                    emptyLibrary
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Фильтр", selection: $filterRaw) {
                            ForEach(LibraryFilter.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)

                        let list = filteredItems
                        if list.isEmpty {
                            EmptyStateView(systemImage: "line.3.horizontal.decrease.circle",
                                           title: "Ничего нет",
                                           message: searchText.isEmpty
                                               ? "В этом разделе библиотеки пока пусто."
                                               : "Нет тайтлов с таким названием.")
                                .frame(maxWidth: .infinity)
                        } else {
                            let labels = progressLabels
                            LazyVGrid(columns: mangaGridColumns, spacing: 20) {
                                ForEach(list) { item in
                                    NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.summary)) {
                                        MangaGridCell(title: item.title, coverURL: item.resolvedCoverURL,
                                                      sourceID: item.sourceID,
                                                      subtitle: labels[item.key] ?? sourceName(item.sourceID),
                                                      badge: filter == .all ? badge(for: item) : nil)
                                    }
                                    .buttonStyle(PressableStyle())
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            context.delete(item)
                                            try? context.save()
                                        } label: {
                                            Label("Убрать из библиотеки", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
                .searchable(text: $searchText, prompt: "Поиск в библиотеке")
            }
        }
        .themedBackground()
        .navigationTitle("Библиотека")
        .overlay {
            if isImporting {
                ProgressView("Импорт…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Сортировка", selection: $sortRaw) {
                        ForEach(LibrarySort.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Сортировка")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showImporter = true } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Импортировать файлы")
                NavigationLink(value: SettingsRoute()) { Image(systemName: "gearshape") }
                    .accessibilityLabel("Настройки")
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: LocalSource.importTypes,
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .alert("Импорт", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }

    private var emptyLibrary: some View {
        EmptyStateView(systemImage: "books.vertical.fill",
                       title: "Библиотека пуста",
                       message: "Нажмите ♡ на странице тайтла, и он появится здесь. Можно также импортировать свои CBZ/ZIP-файлы.") {
            VStack(spacing: 10) {
                Button { router.tab = .manga } label: {
                    Label("Найти мангу", systemImage: "book.pages.fill")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button { router.tab = .anime } label: {
                    Label("Найти аниме", systemImage: "play.tv.fill")
                }
                .buttonStyle(PrimaryButtonStyle(gradient: Theme.animeGradient))

                Button { showImporter = true } label: {
                    Label("Импортировать файлы", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func sourceName(_ id: String) -> String? {
        SourceRegistry.shared.catalog(id: id)?.name
    }

    private func badge(for item: LibraryItem) -> String? {
        SourceRegistry.shared.kind(ofSourceID: item.sourceID) == .anime ? "Аниме" : nil
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importMessage = error.localizedDescription
        case .success(let urls):
            isImporting = true
            Task {
                do {
                    let added = try await Task.detached(priority: .userInitiated) {
                        try LocalSource.shared.importItems(urls)
                    }.value
                    for manga in added where ProgressStore.libraryItem(forMangaKey: manga.key, in: context) == nil {
                        context.insert(LibraryItem(summary: manga))
                    }
                    try? context.save()
                    importMessage = added.isEmpty
                        ? "Не найдено подходящих файлов (нужны CBZ, ZIP или папки с картинками)."
                        : "Добавлено: \(added.count)"
                } catch {
                    importMessage = "Ошибка импорта: \(error.localizedDescription)"
                }
                isImporting = false
            }
        }
    }
}
