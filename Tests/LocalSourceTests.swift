import XCTest
import UIKit
@testable import SoulNaga

final class LocalSourceTests: XCTestCase {
    private var workDir: URL!
    private var source: LocalSource!

    override func setUpWithError() throws {
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalSourceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        source = LocalSource(root: workDir.appendingPathComponent("Local"),
                             cacheRoot: workDir.appendingPathComponent("Cache"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
    }

    private func makePNG(named name: String, in dir: URL) throws -> URL {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 6)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 6))
        }
        let url = dir.appendingPathComponent(name)
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    /// Создаёт CBZ с картинками в произвольном порядке имён.
    private func makeCBZ(named name: String, pageNames: [String]) throws -> URL {
        let staging = workDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let files = try pageNames.map { try makePNG(named: $0, in: staging) }
        let archive = workDir.appendingPathComponent(name)
        try ArchiveReader.writeArchive(at: archive, files: files)
        return archive
    }

    func testImportedArchiveBecomesMangaWithChapter() async throws {
        let cbz = try makeCBZ(named: "Test Manga.cbz", pageNames: ["10.png", "2.png", "1.png"])

        let imported = try source.importItems([cbz])
        XCTAssertEqual(imported.map(\.id), ["Test Manga"])

        let browse = try await source.browse(query: nil, page: 0)
        XCTAssertEqual(browse.items.map(\.title), ["Test Manga"])
        XCTAssertNotNil(browse.items.first?.coverURL, "Обложка должна извлекаться из первой страницы")

        let manga = try XCTUnwrap(browse.items.first)
        let chapters = try await source.chapters(for: manga)
        XCTAssertEqual(chapters.count, 1)

        let pages = try await source.pages(for: try XCTUnwrap(chapters.first)).map(\.url)
        XCTAssertEqual(pages.count, 3)
        XCTAssertTrue(pages.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        // Повторное открытие берёт страницы из кэша распаковки.
        let again = try await source.pages(for: try XCTUnwrap(chapters.first)).map(\.url)
        XCTAssertEqual(again, pages)
    }

    func testChaptersAreNaturallySortedNewestFirst() async throws {
        let mangaDir = source.root.appendingPathComponent("Series", isDirectory: true)
        try FileManager.default.createDirectory(at: mangaDir, withIntermediateDirectories: true)
        for name in ["Ch 1.cbz", "Ch 10.cbz", "Ch 2.cbz"] {
            let cbz = try makeCBZ(named: name, pageNames: ["p1.png"])
            try FileManager.default.moveItem(at: cbz, to: mangaDir.appendingPathComponent(name))
        }

        let manga = MangaSummary(id: "Series", sourceID: LocalSource.sourceID, title: "Series", coverURL: nil)
        let chapters = try await source.chapters(for: manga)
        XCTAssertEqual(chapters.map(\.title), ["Ch 10", "Ch 2", "Ch 1"])
        XCTAssertEqual(chapters.map(\.number), [10, 2, 1])
    }

    func testSearchFiltersByTitle() async throws {
        for name in ["Berserk", "Vagabond"] {
            try FileManager.default.createDirectory(at: source.root.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        let result = try await source.browse(query: "ber", page: 0)
        XCTAssertEqual(result.items.map(\.title), ["Berserk"])
    }

    func testDownsampleLimitsWidthAndKeepsAspectRatio() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 2000),
                                            format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { ctx in
                UIColor.blue.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 2000))
            }
        let data = try XCTUnwrap(image.pngData())
        let result = try XCTUnwrap(ImagePipeline.downsample(data: data, targetWidth: 100))
        let cg = try XCTUnwrap(result.cgImage)
        XCTAssertEqual(cg.width, 100)
        XCTAssertEqual(cg.height, 500)
    }
}
