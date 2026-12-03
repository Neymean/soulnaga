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

struct RootView: View {
    var body: some View {
        TabView {
            NavigationStack { LibraryView().appDestinations() }
                .tabItem { Label("Библиотека", systemImage: "books.vertical") }

            NavigationStack { BrowseView().appDestinations() }
                .tabItem { Label("Обзор", systemImage: "safari") }

            NavigationStack { AnimeHomeView().appDestinations() }
                .tabItem { Label("Аниме", systemImage: "play.tv") }

            NavigationStack { HistoryView().appDestinations() }
                .tabItem { Label("История", systemImage: "clock") }

            NavigationStack { SettingsView() }
                .tabItem { Label("Настройки", systemImage: "gearshape") }
        }
    }
}

struct MangaRoute: Hashable {
    let sourceID: String
    let manga: MangaSummary
}

struct SourceRoute: Hashable {
    let sourceID: String
}

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: MangaRoute.self) { route in
            if let source = SourceRegistry.shared.source(id: route.sourceID) {
                MangaDetailView(source: source, manga: route.manga)
            } else if let source = SourceRegistry.shared.animeSource(id: route.sourceID) {
                AnimeDetailView(source: source, anime: route.manga)
            } else {
                ContentUnavailableView("Источник не найден", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationDestination(for: SourceRoute.self) { route in
            if let source = SourceRegistry.shared.catalog(id: route.sourceID) {
                SourceBrowseView(source: source)
            } else {
                ContentUnavailableView("Источник не найден", systemImage: "exclamationmark.triangle")
            }
        }
    }
}
