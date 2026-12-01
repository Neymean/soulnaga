import XCTest
@testable import SoulNaga

/// Прогоняем настоящий скрипт extensions/mangadex/source.js на зафиксированных ответах API.
final class MangaDexExtensionTests: XCTestCase {
    private let mangaJSON = """
    {
      "result": "ok",
      "data": {
        "id": "abc-123",
        "type": "manga",
        "attributes": {
          "title": {"en": "Solo Leveling"},
          "altTitles": [{"ko": "나 혼자만 레벨업"}, {"ru": "Поднятие уровня в одиночку"}],
          "description": [],
          "status": "completed",
          "tags": [{"id": "t1", "type": "tag", "attributes": {"name": {"en": "Action"}, "group": "genre"}}]
        },
        "relationships": [
          {"id": "c1", "type": "cover_art", "attributes": {"fileName": "cover.jpg", "volume": null}},
          {"id": "p1", "type": "author", "attributes": {"name": "Chugong"}},
          {"id": "p1", "type": "artist", "attributes": {"name": "Chugong"}},
          {"id": "p2", "type": "artist", "attributes": {"name": "Dubu"}}
        ]
      }
    }
    """

    private let listJSON = """
    {"result": "ok", "limit": 30, "offset": 0, "total": 100,
     "data": [{"id": "abc-123", "type": "manga",
               "attributes": {"title": {"ja-ro": "Ore dake Level Up na Ken"}, "altTitles": [{"en": "Solo Leveling"}]},
               "relationships": [{"id": "c1", "type": "cover_art", "attributes": {"fileName": "f.png"}}]}]}
    """

    private let feedJSON = """
    {
      "result": "ok", "limit": 500, "offset": 0, "total": 3,
      "data": [
        {"id": "ch1", "type": "chapter",
         "attributes": {"volume": "1", "chapter": "1.5", "title": "Пролог", "translatedLanguage": "ru",
                        "externalUrl": null, "publishAt": "2021-05-01T12:00:00+00:00", "pages": 20},
         "relationships": [{"id": "g1", "type": "scanlation_group", "attributes": {"name": "Team"}}]},
        {"id": "ch2", "type": "chapter",
         "attributes": {"volume": null, "chapter": "2", "title": null, "translatedLanguage": "en",
                        "externalUrl": "https://example.com/ch2", "publishAt": null, "pages": 0},
         "relationships": []},
        {"id": "ch3", "type": "chapter",
         "attributes": {"volume": null, "chapter": "3", "title": "", "translatedLanguage": "ru",
                        "externalUrl": null, "publishAt": "2021-06-01T12:00:00+00:00", "pages": 18},
         "relationships": []}
      ]
    }
    """

    private let atHomeJSON = """
    {"result": "ok", "baseUrl": "https://node.example.org",
     "chapter": {"hash": "h4sh", "data": ["1.png", "2.png"], "dataSaver": ["1.jpg", "2.jpg"]}}
    """

    private func makeSource(env: [String: Any] = ["languages": ["ru", "en"]]) throws -> (JSSource, FakeTransport) {
        let transport = FakeTransport([
            ("/feed", feedJSON),
            ("/at-home/server/", atHomeJSON),
            ("/manga/abc-123", mangaJSON),
            ("/manga?", listJSON),
        ])
        var manifest = TestFiles.manifest(id: "mangadex")
        manifest.script = "mangadex/source.js"
        let source = try JSSource(manifest: manifest, script: try TestFiles.bundledExtensionScript("mangadex"),
                                  transport: transport, envProvider: { env })
        return (source, transport)
    }

    private let manga = MangaSummary(id: "abc-123", sourceID: "mangadex", title: "x", coverURL: nil)

    func testBrowseBuildsQueryAndParsesList() async throws {
        let (source, transport) = try makeSource()

        let result = try await source.browse(query: nil, page: 1)

        XCTAssertEqual(result.items.first?.title, "Solo Leveling") // ru нет → en из altTitles
        XCTAssertEqual(result.items.first?.coverURL?.absoluteString,
                       "https://uploads.mangadex.org/covers/abc-123/f.png.256.jpg")
        XCTAssertTrue(result.hasMore)

        let url = try XCTUnwrap(transport.requestedURLs.first)
        XCTAssertTrue(url.contains("offset=30"), url)
        XCTAssertTrue(url.contains("availableTranslatedLanguage%5B%5D=ru"), url)
        XCTAssertTrue(url.contains("order%5BfollowedCount%5D=desc"), url)
        XCTAssertFalse(url.contains("erotica"), "18+ выключено по умолчанию")
    }

    func testSearchUsesRelevanceAndAdultSetting() async throws {
        let (source, transport) = try makeSource(env: ["languages": ["ru"], "showAdult": true])

        _ = try await source.browse(query: "  solo ", page: 0)

        let url = try XCTUnwrap(transport.requestedURLs.first)
        XCTAssertTrue(url.contains("title=solo&"), url)
        XCTAssertTrue(url.contains("order%5Brelevance%5D=desc"), url)
        XCTAssertTrue(url.contains("contentRating%5B%5D=erotica"), url)
    }

    func testDetailsPreferRussianTitleAndHandleEmptyDescription() async throws {
        let (source, _) = try makeSource()

        let details = try await source.details(for: manga)

        XCTAssertEqual(details.summary.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(details.summary.coverURL?.absoluteString,
                       "https://uploads.mangadex.org/covers/abc-123/cover.jpg.256.jpg")
        XCTAssertNil(details.description)
        XCTAssertEqual(details.status, .completed)
        XCTAssertEqual(details.authors, ["Chugong", "Dubu"])
        XCTAssertEqual(details.tags, ["Action"])
    }

    func testChaptersSkipExternalAndSortNewestFirst() async throws {
        let (source, _) = try makeSource()

        let chapters = try await source.chapters(for: manga)

        XCTAssertEqual(chapters.map(\.id), ["ch3", "ch1"])
        let ch1 = try XCTUnwrap(chapters.last)
        XCTAssertEqual(ch1.number, 1.5)
        XCTAssertEqual(ch1.volume, "1")
        XCTAssertEqual(ch1.scanlator, "Team")
        XCTAssertEqual(ch1.language, "ru")
        XCTAssertEqual(ch1.publishedAt, ISO8601DateFormatter().date(from: "2021-05-01T12:00:00Z"))
        XCTAssertEqual(ch1.displayTitle, "Том 1 · Глава 1.5: Пролог")
        XCTAssertEqual(chapters.first?.displayTitle, "Глава 3")
    }

    func testPagesRespectDataSaver() async throws {
        let chapter = Chapter(id: "ch1", sourceID: "mangadex", mangaID: "abc-123", number: 1, volume: nil,
                              title: nil, language: nil, scanlator: nil, publishedAt: nil)

        let (normal, _) = try makeSource(env: ["dataSaver": false])
        let normalPages = try await normal.pages(for: chapter)
        XCTAssertEqual(normalPages.map(\.url.absoluteString),
                       ["https://node.example.org/data/h4sh/1.png", "https://node.example.org/data/h4sh/2.png"])

        let (saver, _) = try makeSource(env: ["dataSaver": true])
        let saverPages = try await saver.pages(for: chapter)
        XCTAssertEqual(saverPages.first?.url.absoluteString, "https://node.example.org/data-saver/h4sh/1.jpg")
    }
}
