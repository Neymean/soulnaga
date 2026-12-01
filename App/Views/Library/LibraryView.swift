import SwiftUI
import SwiftData

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, title, added

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Недавно читал"
        case .title: return "По названию"
        case .added: return "Недавно добавленные"
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query private var items: [LibraryItem]
    @AppStorage(AppSettings.Key.librarySort) private var sortRaw = LibrarySort.recent.rawValue

    @State private var showImporter = false
    @State private var isImporting = false
    @State private var importMessage: String?

    private var sortedItems: [LibraryItem] {
        switch LibrarySort(rawValue: sortRaw) ?? .recent {
        case .title:
            return items.sorted { NaturalSort.less($0.title, $1.title) }
        case .added:
            return items.sorted { $0.dateAdded > $1.dateAdded }
        case .recent:
            return items.sorted {
                ($0.lastReadAt ?? $0.dateAdded) > ($1.lastReadAt ?? $1.dateAdded)
            }
        }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Библиотека пуста", systemImage: "books.vertical")
                } description: {
                    Text("Добавьте мангу из раздела «Обзор» или импортируйте CBZ/ZIP-файлы.")
                } actions: {
                    Button("Импортировать файлы") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: mangaGridColumns, spacing: 16) {
                        ForEach(sortedItems) { item in
                            NavigationLink(value: MangaRoute(sourceID: item.sourceID, manga: item.summary)) {
                                MangaGridCell(title: item.title, coverURL: item.resolvedCoverURL, sourceID: item.sourceID)
                            }
                            .buttonStyle(.plain)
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
                    .padding()
                }
            }
        }
        .navigationTitle("Библиотека")
        .overlay {
            if isImporting {
                ProgressView("Импорт…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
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
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showImporter = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Импортировать файлы")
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
