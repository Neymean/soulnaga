import XCTest
@testable import SoulNaga

/// Прогоняем extensions/desu/source.js на сокращённых реальных ответах desu.uno.
final class DesuExtensionTests: XCTestCase {
    private let catalogHTML = """
    <html><body>
    <span class="pageNavHeader">Страница 1 из 149</span>
    <ol class="section memberList" style="margin: 0px;">
      <li class="primaryContent memberListItem">
        <a href="manga/one-piece.12/" class="avatar NoOverlay PreviewTooltip age_12_plus" style="float: left;">
          <span class="img" style="background-image: url('https://static.desu.uno/data/manga/covers/preview/12.jpg?1654158596');" title="Ван Пис (One Piece)"></span>
        </a>
        <div style="margin-left: 115px;">
          <h3><a href="manga/one-piece.12/" class="animeTitle oTitle" title="Ван Пис (One Piece)">One Piece</a></h3>
          <div class="dimmed oTitle"><span style="font-weight: bold;" itemprop="title">Ван Пис</span></div>
        </div>
      </li>
      <li class="primaryContent memberListItem">
        <a href="manga/secret-class.2273/" class="avatar NoOverlay PreviewTooltip age_18_plus" style="float: left;">
          <span class="img" style="background-image: url('https://static.desu.uno/data/manga/covers/preview/2273.jpg');"></span>
        </a>
        <div><h3><a href="manga/secret-class.2273/" class="animeTitle oTitle">Secret Class</a></h3>
        <div class="dimmed oTitle"><span>Тайное обучение</span></div></div>
      </li>
      <li class="primaryContent memberListItem">
        <a href="manga/no-russian.77/" class="avatar NoOverlay">
          <span class="img" style="background-image: url(/data/manga/covers/preview/77.jpg);"></span>
        </a>
        <div><h3><a href="manga/no-russian.77/" class="animeTitle">Only Original</a></h3></div>
      </li>
    </ol>
    </body></html>
    """

    private let searchJSON = #"""
    {"templateHtml": "<ul class=\"AniMangaSearchList\"><li class=\"AniMangaSearchCard\"><a href=\"manga/berserk-of-gluttony.1720/\" class=\"AniMangaSearchCard__link\"><img src=\"https://static.desu.uno/data/manga/covers/x120/1720.jpg\" class=\"AniMangaSearchCard__cover\" /><span class=\"AniMangaSearchCard__body\"><span class=\"AniMangaSearchCard__title\">Ненасытный Берсерк</span><span class=\"AniMangaSearchCard__subtitle\">Berserk of Gluttony</span></span></a></li><li class=\"AniMangaSearchCard\"><a href=\"manga/broken-link/\" class=\"AniMangaSearchCard__link\"></a></li></ul>", "css": [], "js": [], "title": ""}
    """#

    private let detailsJSON = """
    {"manga":{"id":1720,"name":"Berserk of Gluttony","russian":"Ненасытный Берсерк","kind":"manga","status":"ongoing",
      "trans_status":"continued","content_rating":"16_plus","score":{"value":8.79,"votes":444},
      "cover":{"preview":"https://static.desu.uno/data/manga/covers/preview/1720.jpg"},
      "synonyms":["Boushoku no Berserk"],"description":"Описание.",
      "genres":[{"genre_id":1,"name":"Фэнтези"},{"genre_id":2,"name":"Экшен"}],
      "authors":[{"author_id":1,"name":"Ichino Isshiki"}]}}
    """

    private let chaptersJSON = """
    {"chapters":[
      {"id":571570,"volume":"10","number":"66","title":null,"publish_date":1731018006,"is_readable":true},
      {"id":571000,"volume":"10","number":"65.5","title":"Экстра","publish_date":1730000000,"is_readable":true},
      {"id":500000,"volume":"9","number":"60","title":null,"publish_date":1720000000,"is_readable":false},
      {"id":127044,"volume":"1","number":"0","title":"Пролог","publish_date":1535362866,"is_readable":true}
    ]}
    """

    private let pagesJSON = """
    {"chapter":{"id":571570,"pages":[
      {"page":2,"url":"https://img1.desu.uno/manga/rus/b/p002.webp"},
      {"page":1,"url":"https://img1.desu.uno/manga/rus/b/p001.webp"}
    ]}}
    """

    private func makeSource(showAdult: Bool = false) throws -> (JSSource, FakeTransport) {
        let transport = FakeTransport([
            ("/manga/search/", searchJSON),
            ("/api/manga/1720/chapters/571570", pagesJSON),
            ("/api/manga/1720/chapters", chaptersJSON),
            ("/api/manga/1720/", detailsJSON),
            ("desu.uno/manga/?", catalogHTML),
        ])
        var manifest = TestFiles.manifest(id: "desu")
        manifest.script = "desu/source.js"
        let source = try JSSource(manifest: manifest, script: try TestFiles.bundledExtensionScript("desu"),
                                  transport: transport,
                                  envProvider: { ["showAdult": showAdult, "throttleMs": 0] })
        return (source, transport)
    }

    private let manga = MangaSummary(id: "1720", sourceID: "desu", title: "x", coverURL: nil)

    func testCatalogParsesHTMLAndHidesAdult() async throws {
        let (source, transport) = try makeSource()

        let result = try await source.browse(query: nil, page: 0)

        XCTAssertEqual(result.items.map(\.id), ["12", "77"])
        XCTAssertEqual(result.items.map(\.title), ["Ван Пис", "Only Original"])
        XCTAssertEqual(result.items[0].coverURL?.absoluteString,
                       "https://static.desu.uno/data/manga/covers/preview/12.jpg?1654158596")
        XCTAssertEqual(result.items[1].coverURL?.absoluteString, "https://desu.uno/data/manga/covers/preview/77.jpg")
        XCTAssertTrue(result.hasMore)
        XCTAssertTrue(try XCTUnwrap(transport.requestedURLs.first).contains("status=no18plus"))
    }

    func testCatalogShowsAdultWhenAllowedAndPaginates() async throws {
        let (source, transport) = try makeSource(showAdult: true)

        let result = try await source.browse(query: nil, page: 1)

        XCTAssertEqual(result.items.map(\.id), ["12", "2273", "77"])
        let url = try XCTUnwrap(transport.requestedURLs.first)
        XCTAssertTrue(url.contains("page=2"), url)
        XCTAssertFalse(url.contains("no18plus"), url)
    }

    func testSearchPostsFormAndParsesFragment() async throws {
        let (source, transport) = try makeSource()

        let result = try await source.browse(query: " берсерк ", page: 0)

        XCTAssertEqual(result.items.map(\.id), ["1720"])
        XCTAssertEqual(result.items.first?.title, "Ненасытный Берсерк")
        XCTAssertEqual(result.items.first?.coverURL?.absoluteString,
                       "https://static.desu.uno/data/manga/covers/preview/1720.jpg")
        XCTAssertFalse(result.hasMore)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.hasPrefix("q=%D0%B1%D0%B5%D1%80%D1%81%D0%B5%D1%80%D0%BA&type=manga"), body)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Requested-With"), "XMLHttpRequest")

        let second = try await source.browse(query: "берсерк", page: 1)
        XCTAssertTrue(second.items.isEmpty, "у поиска нет второй страницы")
    }

    func testDetails() async throws {
        let (source, _) = try makeSource()

        let details = try await source.details(for: manga)

        XCTAssertEqual(details.summary.title, "Ненасытный Берсерк")
        XCTAssertEqual(details.status, .ongoing)
        XCTAssertEqual(details.authors, ["Ichino Isshiki"])
        XCTAssertEqual(details.tags, ["Манга", "16+", "Фэнтези", "Экшен"])
        let description = try XCTUnwrap(details.description)
        XCTAssertTrue(description.contains("Berserk of Gluttony"))
        XCTAssertTrue(description.contains("★ 8.79"))
        XCTAssertTrue(description.hasSuffix("Описание."))
    }

    func testChaptersSkipUnreadableAndConvertDates() async throws {
        let (source, _) = try makeSource()

        let chapters = try await source.chapters(for: manga)

        XCTAssertEqual(chapters.map(\.id), ["571570", "571000", "127044"])
        XCTAssertEqual(chapters[1].number, 65.5)
        XCTAssertEqual(chapters[1].displayTitle, "Том 10 · Глава 65.5: Экстра")
        XCTAssertEqual(chapters[2].number, 0)
        XCTAssertEqual(chapters[0].publishedAt, Date(timeIntervalSince1970: 1731018006))
    }

    func testPagesAreSortedAndUseReferer() async throws {
        let (source, _) = try makeSource()
        let chapter = Chapter(id: "571570", sourceID: "desu", mangaID: "1720", number: 66, volume: "10",
                              title: nil, language: "ru", scanlator: nil, publishedAt: nil)

        let pages = try await source.pages(for: chapter)

        XCTAssertEqual(pages.map(\.url.lastPathComponent), ["p001.webp", "p002.webp"])
        XCTAssertEqual(pages.first?.headers["Referer"], "https://example.org/") // из манифеста теста
    }

    func testBundledManifestHasReferer() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "extensions"))
        let index = try JSONDecoder().decode(ExtensionRepository.self, from: Data(contentsOf: url))
        let desu = try XCTUnwrap(index.extensions.first { $0.id == "desu" })
        XCTAssertEqual(desu.imageHeaders?["Referer"], "https://desu.uno/")
        XCTAssertEqual(desu.nsfw, true)
    }
}
