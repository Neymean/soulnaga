import XCTest
@testable import SoulNaga

/// Проверяем разбор ответов MangaDex на зафиксированных примерах (без сети).
final class MangaDexParsingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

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

    func testMangaDetailsParsing() throws {
        let response = try decode(MangaDexDTO.EntityResponse<MangaDexDTO.Manga>.self, mangaJSON)
        let details = MangaDexSource.makeDetails(response.data, languages: ["ru", "en"])

        // Русское название берётся из altTitles, если основное только на английском.
        XCTAssertEqual(details.summary.title, "Поднятие уровня в одиночку")
        XCTAssertEqual(details.summary.coverURL?.absoluteString,
                       "https://uploads.mangadex.org/covers/abc-123/cover.jpg.256.jpg")
        // Пустое описание приходит как [] — не должно ломать разбор.
        XCTAssertNil(details.description)
        XCTAssertEqual(details.status, .completed)
        XCTAssertEqual(details.authors, ["Chugong", "Dubu"])
        XCTAssertEqual(details.tags, ["Action"])
    }

    func testTitleFallsBackToEnglish() throws {
        let response = try decode(MangaDexDTO.EntityResponse<MangaDexDTO.Manga>.self, mangaJSON)
        XCTAssertEqual(MangaDexSource.title(of: response.data.attributes, languages: ["de"]), "Solo Leveling")
    }

    func testChapterFeedParsingSkipsExternalChapters() throws {
        let json = """
        {
          "result": "ok", "limit": 500, "offset": 0, "total": 2,
          "data": [
            {"id": "ch1", "type": "chapter",
             "attributes": {"volume": "1", "chapter": "1.5", "title": "Пролог", "translatedLanguage": "ru",
                            "externalUrl": null, "publishAt": "2021-05-01T12:00:00+00:00", "pages": 20},
             "relationships": [{"id": "g1", "type": "scanlation_group", "attributes": {"name": "Team"}}]},
            {"id": "ch2", "type": "chapter",
             "attributes": {"volume": null, "chapter": "2", "title": null, "translatedLanguage": "en",
                            "externalUrl": "https://example.com/ch2", "publishAt": null, "pages": 0},
             "relationships": []}
          ]
        }
        """
        let response = try decode(MangaDexDTO.ListResponse<MangaDexDTO.Chapter>.self, json)
        let chapters = response.data.compactMap { MangaDexSource.makeChapter($0, mangaID: "m") }

        XCTAssertEqual(chapters.count, 1)
        let chapter = try XCTUnwrap(chapters.first)
        XCTAssertEqual(chapter.number, 1.5)
        XCTAssertEqual(chapter.volume, "1")
        XCTAssertEqual(chapter.scanlator, "Team")
        XCTAssertEqual(chapter.language, "ru")
        XCTAssertNotNil(chapter.publishedAt)
        XCTAssertEqual(chapter.displayTitle, "Том 1 · Глава 1.5: Пролог")
    }

    func testAtHomePageURLs() throws {
        let json = """
        {"result": "ok", "baseUrl": "https://node.example.org",
         "chapter": {"hash": "h4sh", "data": ["1.png", "2.png"], "dataSaver": ["1.jpg", "2.jpg"]}}
        """
        let atHome = try decode(MangaDexDTO.AtHome.self, json)

        XCTAssertEqual(MangaDexSource.pageURLs(from: atHome, dataSaver: false).map(\.absoluteString),
                       ["https://node.example.org/data/h4sh/1.png", "https://node.example.org/data/h4sh/2.png"])
        XCTAssertEqual(MangaDexSource.pageURLs(from: atHome, dataSaver: true).first?.absoluteString,
                       "https://node.example.org/data-saver/h4sh/1.jpg")
    }
}
