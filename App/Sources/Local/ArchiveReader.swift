import Foundation
import ZIPFoundation

/// Работа с CBZ/ZIP-архивами.
enum ArchiveReader {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic", "avif", "bmp"]
    static let archiveExtensions: Set<String> = ["cbz", "zip"]

    static func isImagePath(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".") || path.contains("__MACOSX") { return false }
        return imageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    private static func open(_ url: URL, mode: Archive.AccessMode = .read) throws -> Archive {
        try Archive(url: url, accessMode: mode, pathEncoding: nil)
    }

    private static func imageEntries(in archive: Archive) -> [Entry] {
        archive
            .filter { $0.type == .file && isImagePath($0.path) }
            .sorted { NaturalSort.less($0.path, $1.path) }
    }

    static func containsImages(_ url: URL) -> Bool {
        guard let archive = try? open(url) else { return false }
        return archive.contains { $0.type == .file && isImagePath($0.path) }
    }

    /// Распаковывает страницы в папку `destination` как 0000.jpg, 0001.png, ...
    static func extractPages(from url: URL, to destination: URL) throws -> [URL] {
        let archive = try open(url)
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        var result: [URL] = []
        for (index, entry) in imageEntries(in: archive).enumerated() {
            let ext = (entry.path as NSString).pathExtension.lowercased()
            let target = destination.appendingPathComponent(String(format: "%04d", index) + "." + ext)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            _ = try archive.extract(entry, to: target)
            result.append(target)
        }
        return result
    }

    /// Данные первой картинки — для обложки.
    static func firstImageData(in url: URL) throws -> Data? {
        let archive = try open(url)
        guard let entry = imageEntries(in: archive).first else { return nil }
        var data = Data()
        _ = try archive.extract(entry) { chunk in data.append(chunk) }
        return data
    }

    /// Собирает архив из файлов (используется в тестах и пригодится для экспорта).
    static func writeArchive(at url: URL, files: [URL]) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        let archive = try open(url, mode: .create)
        for file in files {
            try archive.addEntry(with: file.lastPathComponent, relativeTo: file.deletingLastPathComponent())
        }
    }
}
