import SwiftUI

/// Каталог одного источника: сетка с бесконечной прокруткой и поиском.
struct SourceBrowseView: View {
    let source: any CatalogSource
    var initialQuery: String?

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
    @State private var didApplyInitialQuery = false

    private var isAnime: Bool { SourceRegistry.shared.animeSource(id: source.id) != nil }

    var body: some View {
        ScrollView {
            if source.loginURL != nil && !loggedIn {
                loginHint
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }

            LazyVGrid(columns: mangaGridColumns, spacing: 20) {
                ForEach(items) { manga in
                    NavigationLink(value: MangaRoute(sourceID: source.id, manga: manga)) {
                        MangaGridCell(title: manga.title, coverURL: manga.coverURL, sourceID: source.id)
                    }
                    .buttonStyle(PressableStyle())
                    .onAppear {
                        if manga.id == items.last?.id {
                            Task { await loadMore() }
                        }
                    }
                }

                if isLoading && items.isEmpty {
                    ForEach(0..<9, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 7) {
                            RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous)
                                .fill(Theme.surface)
                                .aspectRatio(2 / 3, contentMode: .fit)
                                .shimmering()
                                .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                            RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(height: 12)
                        }
                    }
                }
            }
            .padding(16)

            if isLoading && !items.isEmpty {
                ProgressView().padding()
            } else if let errorText {
                ErrorBanner(message: errorText) { Task { await loadMore() } }
            } else if items.isEmpty && !isLoading {
                EmptyStateView(systemImage: activeQuery.isEmpty ? "tray" : "magnifyingglass",
                               title: activeQuery.isEmpty ? "Здесь пока пусто" : "Ничего не найдено",
                               message: emptyHint)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .themedBackground()
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: isAnime ? "Название аниме" : "Название манги")
        .autocorrectionDisabled()
        .onSubmit(of: .search) { activeQuery = query.trimmingCharacters(in: .whitespaces) }
        .task(id: query) {
            // Поиск по мере ввода: ждём паузу в наборе.
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            guard trimmed != activeQuery else { return }
            if !trimmed.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
            }
            activeQuery = trimmed
        }
        .task(id: activeQuery) { await reload() }
        .refreshable { await reload() }
        .onAppear {
            loggedIn = source.loginURL.map(CookieSync.hasCookies(for:)) ?? false
            if !didApplyInitialQuery, let initialQuery, !initialQuery.isEmpty {
                didApplyInitialQuery = true
                query = initialQuery
                activeQuery = initialQuery
            }
        }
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
        .sheet(isPresented: $showLogin, onDismiss: {
            loggedIn = source.loginURL.map(CookieSync.hasCookies(for:)) ?? false
        }) {
            if let loginURL = source.loginURL {
                WebLoginView(title: source.name, url: loginURL)
            }
        }
    }

    private var loginHint: some View {
        Button {
            showLogin = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Войдите в аккаунт \(source.name)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Каталог открыт всем, но видео сайт показывает только после входа.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    private var emptyHint: String {
        if source.id == LocalSource.sourceID && activeQuery.isEmpty {
            return "Импортируйте CBZ/ZIP через «+» в библиотеке или положите файлы в «Файлы» → На iPhone → SoulNaga → Local."
        }
        return activeQuery.isEmpty ? "" : "Попробуйте другое написание или название на английском."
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
            if !activeQuery.isEmpty { AppSettings.addRecentSearch(activeQuery) }
        } catch {
            if currentGeneration == generation && !isCancellation(error) {
                errorText = error.localizedDescription
            }
        }
        if currentGeneration == generation { isLoading = false }
    }
}
