import SwiftUI
import SwiftData

/// Вкладки «Манга» и «Аниме»: поиск, «Продолжить», баннер и подборки из каждого источника.
struct DiscoverView: View {
    let kind: ContentKind

    @Environment(AppRouter.self) private var router
    @State private var registry = SourceRegistry.shared
    @State private var store = DiscoverStore.shared

    @Query(sort: \ReadingProgress.updatedAt, order: .reverse) private var reading: [ReadingProgress]
    @Query(sort: \WatchProgress.updatedAt, order: .reverse) private var watching: [WatchProgress]

    /// Онлайн-источники (локальные файлы в подборках не показываем).
    private var onlineSources: [any CatalogSource] {
        registry.catalogs(of: kind).filter { $0.id != LocalSource.sourceID }
    }

    private var featured: (source: any CatalogSource, items: [MangaSummary])? {
        for source in onlineSources {
            let items = store.state(for: source.id).items
            if !items.isEmpty { return (source, Array(items.prefix(6))) }
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                searchButton
                    .padding(.horizontal, 16)

                if let featured {
                    FeaturedCarousel(items: featured.items, source: featured.source, kind: kind)
                        .id(featured.source.id)
                } else if onlineSources.isEmpty {
                    noSources
                } else if onlineSources.contains(where: {
                    switch store.state(for: $0.id) {
                    case .idle, .loading: true
                    case .loaded, .failed: false
                    }
                }) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Theme.surface)
                        .frame(height: 236)
                        .shimmering()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.horizontal, 16)
                }

                continueSection

                ForEach(onlineSources, id: \.id) { source in
                    SourceRail(source: source, state: store.state(for: source.id)) {
                        Task { await store.load(source) }
                    }
                }

                sourcesGrid
            }
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .themedBackground()
        .navigationTitle(kind.title)
        .mainToolbar()
        .refreshable {
            for source in onlineSources { await store.load(source) }
        }
        .task(id: onlineSources.map(\.id)) {
            await withTaskGroup(of: Void.self) { group in
                for source in onlineSources {
                    group.addTask { await store.loadIfNeeded(source) }
                }
            }
        }
    }

    // MARK: - Поиск

    private var searchButton: some View {
        Button {
            router.openSearch(scope: kind == .manga ? .manga : .anime)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text(kind == .manga ? "Поиск манги во всех источниках" : "Поиск аниме во всех источниках")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - Продолжить

    private struct ContinueEntry: Identifiable {
        let id: String
        let summary: MangaSummary
        let subtitle: String
        let progress: Double?
    }

    private var continueEntries: [ContinueEntry] {
        var seen = Set<String>()
        var result: [ContinueEntry] = []
        switch kind {
        case .manga:
            for item in reading where seen.insert(item.mangaKey).inserted {
                guard registry.source(id: item.sourceID) != nil else { continue }
                let fraction = item.pageCount > 0 ? Double(item.page + 1) / Double(item.pageCount) : nil
                result.append(ContinueEntry(id: item.mangaKey, summary: item.mangaSummary,
                                            subtitle: item.chapterTitle,
                                            progress: item.isRead ? nil : fraction))
                if result.count == 12 { break }
            }
        case .anime:
            for item in watching where seen.insert(item.animeKey).inserted {
                let subtitle = item.episodeNumber.map { "Серия \(Chapter.format($0))" } ?? item.episodeTitle
                result.append(ContinueEntry(id: item.animeKey, summary: item.animeSummary,
                                            subtitle: subtitle,
                                            progress: item.isWatched ? nil : item.fraction))
                if result.count == 12 { break }
            }
        }
        return result
    }

    @ViewBuilder
    private var continueSection: some View {
        let entries = continueEntries
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: kind == .manga ? "Продолжить чтение" : "Продолжить просмотр") {
                    Button { router.tab = .history } label: { SeeAllLabel() }
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(entries) { entry in
                            NavigationLink(value: MangaRoute(sourceID: entry.summary.sourceID, manga: entry.summary)) {
                                MangaGridCell(title: entry.summary.title, coverURL: entry.summary.coverURL,
                                              sourceID: entry.summary.sourceID, subtitle: entry.subtitle,
                                              progress: entry.progress)
                                    .frame(width: 118)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: - Источники

    private var sourcesGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Источники") {
                NavigationLink(value: ExtensionsRoute()) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Добавить")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(registry.catalogs(of: kind), id: \.id) { source in
                    NavigationLink(value: SourceRoute(sourceID: source.id)) {
                        SourceTile(source: source, kind: kind)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var noSources: some View {
        EmptyStateView(systemImage: kind.icon, title: "Нет источников",
                       message: "Установите расширение, чтобы смотреть каталог.", gradient: kind.gradient) {
            NavigationLink(value: ExtensionsRoute()) {
                Text("Открыть расширения")
            }
            .buttonStyle(PrimaryButtonStyle(gradient: kind.gradient))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Баннер

private struct FeaturedCarousel: View {
    let items: [MangaSummary]
    let source: any CatalogSource
    let kind: ContentKind

    @State private var selection: String?
    @ScaledMetric(relativeTo: .title3) private var cardHeight: CGFloat = 216

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Популярное")

            if items.count == 1, let item = items.first {
                card(for: item)
            } else {
                TabView(selection: $selection) {
                    ForEach(items) { item in
                        card(for: item)
                            .tag(Optional(item.id))
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: cardHeight)

                HStack(spacing: 6) {
                    ForEach(items) { item in
                        let isSelected = item.id == selection
                        Capsule()
                            .fill(isSelected ? AnyShapeStyle(kind.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)))
                            .frame(width: isSelected ? 18 : 6, height: 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                .animation(.spring(duration: 0.3), value: selection)
            }
        }
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            if let selection, ids.contains(selection) { return }
            selection = ids.first
        }
    }

    private func card(for item: MangaSummary) -> some View {
        NavigationLink(value: MangaRoute(sourceID: source.id, manga: item)) {
            FeaturedCard(item: item, sourceName: source.name, kind: kind)
                .frame(height: cardHeight)
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, 16)
    }
}

private struct FeaturedCard: View {
    let item: MangaSummary
    let sourceName: String
    let kind: ContentKind

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .center, spacing: 14) {
                CoverImage(url: item.coverURL, sourceID: item.sourceID, cornerRadius: 10)
                    .frame(width: min(120, geometry.size.width * 0.32))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    Text(sourceName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)

                    Text(item.title)
                        .font(.title3.bold())
                        .lineLimit(3)
                        .layoutPriority(1)

                    Label("Открыть", systemImage: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background {
            Rectangle()
                .fill(kind.gradient)
                .overlay {
                    RemoteImage(url: item.coverURL, sourceID: item.sourceID)
                        .blur(radius: 18)
                }
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.85)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }
}

// MARK: - Подборка одного источника

struct SourceRail: View {
    let source: any CatalogSource
    let state: LoadState
    var title: String?
    var query: String?
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title ?? source.name, subtitle: headerSubtitle) {
                NavigationLink(value: SourceRoute(sourceID: source.id, query: query)) { SeeAllLabel() }
            }

            switch state {
            case .idle, .loading:
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(0..<6, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 7) {
                                RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous)
                                    .fill(Theme.surface)
                                    .aspectRatio(2 / 3, contentMode: .fit)
                                    .shimmering()
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.coverRadius, style: .continuous))
                                RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(width: 90, height: 12)
                            }
                            .frame(width: 118)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
                .disabled(true)

            case .failed(let message):
                RailMessage(icon: "exclamationmark.triangle", text: message, actionTitle: "Повторить", action: retry)

            case .loaded(let items) where items.isEmpty:
                RailMessage(icon: query == nil ? "tray" : "magnifyingglass",
                            text: query == nil ? "Пока пусто" : "Ничего не найдено", actionTitle: nil, action: nil)

            case .loaded(let items):
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: MangaRoute(sourceID: source.id, manga: item)) {
                                MangaGridCell(title: item.title, coverURL: item.coverURL, sourceID: source.id)
                                    .frame(width: 118)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var headerSubtitle: String? {
        if query != nil {
            let count = state.items.count
            return count > 0 ? "Найдено: \(count)\(count >= 20 ? "+" : "")" : nil
        }
        return source.subtitle
    }
}

private struct RailMessage: View {
    let icon: String
    let text: String
    let actionTitle: String?
    let action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
    }
}

private struct SourceTile: View {
    let source: any CatalogSource
    let kind: ContentKind

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: source.iconSystemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(kind.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(source.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
