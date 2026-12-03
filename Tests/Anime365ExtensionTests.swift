import XCTest
@testable import SoulNaga

/// extensions/anime365/source.js на сокращённых реальных ответах API.
/// Ответ /translations/embed — по описанию типов из открытого клиента (без аккаунта его не получить).
final class Anime365ExtensionTests: XCTestCase {
    private let listJSON = """
    {"data":[
      {"id":30414,"isHentai":0,"titles":{"ru":"Провожающая в последний путь Фрирен","romaji":"Sousou no Frieren"},
       "posterUrlSmall":"https://smotret-anime.ru/posters/30414.small.jpg","posterUrl":"https://smotret-anime.ru/posters/30414.jpg"},
      {"id":666,"isHentai":1,"titles":{"romaji":"Hidden"},"posterUrl":"https://smotret-anime.ru/posters/666.jpg"},
      {"id":2400,"isHentai":0,"titles":{"romaji":"Hagane no Renkinjutsushi"},"title":"x / y"}
    ]}
    """

    private let seriesJSON = """
    {"data":{"id":30414,"isAiring":0,"year":2023,"season":"Осень 2023","typeTitle":"ТВ сериал","myAnimeListScore":9.3,
      "numberOfEpisodes":28,"titles":{"ru":"Провожающая в последний путь Фрирен","romaji":"Sousou no Frieren"},
      "posterUrl":"https://smotret-anime.ru/posters/30414.jpg",
      "genres":[{"id":2,"title":"Приключения"},{"id":10,"title":"Фэнтези"}],
      "descriptions":[{"source":"shikimori","value":"Одержав победу над Королём демонов..."}]}}
    """

    private let episodesJSON = """
    {"data":{"id":30414,"episodes":[
      {"id":306115,"episodeFull":"Трейлер","episodeInt":"1","episodeTitle":"","episodeType":"preview","isActive":1,"firstUploadedDateTime":"2023-07-25 18:02:24"},
      {"id":291395,"episodeFull":"1 серия","episodeInt":"1","episodeTitle":"","episodeType":"tv","isActive":1,"firstUploadedDateTime":"2023-09-29 18:05:57"},
      {"id":312552,"episodeFull":"2 серия","episodeInt":"2","episodeTitle":"Конец пути","episodeType":"tv","isActive":1,"firstUploadedDateTime":null},
      {"id":999,"episodeFull":"3 серия","episodeInt":"3","episodeTitle":"","episodeType":"tv","isActive":0}
    ]}}
    """

    private let translationsJSON = """
    {"data":{"id":291395,"translations":[
      {"id":5526683,"typeKind":"sub","typeLang":"ru","authorsSummary":"Crunchyroll","priority":114111,"isActive":1},
      {"id":4912314,"typeKind":"raw","typeLang":"ja","authorsSummary":"Crunchyroll","priority":114070,"isActive":1},
      {"id":5526677,"typeKind":"voice","typeLang":"ru","authorsSummary":"StudioBand [Дубляж]","priority":113931,"isActive":1},
      {"id":5060891,"typeKind":"voice","typeLang":"en","authorsSummary":"Crunchyroll","priority":114071,"isActive":1},
      {"id":1,"typeKind":"voice","typeLang":"ru","authorsSummary":"Выключен","priority":999999,"isActive":0}
    ]}}
    """

    private let voiceEmbedJSON = """
    {"data":{"stream":[{"height":1080,"urls":["https://video.example/1080.mp4"]},{"height":720,"urls":["https://video.example/720.mp4","https://mirror/720.mp4"]}],
     "subtitlesUrl":null,"subtitlesVttUrl":null}}
    """

    private let subEmbedJSON = """
    {"data":{"stream":[{"height":720,"urls":["https://video.example/sub720.mp4"]}],
     "subtitlesUrl":"https://smotret-anime.ru/translations/ass/5526683","subtitlesVttUrl":"https://smotret-anime.ru/translations/vtt/5526683"}}
    """

    private func makeSource(transport: FakeTransport, showAdult: Bool = false) throws -> JSAnimeSource {
        var manifest = TestFiles.manifest(id: "anime365")
        manifest.script = "anime365/source.js"
        return try JSAnimeSource(manifest: manifest, script: try TestFiles.bundledExtensionScript("anime365"),
                                 transport: transport, envProvider: { ["showAdult": showAdult] })
    }

    private func standardTransport() -> FakeTransport {
        FakeTransport([
            ("/api/series?", listJSON),
            ("/api/series/30414?fields=id,episodes", episodesJSON),
            ("/api/series/30414", seriesJSON),
            ("/api/episodes/291395", translationsJSON),
            ("/api/translations/embed/5526677", voiceEmbedJSON),
            ("/api/translations/embed/5526683", subEmbedJSON),
        ])
    }

    private let anime = MangaSummary(id: "30414", sourceID: "anime365", title: "x", coverURL: nil)
    private let episode = Episode(id: "291395", sourceID: "anime365", animeID: "30414", number: 1)

    func testCatalogHidesHentaiAndUsesRussianTitles() async throws {
        let transport = standardTransport()
        let source = try makeSource(transport: transport)

        let result = try await source.browse(query: " фрирен ", page: 1)

        XCTAssertEqual(result.items.map(\.id), ["30414", "2400"])
        XCTAssertEqual(result.items[0].title, "Провожающая в последний путь Фрирен")
        XCTAssertEqual(result.items[1].title, "Hagane no Renkinjutsushi")
        XCTAssertEqual(result.items[0].coverURL?.absoluteString, "https://smotret-anime.com/posters/30414.small.jpg")
        XCTAssertFalse(result.hasMore)
        let url = try XCTUnwrap(transport.requestedURLs.first?.removingPercentEncoding)
        XCTAssertTrue(url.contains("offset=24"), url)
        XCTAssertTrue(url.contains("query=фрирен"), url)
    }

    func testDetails() async throws {
        let source = try makeSource(transport: standardTransport())

        let details = try await source.details(for: anime)

        XCTAssertEqual(details.summary.title, "Провожающая в последний путь Фрирен")
        XCTAssertEqual(details.status, .completed)
        XCTAssertEqual(details.tags, ["ТВ сериал", "Осень 2023", "MAL ★ 9.3", "Приключения", "Фэнтези"])
        let description = try XCTUnwrap(details.description)
        XCTAssertTrue(description.hasPrefix("Sousou no Frieren\n\nОдержав"), description)
        XCTAssertTrue(description.hasSuffix("Эпизодов: 28"), description)
    }

    func testEpisodesSkipTrailersAndInactive() async throws {
        let source = try makeSource(transport: standardTransport())

        let episodes = try await source.episodes(for: anime)

        XCTAssertEqual(episodes.map(\.id), ["291395", "312552"])
        XCTAssertEqual(episodes[0].displayTitle, "Серия 1")
        XCTAssertEqual(episodes[1].displayTitle, "Серия 2: Конец пути")
        XCTAssertNotNil(episodes[0].publishedAt)
    }

    func testStreamsPickRussianVoiceAndListVariants() async throws {
        let source = try makeSource(transport: standardTransport())
        AppSettings.setPreferredVariant(nil, sourceID: "anime365")

        let set = try await source.streams(for: episode)

        XCTAssertEqual(set.variantID, "5526677")
        XCTAssertEqual(set.variants.map(\.id), ["5526677", "5526683", "5060891", "4912314"])
        XCTAssertEqual(set.currentVariant?.title, "Озвучка RU · StudioBand [Дубляж]")
        XCTAssertEqual(set.variants[1].title, "Субтитры RU · Crunchyroll")
        XCTAssertEqual(set.streams.map(\.quality), ["1080p", "720p"])
        XCTAssertEqual(set.streams[1].url.absoluteString, "https://video.example/720.mp4")
        XCTAssertNil(set.subtitlesURL)
    }

    func testExplicitSubtitleVariantReturnsVTT() async throws {
        let source = try makeSource(transport: standardTransport())

        let set = try await source.streams(for: episode, variant: "5526683")

        XCTAssertEqual(set.variantID, "5526683")
        XCTAssertEqual(set.subtitlesURL?.absoluteString, "https://smotret-anime.com/translations/vtt/5526683")
    }

    func testPreferredVariantIsRemembered() async throws {
        let source = try makeSource(transport: standardTransport())
        AppSettings.setPreferredVariant("Субтитры RU · Crunchyroll", sourceID: "anime365")
        defer { AppSettings.setPreferredVariant(nil, sourceID: "anime365") }

        let set = try await source.streams(for: episode)

        XCTAssertEqual(set.variantID, "5526683")
    }

    func testNotLoggedInGivesHint() async throws {
        let transport = FakeTransport(statusRoutes: [
            ("/api/episodes/291395", 200, translationsJSON),
            ("/api/translations/embed/", 403, #"{"error":{"code":403,"message":"You should login first."}}"#),
        ])
        let source = try makeSource(transport: transport)

        do {
            _ = try await source.streams(for: episode)
            XCTFail("ожидалась ошибка")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Войдите в аккаунт Anime365"), error.localizedDescription)
        }
    }

    func testBundledManifestHasLogin() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "extensions"))
        let index = try JSONDecoder().decode(ExtensionRepository.self, from: Data(contentsOf: url))
        let entry = try XCTUnwrap(index.extensions.first { $0.id == "anime365" })
        XCTAssertEqual(entry.type, "anime")
        XCTAssertEqual(entry.loginURL, "https://smotret-anime.com/users/login")
    }
}

final class WebVTTTests: XCTestCase {
    func testParse() {
        let vtt = """
        WEBVTT

        1
        00:00:01.500 --> 00:00:03.000 align:center
        <i>Привет</i>, мир

        00:01:02.000 --> 00:01:04.250
        Строка один
        Строка {\\an8}два &amp; три

        плохой блок без таймингов
        """
        let cues = WebVTT.parse(vtt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0], SubtitleCue(start: 1.5, end: 3, text: "Привет, мир"))
        XCTAssertEqual(cues[1].start, 62)
        XCTAssertEqual(cues[1].end, 64.25)
        XCTAssertEqual(cues[1].text, "Строка один\nСтрока два & три")
        XCTAssertEqual(WebVTT.text(at: 2, in: cues), "Привет, мир")
        XCTAssertNil(WebVTT.text(at: 3, in: cues))
        XCTAssertNil(WebVTT.text(at: 10, in: cues))
    }

    func testSRTCommaTimes() {
        let srt = "1\r\n00:00:00,500 --> 00:00:01,000\r\nHi\r\n"
        XCTAssertEqual(WebVTT.parse(srt), [SubtitleCue(start: 0.5, end: 1, text: "Hi")])
    }
}
