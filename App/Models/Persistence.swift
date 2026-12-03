import Foundation
import SwiftData

/// Манга, добавленная в библиотеку.
@Model
final class LibraryItem {
    @Attribute(.unique) var key: String
    var sourceID: String
    var mangaID: String
    var title: String
    var coverURLString: String?
    var dateAdded: Date
    var lastReadAt: Date?

    init(summary: MangaSummary) {
        key = summary.key
        sourceID = summary.sourceID
        mangaID = summary.id
        title = summary.title
        coverURLString = summary.coverURL?.absoluteString
        dateAdded = .now
        lastReadAt = nil
    }

    /// Для локальных файлов путь к контейнеру приложения меняется между установками,
    /// поэтому обложку пересчитываем, а не храним абсолютный путь.
    var resolvedCoverURL: URL? {
        if sourceID == LocalSource.sourceID {
            return LocalSource.shared.coverURL(forMangaID: mangaID, generate: false)
        }
        return coverURLString.flatMap(URL.init(string:))
    }

    var summary: MangaSummary {
        MangaSummary(id: mangaID, sourceID: sourceID, title: title, coverURL: resolvedCoverURL)
    }

    func update(from summary: MangaSummary) {
        title = summary.title
        if summary.sourceID != LocalSource.sourceID, let url = summary.coverURL {
            coverURLString = url.absoluteString
        }
    }
}

/// Прогресс чтения одной главы.
@Model
final class ReadingProgress {
    @Attribute(.unique) var key: String
    var sourceID: String
    var mangaID: String
    var mangaKey: String
    var mangaTitle: String
    var coverURLString: String?
    var chapterID: String
    var chapterTitle: String
    var page: Int
    var pageCount: Int
    var isRead: Bool
    var updatedAt: Date

    init(manga: MangaSummary, chapter: Chapter) {
        key = chapter.key
        sourceID = manga.sourceID
        mangaID = manga.id
        mangaKey = manga.key
        mangaTitle = manga.title
        coverURLString = manga.sourceID == LocalSource.sourceID ? nil : manga.coverURL?.absoluteString
        chapterID = chapter.id
        chapterTitle = chapter.displayTitle
        page = 0
        pageCount = 0
        isRead = false
        updatedAt = .now
    }

    var mangaSummary: MangaSummary {
        let cover: URL? = sourceID == LocalSource.sourceID
            ? LocalSource.shared.coverURL(forMangaID: mangaID, generate: false)
            : coverURLString.flatMap(URL.init(string:))
        return MangaSummary(id: mangaID, sourceID: sourceID, title: mangaTitle, coverURL: cover)
    }
}

enum ProgressStore {
    static func progress(forChapterKey key: String, in context: ModelContext) -> ReadingProgress? {
        let descriptor = FetchDescriptor<ReadingProgress>(predicate: #Predicate { $0.key == key })
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    static func upsert(manga: MangaSummary, chapter: Chapter, in context: ModelContext) -> ReadingProgress {
        if let existing = progress(forChapterKey: chapter.key, in: context) {
            return existing
        }
        let item = ReadingProgress(manga: manga, chapter: chapter)
        context.insert(item)
        return item
    }

    static func libraryItem(forMangaKey key: String, in context: ModelContext) -> LibraryItem? {
        let descriptor = FetchDescriptor<LibraryItem>(predicate: #Predicate { $0.key == key })
        return try? context.fetch(descriptor).first
    }

    static func setRead(_ read: Bool, manga: MangaSummary, chapter: Chapter, in context: ModelContext) {
        let item = upsert(manga: manga, chapter: chapter, in: context)
        item.isRead = read
        if !read { item.page = 0 }
        item.updatedAt = .now
        try? context.save()
    }
}

/// Прогресс просмотра одной серии.
@Model
final class WatchProgress {
    @Attribute(.unique) var key: String
    var sourceID: String
    var animeID: String
    var animeKey: String
    var animeTitle: String
    var coverURLString: String?
    var episodeID: String
    var episodeTitle: String
    var episodeNumber: Double?
    /// Позиция и длительность в секундах
    var position: Double
    var duration: Double
    var isWatched: Bool
    var updatedAt: Date

    init(anime: MangaSummary, episode: Episode) {
        key = episode.key
        sourceID = anime.sourceID
        animeID = anime.id
        animeKey = anime.key
        animeTitle = anime.title
        coverURLString = anime.coverURL?.absoluteString
        episodeID = episode.id
        episodeTitle = episode.displayTitle
        episodeNumber = episode.number
        position = 0
        duration = episode.duration ?? 0
        isWatched = false
        updatedAt = .now
    }

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    var animeSummary: MangaSummary {
        MangaSummary(id: animeID, sourceID: sourceID, title: animeTitle, coverURL: coverURLString.flatMap(URL.init(string:)))
    }
}

enum WatchStore {
    static func progress(forEpisodeKey key: String, in context: ModelContext) -> WatchProgress? {
        let descriptor = FetchDescriptor<WatchProgress>(predicate: #Predicate { $0.key == key })
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    static func upsert(anime: MangaSummary, episode: Episode, in context: ModelContext) -> WatchProgress {
        if let existing = progress(forEpisodeKey: episode.key, in: context) { return existing }
        let item = WatchProgress(anime: anime, episode: episode)
        context.insert(item)
        return item
    }

    /// Серия считается просмотренной после 90% или за 2 минуты до конца.
    static func isFinished(position: Double, duration: Double) -> Bool {
        guard duration > 0 else { return false }
        return position / duration >= 0.9 || duration - position <= 120
    }

    static func save(position: Double, duration: Double, anime: MangaSummary, episode: Episode, in context: ModelContext) {
        let item = upsert(anime: anime, episode: episode, in: context)
        item.position = position
        if duration > 0 { item.duration = duration }
        if isFinished(position: position, duration: item.duration) { item.isWatched = true }
        item.animeTitle = anime.title
        if let cover = anime.coverURL { item.coverURLString = cover.absoluteString }
        item.updatedAt = .now
        ProgressStore.libraryItem(forMangaKey: anime.key, in: context)?.lastReadAt = .now
        try? context.save()
    }

    static func setWatched(_ watched: Bool, anime: MangaSummary, episode: Episode, in context: ModelContext) {
        let item = upsert(anime: anime, episode: episode, in: context)
        item.isWatched = watched
        if !watched { item.position = 0 }
        item.updatedAt = .now
        try? context.save()
    }
}
