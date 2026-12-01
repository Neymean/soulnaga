import Foundation
import CryptoKit
import UniformTypeIdentifiers

/// Локальная библиотека: Documents/Local/<Манга>/<глава>.cbz | <глава>/картинки.
/// Папку видно в приложении «Файлы» → На iPhone → SoulNaga → Local.
final class LocalSource: MangaSource {
    static let sourceID = "local"
    static let shared = LocalSource()

    let id = LocalSource.sourceID
    let name = "Локальные файлы"
    let subtitle = "CBZ, ZIP и папки с картинками"
    let iconSystemName = "folder"

    let root: URL
    let cacheRoot: URL
    private let fm = FileManager.default

    static var importTypes: [UTType] {
        [UTType(importedAs: "app.soulnaga.cbz"), .zip, .folder]
    }

    convenience init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.init(
            root: docs.appendingPathComponent("Local", isDirectory: true),
            cacheRoot: caches.appendingPathComponent("Local", isDirectory: true)
        )
    }

    init(root: URL, cacheRoot: URL) {
        self.root = root
        self.cacheRoot = cacheRoot
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    // MARK: - MangaSource

    func browse(query: String?, page: Int) async throws -> SearchResult {
        guard page == 0 else { return SearchResult(items: [], hasMore: false) }
        try normalizeLooseFiles()

        var items = try contents(of: root)
            .filter(isDirectory)
            .map { dir -> MangaSummary in
                let mangaID = dir.lastPathComponent
                return MangaSummary(
                    id: mangaID,
                    sourceID: id,
                    title: mangaID,
                    coverURL: coverURL(forMangaID: mangaID, generate: true)
                )
            }

        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items = items.filter { $0.title.localizedCaseInsensitiveContains(query) }
        }
        items.sort { NaturalSort.less($0.title, $1.title) }
        return SearchResult(items: items, hasMore: false)
    }

    func details(for manga: MangaSummary) async throws -> MangaDetails {
        let dir = mangaDirectory(manga.id)
        guard fm.fileExists(atPath: dir.path) else { throw SourceError.notFound }
        let summary = MangaSummary(
            id: manga.id,
            sourceID: id,
            title: manga.id,
            coverURL: coverURL(forMangaID: manga.id, generate: true)
        )
        return MangaDetails(summary: summary, description: nil, authors: [], status: .unknown, tags: [])
    }

    func chapters(for manga: MangaSummary) async throws -> [Chapter] {
        let dir = mangaDirectory(manga.id)
        let items = try contents(of: dir)
        var chapters: [Chapter] = []

        // Картинки прямо в папке манги — это одна глава.
        if items.contains(where: { isImage($0) }) {
            chapters.append(Chapter(id: manga.id, sourceID: id, mangaID: manga.id, number: nil,
                                    volume: nil, title: manga.id, language: nil, scanlator: nil,
                                    publishedAt: nil))
        }

        let chapterURLs = items
            .filter { isArchive($0) || (isDirectory($0) && containsImages(directory: $0)) }
            .sorted { NaturalSort.less($0.lastPathComponent, $1.lastPathComponent) }

        for url in chapterURLs {
            let name = isDirectory(url) ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            chapters.append(Chapter(
                id: "\(manga.id)/\(url.lastPathComponent)",
                sourceID: id,
                mangaID: manga.id,
                number: Self.parseChapterNumber(from: name),
                volume: nil,
                title: name,
                language: nil,
                scanlator: nil,
                publishedAt: modified
            ))
        }
        return chapters.reversed()
    }

    func pages(for chapter: Chapter) async throws -> [PageRef] {
        try localPages(for: chapter).map { PageRef(url: $0) }
    }

    private func localPages(for chapter: Chapter) throws -> [URL] {
        let url = root.appendingPathComponent(chapter.id)
        guard fm.fileExists(atPath: url.path) else { throw SourceError.notFound }

        if isDirectory(url) {
            let pages = images(in: url)
            if pages.isEmpty { throw SourceError.noPages }
            return pages
        }

        // Архив распаковываем в кэш один раз; ключ учитывает дату изменения файла.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let cacheKey = Self.hash("\(chapter.id)|\(modified?.timeIntervalSince1970 ?? 0)")
        let destination = cacheRoot.appendingPathComponent("Extracted/\(cacheKey)", isDirectory: true)
        let marker = destination.appendingPathComponent(".done")

        if fm.fileExists(atPath: marker.path) {
            let cached = images(in: destination)
            if !cached.isEmpty { return cached }
        }
        try? fm.removeItem(at: destination)
        let pages = try ArchiveReader.extractPages(from: url, to: destination)
        if pages.isEmpty { throw SourceError.noPages }
        fm.createFile(atPath: marker.path, contents: Data())
        return pages
    }

    // MARK: - Обложки

    func coverURL(forMangaID mangaID: String, generate: Bool) -> URL? {
        let dir = mangaDirectory(mangaID)
        for name in ["cover.jpg", "cover.jpeg", "cover.png", "cover.webp"] {
            let candidate = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }

        let cached = cacheRoot.appendingPathComponent("Covers/\(Self.hash(mangaID)).img")
        if fm.fileExists(atPath: cached.path) { return cached }
        guard generate, let items = try? contents(of: dir) else { return nil }

        if let firstImage = items.filter({ isImage($0) }).sorted(by: { NaturalSort.less($0.lastPathComponent, $1.lastPathComponent) }).first {
            return firstImage
        }
        let firstChapter = items
            .filter { isArchive($0) || isDirectory($0) }
            .sorted { NaturalSort.less($0.lastPathComponent, $1.lastPathComponent) }
            .first
        guard let firstChapter else { return nil }

        if isDirectory(firstChapter) { return images(in: firstChapter).first }
        guard let data = try? ArchiveReader.firstImageData(in: firstChapter) else { return nil }
        try? fm.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
        return fm.createFile(atPath: cached.path, contents: data) ? cached : nil
    }

    // MARK: - Импорт

    /// Копирует выбранные файлы/папки в библиотеку. Возвращает добавленную мангу.
    func importItems(_ urls: [URL]) throws -> [MangaSummary] {
        var imported: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            if isDirectory(url) {
                let target = uniqueDirectory(named: url.lastPathComponent)
                try fm.copyItem(at: url, to: target)
                imported.append(target.lastPathComponent)
            } else if isArchive(url) {
                let mangaName = url.deletingPathExtension().lastPathComponent
                let dir = mangaDirectory(mangaName)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let target = dir.appendingPathComponent(url.lastPathComponent)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: url, to: target)
                imported.append(mangaName)
            }
        }
        return imported.map {
            MangaSummary(id: $0, sourceID: id, title: $0, coverURL: coverURL(forMangaID: $0, generate: true))
        }
    }

    func clearExtractedCache() {
        try? fm.removeItem(at: cacheRoot.appendingPathComponent("Extracted"))
    }

    // MARK: - Вспомогательное

    /// Если пользователь закинул CBZ прямо в Local/ через «Файлы» — переносим его в папку манги.
    private func normalizeLooseFiles() throws {
        for url in try contents(of: root) where isArchive(url) {
            let dir = mangaDirectory(url.deletingPathExtension().lastPathComponent)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent(url.lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try fm.moveItem(at: url, to: target)
            }
        }
    }

    private func mangaDirectory(_ mangaID: String) -> URL {
        root.appendingPathComponent(mangaID, isDirectory: true)
    }

    private func uniqueDirectory(named name: String) -> URL {
        var candidate = mangaDirectory(name)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = mangaDirectory("\(name) (\(counter))")
            counter += 1
        }
        return candidate
    }

    private func contents(of url: URL) throws -> [URL] {
        try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                                   options: [.skipsHiddenFiles])
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private func isImage(_ url: URL) -> Bool {
        !isDirectory(url) && ArchiveReader.isImagePath(url.path)
    }

    private func isArchive(_ url: URL) -> Bool {
        !isDirectory(url) && ArchiveReader.archiveExtensions.contains(url.pathExtension.lowercased())
    }

    private func containsImages(directory: URL) -> Bool {
        !images(in: directory).isEmpty
    }

    private func images(in directory: URL) -> [URL] {
        ((try? contents(of: directory)) ?? [])
            .filter { isImage($0) }
            .sorted { NaturalSort.less($0.lastPathComponent, $1.lastPathComponent) }
    }

    static func hash(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// "Vol.2 Ch.10.5 - Title" → 10.5, "Глава 3" → 3, "005" → 5, "Oneshot" → nil
    static func parseChapterNumber(from name: String) -> Double? {
        let patterns = [
            #"(?i)(?:chapter|chap|ch|глава|гл)\.?\s*(\d+(?:[.,]\d+)?)"#,
            #"(\d+(?:[.,]\d+)?)(?=\D*$)"#,
        ]
        let range = NSRange(name.startIndex..., in: name)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: name, range: range),
                  let numberRange = Range(match.range(at: 1), in: name)
            else { continue }
            return Double(name[numberRange].replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }
}
