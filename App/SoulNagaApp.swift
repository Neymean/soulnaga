import SwiftUI
import SwiftData

@main
struct SoulNagaApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [LibraryItem.self, ReadingProgress.self, WatchProgress.self])
    }
}

enum AppTab: Hashable {
    case library, manga, anime, search, history
}

/// Переключение вкладок из любого экрана (например «Найти мангу» в пустой библиотеке).
@Observable
final class AppRouter {
    var tab: AppTab = .library
    var searchScope: SearchScope = .all

    func openSearch(scope: SearchScope) {
        searchScope = scope
        tab = .search
    }
}

struct RootView: View {
    @State private var router = AppRouter()
    @AppStorage(AppSettings.Key.appearance) private var appearanceRaw = AppAppearance.dark.rawValue

    private var appearance: AppAppearance { AppAppearance(rawValue: appearanceRaw) ?? .dark }

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack { LibraryView().appDestinations() }
                .tabItem { Label("Библиотека", systemImage: "books.vertical.fill") }
                .tag(AppTab.library)

            NavigationStack { DiscoverView(kind: .manga).appDestinations() }
                .tabItem { Label("Манга", systemImage: "book.pages.fill") }
                .tag(AppTab.manga)

            NavigationStack { DiscoverView(kind: .anime).appDestinations() }
                .tabItem { Label("Аниме", systemImage: "play.tv.fill") }
                .tag(AppTab.anime)

            NavigationStack { SearchView().appDestinations() }
                .tabItem { Label("Поиск", systemImage: "magnifyingglass") }
                .tag(AppTab.search)

            NavigationStack { HistoryView().appDestinations() }
                .tabItem { Label("История", systemImage: "clock.fill") }
                .tag(AppTab.history)
        }
        .environment(router)
        .tint(Theme.accent)
        .preferredColorScheme(appearance.colorScheme)
    }
}

struct MangaRoute: Hashable {
    let sourceID: String
    let manga: MangaSummary
}

struct SourceRoute: Hashable {
    let sourceID: String
    var query: String? = nil
}

/// Экран настроек открывается кнопкой-шестерёнкой с главных вкладок.
struct SettingsRoute: Hashable {}
struct ExtensionsRoute: Hashable {}

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: MangaRoute.self) { route in
            if let source = SourceRegistry.shared.source(id: route.sourceID) {
                MangaDetailView(source: source, manga: route.manga)
            } else if let source = SourceRegistry.shared.animeSource(id: route.sourceID) {
                AnimeDetailView(source: source, anime: route.manga)
            } else {
                EmptyStateView(systemImage: "exclamationmark.triangle", title: "Источник не найден",
                               message: "Возможно, расширение удалено. Установите его снова в разделе «Расширения».")
            }
        }
        .navigationDestination(for: SourceRoute.self) { route in
            if let source = SourceRegistry.shared.catalog(id: route.sourceID) {
                SourceBrowseView(source: source, initialQuery: route.query)
            } else {
                EmptyStateView(systemImage: "exclamationmark.triangle", title: "Источник не найден")
            }
        }
        .navigationDestination(for: SettingsRoute.self) { _ in SettingsView() }
        .navigationDestination(for: ExtensionsRoute.self) { _ in ExtensionsView() }
    }

    /// Кнопки «Расширения» и «Настройки» в правом верхнем углу.
    func mainToolbar(showExtensions: Bool = true) -> some View {
        toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if showExtensions {
                    NavigationLink(value: ExtensionsRoute()) {
                        Image(systemName: "puzzlepiece.extension")
                    }
                    .accessibilityLabel("Расширения")
                }
                NavigationLink(value: SettingsRoute()) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Настройки")
            }
        }
    }
}
