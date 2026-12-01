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
