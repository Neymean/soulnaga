import XCTest
@testable import SoulNaga

/// Прогоняем extensions/aniliberty/source.js на сокращённых реальных ответах API v1.
final class AniLibertyExtensionTests: XCTestCase {
    private let catalogJSON = """
    {"data":[
      {"id":10359,"name":{"main":"Ночь дурака","english":"Fool Night"},"alias":"fool-night",
       "poster":{"src":"/storage/p/10359/src.jpg","preview":"/storage/p/10359/preview.jpg",
                 "optimized":{"src":"/storage/p/10359/o-src.webp","preview":"/storage/p/10359/o-preview.webp"}}},
      {"id":413,"name":{"main":"Наруто Ураганные хроники"},"alias":"naruto",
       "poster":{"src":"https://cdn.example/413.jpg"}}
    ],
    "meta":{"pagination":{"total":1946,"count":2,"per_page":24,"current_page":1,"total_pages":973}}}
    """

    private let lastPageJSON = """
    {"data":[{"id":1,"name":{"main":"Последний"},"poster":{}}],
     "meta":{"pagination":{"total":1,"count":1,"per_page":24,"current_page":3,"total_pages":3}}}
    """

    private let releaseJSON = """
    {"id":413,"year":2007,"name":{"main":"Наруто Ураганные хроники","english":"Naruto: Shippuuden","alternative":null},
     "type":{"value":"TV","description":"ТВ"},"season":{"value":null,"description":null},
     "age_rating":{"value":"R16_PLUS","label":"16+","is_adult":false},
     "poster":{"optimized":{"preview":"/storage/p/413/o-preview.webp"}},
     "is_ongoing":false,"is_blocked_by_copyrights":false,"episodes_total":450,
     "description":"Приключения продолжаются!",
     "genres":[{"id":27,"name":"Приключения"},{"id":1,"name":"Экшен"}],
     "episodes":[
       {"id":"ep-371","name":"Второй","ordinal":371,"opening":{"start":1,"stop":100},"ending":{"start":null,"stop":null},
        "preview":{"src":null,"optimized":{"preview":"/storage/e/371.webp"}},"duration":1400,"published_at":"2019-09-28T21:27:41+00:00"},
       {"id":"ep-370","name":null,"ordinal":370,"preview":{"src":null,"optimized":{"preview":null}},"duration":1380,"published_at":null}
     ]}
    """

    private let episodeJSON = """
    {"id":"ep-371","ordinal":371,"opening":{"start":1,"stop":100},"ending":{"start":null,"stop":null},
     "hls_480":"https://cache.example/371/480/index.m3u8","hls_720":"https://cache.example/371/720/index.m3u8","hls_1080":null}
    """

    private let emptyEpisodeJSON = """
    {"id":"ep-370","ordinal":370,"hls_480":null,"hls_720":null,"hls_1080":null}
    """

    private func makeSource(showAdult: Bool = false) throws -> (JSAnimeSource, FakeTransport) {
        let transport = FakeTransport([
            ("/anime/catalog/releases?page=3", lastPageJSON),
            ("/anime/catalog/releases", catalogJSON),
            ("/anime/releases/episodes/ep-371", episodeJSON),
            ("/anime/releases/episodes/ep-370", emptyEpisodeJSON),
            ("/anime/releases/413", releaseJSON),
        ])
        var manifest = TestFiles.manifest(id: "aniliberty")
        manifest.script = "aniliberty/source.js"
        let source = try JSAnimeSource(manifest: manifest, script: try TestFiles.bundledExtensionScript("aniliberty"),
                                       transport: transport, envProvider: { ["showAdult": showAdult] })
        return (source, transport)
    }

    private let anime = MangaSummary(id: "413", sourceID: "aniliberty", title: "x", coverURL: nil)

    func testCatalog() async throws {
        let (source, transport) = try makeSource()

        let result = try await source.browse(query: nil, page: 0)

        XCTAssertEqual(result.items.map(\.id), ["10359", "413"])
        XCTAssertEqual(result.items[0].title, "Ночь дурака")
        XCTAssertEqual(result.items[0].coverURL?.absoluteString, "https://aniliberty.top/storage/p/10359/o-preview.webp")
        XCTAssertEqual(result.items[1].coverURL?.absoluteString, "https://cdn.example/413.jpg")
        XCTAssertTrue(result.hasMore)

        let url = try XCTUnwrap(transport.requestedURLs.first?.removingPercentEncoding)
        XCTAssertTrue(url.contains("page=1"), url)
        XCTAssertTrue(url.contains("f[sorting]=FRESH_AT_DESC"), url)
        XCTAssertTrue(url.contains("R16_PLUS"), url)
        XCTAssertFalse(url.contains("R18_PLUS"), url)
    }

    func testSearchAndLastPage() async throws {
        let (source, transport) = try makeSource(showAdult: true)

        let last = try await source.browse(query: nil, page: 2)
        XCTAssertFalse(last.hasMore)

        _ = try await source.browse(query: " наруто ", page: 0)
        let url = try XCTUnwrap(transport.requestedURLs.last?.removingPercentEncoding)
        XCTAssertTrue(url.contains("f[search]=наруто"), url)
        XCTAssertTrue(url.contains("RATING_DESC"), url)
        XCTAssertTrue(url.contains("R18_PLUS"), url)
    }

    func testDetails() async throws {
        let (source, _) = try makeSource()

        let details = try await source.details(for: anime)

        XCTAssertEqual(details.summary.title, "Наруто Ураганные хроники")
        XCTAssertEqual(details.summary.coverURL?.absoluteString, "https://aniliberty.top/storage/p/413/o-preview.webp")
        XCTAssertEqual(details.status, .completed)
        XCTAssertEqual(details.tags, ["ТВ", "2007", "16+", "Приключения", "Экшен"])
        let description = try XCTUnwrap(details.description)
        XCTAssertTrue(description.hasPrefix("Naruto: Shippuuden"), description)
        XCTAssertTrue(description.contains("Эпизодов: 2 из 450"), description)
    }

    func testEpisodesSortedAscending() async throws {
        let (source, _) = try makeSource()

        let episodes = try await source.episodes(for: anime)

        XCTAssertEqual(episodes.map(\.id), ["ep-370", "ep-371"])
        XCTAssertEqual(episodes[1].displayTitle, "Серия 371: Второй")
        XCTAssertEqual(episodes[0].displayTitle, "Серия 370")
        XCTAssertEqual(episodes[1].duration, 1400)
        XCTAssertEqual(episodes[1].thumbnailURL?.absoluteString, "https://aniliberty.top/storage/e/371.webp")
        XCTAssertNil(episodes[0].thumbnailURL)
        XCTAssertEqual(episodes[1].publishedAt, ISO8601DateFormatter().date(from: "2019-09-28T21:27:41Z"))
    }

    func testStreamsWithOpening() async throws {
        let (source, _) = try makeSource()
        let episode = Episode(id: "ep-371", sourceID: "aniliberty", animeID: "413", number: 371)

        let set = try await source.streams(for: episode)

        XCTAssertEqual(set.streams.map(\.quality), ["720p", "480p"])
        XCTAssertEqual(set.opening, SkipRange(start: 1, stop: 100))
        XCTAssertNil(set.ending)
        XCTAssertEqual(set.preferred(nil)?.quality, "720p")
        XCTAssertEqual(set.preferred("480p")?.quality, "480p")
        XCTAssertEqual(set.preferred("1080p")?.quality, "720p")
    }

    func testStreamsMissingThrowsReadableError() async throws {
        let (source, _) = try makeSource()
        let episode = Episode(id: "ep-370", sourceID: "aniliberty", animeID: "413", number: 370)

        do {
            _ = try await source.streams(for: episode)
            XCTFail("ожидалась ошибка")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("нет видео"), error.localizedDescription)
        }
    }

    func testBundledManifestIsAnime() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "extensions"))
        let index = try JSONDecoder().decode(ExtensionRepository.self, from: Data(contentsOf: url))
        let entry = try XCTUnwrap(index.extensions.first { $0.id == "aniliberty" })
        XCTAssertEqual(entry.type, "anime")
    }
}

final class AnimeModelTests: XCTestCase {
    func testSkipRange() {
        let range = SkipRange(start: 10, stop: 100)
        XCTAssertFalse(range.contains(5))
        XCTAssertTrue(range.contains(10))
        XCTAssertTrue(range.contains(98))
        XCTAssertFalse(range.contains(99.5))
    }

    func testWatchedThreshold() {
        XCTAssertFalse(WatchStore.isFinished(position: 600, duration: 1400))
        XCTAssertTrue(WatchStore.isFinished(position: 1290, duration: 1400))
        XCTAssertTrue(WatchStore.isFinished(position: 1270, duration: 1400)) // < 2 минут до конца
        XCTAssertFalse(WatchStore.isFinished(position: 10, duration: 0))
    }

    func testDurationFormat() {
        XCTAssertEqual(DurationFormat.clock(125), "2:05")
        XCTAssertEqual(DurationFormat.clock(3725), "1:02:05")
        XCTAssertEqual(DurationFormat.short(1400), "23 мин")
        XCTAssertEqual(DurationFormat.short(5400), "1 ч 30 мин")
    }

    func testStreamSetDecodesPlainArray() throws {
        let data = Data(#"[{"url":"https://x/1.m3u8","quality":"1080p","headers":{"Referer":"https://x/"}}]"#.utf8)
        let set = try JSONDecoder().decode(JSStreamSet.self, from: data)
        XCTAssertEqual(set.streams.first?.headers?["Referer"], "https://x/")
        XCTAssertNil(set.opening)
    }
}
