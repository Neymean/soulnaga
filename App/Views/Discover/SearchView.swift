import SwiftUI

enum SearchScope: String, CaseIterable, Identifiable {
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

/// Вкладка «Поиск»: один запрос сразу по всем источникам манги и аниме.
struct SearchView: View {
    @Environment(AppRouter.self) private var router
    @State private var registry = SourceRegistry.shared
    @State private var model = SearchModel()
    @State private var query = ""
    @State private var recent = AppSettings.recentSearches

    private var scope: SearchScope { router.searchScope }

    private var sources: [any CatalogSource] {
        let manga: [any CatalogSource] = registry.sources
            .filter { $0.id != LocalSource.sourceID }
            .map { $0 as any CatalogSource }
        let anime: [any CatalogSource] = registry.animeSources.map { $0 as any CatalogSource }
        switch scope {
        case .all: return manga + anime
        case .manga: return manga
        case .anime: return anime
        }
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        @Bindable var router = router
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Picker("Где искать", selection: $router.searchScope) {
                    ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if model.query.isEmpty {
                    idleContent
                } else {
                    results
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .themedBackground()
        .navigationTitle("Поиск")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Название манги или аниме")
        .autocorrectionDisabled()
        .onSubmit(of: .search) { run(immediately: true) }
        .task(id: "\(trimmed)|\(scope.rawValue)") {
            if trimmed.isEmpty {
                model.search("", in: [])
                return
            }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            run(immediately: false)
        }
        .mainToolbar(showExtensions: false)
    }

    private func run(immediately: Bool) {
        guard !trimmed.isEmpty else { return }
        if immediately || trimmed != model.query {
            model.search(trimmed, in: sources)
        }
        AppSettings.addRecentSearch(trimmed)
        recent = AppSettings.recentSearches
    }

    // MARK: - Пока ничего не введено

    @ViewBuilder
    private var idleContent: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Недавние запросы") {
                    Button("Очистить") {
                        AppSettings.clearRecentSearches()
                        recent = []
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
                FlowLayout(spacing: 8) {
                    ForEach(recent, id: \.self) { text in
                        Button {
                            query = text
                        } label: {
                            Chip(text: text, systemImage: "clock.arrow.circlepath")
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
        }

        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Популярные запросы")
            FlowLayout(spacing: 8) {
                ForEach(suggestions, id: \.self) { text in
                    Button {
                        query = text
                    } label: {
                        Chip(text: text, systemImage: "sparkles")
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 16)
        }

        EmptyStateView(systemImage: "magnifyingglass",
                       title: "Ищите везде сразу",
                       message: "Запрос уходит во все установленные источники: \(sourcesSummary).")
            .frame(maxWidth: .infinity)
    }

    private var suggestions: [String] {
        switch scope {
        case .manga: return ["Ван Пис", "Берсерк", "Поднятие уровня", "Магическая битва", "Башня Бога", "Наруто"]
        case .anime: return ["Фрирен", "Атака титанов", "Магическая битва", "Человек-бензопила", "Ванпанчмен", "Гинтама"]
        case .all: return ["Фрирен", "Ван Пис", "Атака титанов", "Берсерк", "Магическая битва", "Наруто"]
        }
    }

    private var sourcesSummary: String {
        let names = sources.map(\.name)
        return names.isEmpty ? "источников пока нет" : names.joined(separator: ", ")
    }

    // MARK: - Результаты

    @ViewBuilder
    private var results: some View {
        if !model.isSearching && model.totalFound == 0 && !model.results.isEmpty {
            EmptyStateView(systemImage: "magnifyingglass", title: "Ничего не найдено",
                           message: "Попробуйте другое написание или английское название.")
                .frame(maxWidth: .infinity)
        }

        ForEach(orderedSources, id: \.id) { source in
            let state = model.results[source.id] ?? .idle
            if !isLoadedEmpty(state) {
                SourceRail(source: source, state: state,
                           title: source.name + (registry.animeSource(id: source.id) != nil ? " · аниме" : " · манга"),
                           query: model.query) {
                    model.search(model.query, in: sources)
                }
            }
        }
    }

    /// Источники с результатами — выше, пустые — в конце.
    private var orderedSources: [any CatalogSource] {
        sources.enumerated().sorted { lhs, rhs in
            let l = model.results[lhs.element.id]?.items.count ?? 0
            let r = model.results[rhs.element.id]?.items.count ?? 0
            if (l > 0) != (r > 0) { return l > 0 }
            return lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    private func isLoadedEmpty(_ state: LoadState) -> Bool {
        if case .loaded(let items) = state { return items.isEmpty }
        return false
    }
}

/// Перенос «чипов» на следующую строку.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Выравнивать строки по центру.
    var centered = false

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && needed > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = rows(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(maxWidth: bounds.width, subviews: subviews) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - row.width) / 2) : 0)
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}
