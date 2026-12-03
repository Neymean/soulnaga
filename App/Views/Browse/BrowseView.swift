import SwiftUI

struct BrowseView: View {
    @State private var registry = SourceRegistry.shared

    var body: some View {
        List {
            Section {
                ForEach(registry.sources, id: \.id) { source in
                    NavigationLink(value: SourceRoute(sourceID: source.id)) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                Text(source.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: source.iconSystemName)
                        }
                    }
                }
            } header: {
                Text("Источники")
            } footer: {
                Text("Онлайн-контент загружают группы-переводчики. Поддерживайте их и официальные издания.")
            }

            Section {
                NavigationLink {
                    ExtensionsView()
                } label: {
                    Label("Расширения", systemImage: "puzzlepiece.extension")
                }
            }
        }
        .navigationTitle("Обзор")
    }
}

struct SourceBrowseView: View {
    let source: any CatalogSource

    @State private var items: [MangaSummary] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var query = ""
    @State private var activeQuery = ""
    @State private var generation = 0
    @State private var showLogin = false
    @State private var loggedIn = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: mangaGridColumns, spacing: 16) {
                ForEach(items) { manga in
                    NavigationLink(value: MangaRoute(sourceID: source.id, manga: manga)) {
                        MangaGridCell(title: manga.title, coverURL: manga.coverURL, sourceID: source.id)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if manga.id == items.last?.id {
                            Task { await loadMore() }
                        }
                    }
                }
            }
            .padding()

            if isLoading {
                ProgressView().padding()
            } else if let errorText {
                ErrorBanner(message: errorText) { Task { await loadMore() } }
            } else if items.isEmpty {
                ContentUnavailableView(
                    activeQuery.isEmpty ? "Здесь пока пусто" : "Ничего не найдено",
                    systemImage: activeQuery.isEmpty ? "tray" : "magnifyingglass",
                    description: Text(emptyHint)
                )
            }
        }
        .navigationTitle(source.name)
        .searchable(text: $query, prompt: "Поиск")
        .onSubmit(of: .search) { activeQuery = query }
        .onChange(of: query) { _, newValue in
            if newValue.isEmpty && !activeQuery.isEmpty { activeQuery = "" }
        }
        .task(id: activeQuery) { await reload() }
        .refreshable { await reload() }
        .toolbar {
            if let loginURL = source.loginURL {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showLogin = true
                        } label: {
                            Label(loggedIn ? "Открыть сайт / сменить аккаунт" : "Войти", systemImage: "person.crop.circle")
                        }
                        if loggedIn {
                            Button(role: .destructive) {
                                Task {
                                    await CookieSync.clear(for: loginURL)
                                    loggedIn = false
                                }
                            } label: {
                                Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        }
                    } label: {
                        Image(systemName: loggedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                    }
                    .accessibilityLabel("Аккаунт")
                }
            }
        }
        .onAppear { loggedIn = source.loginURL.map(CookieSync.hasCookies(for:)) ?? false }
        .sheet(isPresented: $showLogin, onDismiss: {
            loggedIn = source.loginURL.map(CookieSync.hasCookies(for:)) ?? false
        }) {
            if let loginURL = source.loginURL {
                WebLoginView(title: source.name, url: loginURL)
            }
        }
    }

    private var emptyHint: String {
        if source.id == LocalSource.sourceID && activeQuery.isEmpty {
            return "Импортируйте CBZ/ZIP через «+» в библиотеке или положите файлы в «Файлы» → На iPhone → SoulNaga → Local."
        }
        return ""
    }

    private func reload() async {
        generation += 1
        items = []
        page = 0
        hasMore = true
        errorText = nil
        isLoading = false
        await loadMore()
    }

    private func loadMore() async {
        guard hasMore, !isLoading else { return }
        let currentGeneration = generation
        isLoading = true
        errorText = nil

        do {
            let result = try await source.browse(query: activeQuery.isEmpty ? nil : activeQuery, page: page)
            guard currentGeneration == generation else { return }
            let existing = Set(items.map(\.id))
            items += result.items.filter { !existing.contains($0.id) }
            hasMore = result.hasMore
            page += 1
        } catch {
            if currentGeneration == generation && !isCancellation(error) {
                errorText = error.localizedDescription
            }
        }
        if currentGeneration == generation { isLoading = false }
    }
}
