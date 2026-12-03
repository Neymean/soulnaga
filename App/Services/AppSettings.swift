import Foundation

enum ReaderMode: String, CaseIterable, Identifiable {
    case paged
    case vertical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paged: return "Постранично"
        case .vertical: return "Лента (вебтун)"
        }
    }
}

enum AppSettings {
    enum Key {
        static let languages = "mangadex.languages"
        static let dataSaver = "mangadex.dataSaver"
        static let showAdult = "mangadex.showAdult"
        static let readerMode = "reader.mode"
        static let readerRTL = "reader.rtl"
        static let librarySort = "library.sort"
        static let animeQuality = "anime.quality"
        static let animeAutoNext = "anime.autoNext"
        static let animeAutoSkip = "anime.autoSkipOpening"
        static let appearance = "app.appearance"
        static let recentSearches = "search.recent"
    }

    static let defaultLanguages = "ru,en"

    static let availableLanguages: [(code: String, name: String)] = [
        ("ru", "Русский"),
        ("en", "English"),
        ("uk", "Українська"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("zh", "中文"),
        ("es", "Español"),
        ("pt-br", "Português (BR)"),
        ("fr", "Français"),
        ("de", "Deutsch"),
    ]

    private static var defaults: UserDefaults { .standard }

    static func parseLanguages(_ raw: String) -> [String] {
        raw.split(separator: ",").map { String($0) }.filter { !$0.isEmpty }
    }

    static var mangaDexLanguages: [String] {
        parseLanguages(defaults.string(forKey: Key.languages) ?? defaultLanguages)
    }

    static var dataSaver: Bool { defaults.bool(forKey: Key.dataSaver) }
    static var showAdult: Bool { defaults.bool(forKey: Key.showAdult) }

    /// Последнее выбранное качество видео («1080p», «720p»…).
    static var animeQuality: String? {
        get { defaults.string(forKey: Key.animeQuality) }
        set { defaults.set(newValue, forKey: Key.animeQuality) }
    }

    /// По умолчанию включено.
    static var animeAutoNext: Bool { defaults.object(forKey: Key.animeAutoNext) as? Bool ?? true }
    static var animeAutoSkip: Bool { defaults.bool(forKey: Key.animeAutoSkip) }

    /// Название последней выбранной озвучки для источника — чтобы следующие серии шли с ней же.
    static func preferredVariant(sourceID: String) -> String? {
        defaults.string(forKey: "anime.variant.\(sourceID)")
    }

    static func setPreferredVariant(_ title: String?, sourceID: String) {
        defaults.set(title, forKey: "anime.variant.\(sourceID)")
    }

    /// Последние поисковые запросы (новые первыми, не больше 10).
    static var recentSearches: [String] {
        defaults.stringArray(forKey: Key.recentSearches) ?? []
    }

    static func addRecentSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        list.insert(trimmed, at: 0)
        defaults.set(Array(list.prefix(10)), forKey: Key.recentSearches)
    }

    static func clearRecentSearches() {
        defaults.removeObject(forKey: Key.recentSearches)
    }

    static var animeSubtitles: Bool { defaults.object(forKey: "anime.subtitles") as? Bool ?? true }
    static func setAnimeSubtitles(_ on: Bool) { defaults.set(on, forKey: "anime.subtitles") }
}
