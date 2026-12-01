import XCTest
@testable import SoulNaga

final class JSRuntimeTests: XCTestCase {
    private let manifest = TestFiles.manifest(id: "test")

    func testAsyncMethodWithHttpAndEnv() async throws {
        let script = """
        globalThis.source = {
          async browse({ query, page }) {
            const data = await http.getJSON('https://api.example.org/list?' + buildQuery({ q: query, 'lang[]': env.languages }));
            return { items: data.items.map(x => ({ id: String(x.id), title: x.name + ' p' + page, cover: null })), hasMore: false };
          },
          async details() { return {}; },
          async chapters() { return []; },
          async pages() { return []; },
        };
        """
        let transport = FakeTransport([("api.example.org/list", #"{"items":[{"id":1,"name":"Берсерк"}]}"#)])
        let source = try JSSource(manifest: manifest, script: script, transport: transport,
                                  envProvider: { ["languages": ["ru", "en"]] })

        let result = try await source.browse(query: "бер сёрк", page: 2)

        XCTAssertEqual(result.items.map(\.title), ["Берсерк p2"])
        XCTAssertEqual(result.items.first?.id, "1")
        XCTAssertEqual(result.items.first?.sourceID, "test")
        let url = try XCTUnwrap(transport.requestedURLs.first)
        XCTAssertTrue(url.contains("lang%5B%5D=ru&lang%5B%5D=en"), url)
        XCTAssertTrue(url.contains("q=%D0%B1%D0%B5%D1%80%20%D1%81%D1%91%D1%80%D0%BA"), url)
    }

    func testPostJSONSendsBodyAndHeaders() async throws {
        let script = """
        globalThis.source = {
          async browse() {
            const res = await http.postJSON('https://api.example.org/graphql', { query: '{ x }' }, { 'X-Test': '1' });
            return { items: [{ id: res.ok, title: 't' }] };
          },
        };
        """
        let transport = FakeTransport([("graphql", #"{"ok":"yes"}"#)])
        let source = try JSSource(manifest: manifest, script: script, transport: transport, envProvider: { [:] })

        let result = try await source.browse(query: nil, page: 0)

        XCTAssertEqual(result.items.first?.id, "yes")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.httpBody.map { String(decoding: $0, as: UTF8.self) }, #"{"query":"{ x }"}"#)
    }

    func testJSErrorIsPropagatedWithMessage() async throws {
        let script = """
        globalThis.source = { async browse() { throw new Error('сайт недоступен'); } };
        """
        let source = try JSSource(manifest: manifest, script: script, transport: FakeTransport([]), envProvider: { [:] })
        do {
            _ = try await source.browse(query: nil, page: 0)
            XCTFail("должна быть ошибка")
        } catch {
            XCTAssertEqual(error.localizedDescription, "сайт недоступен")
        }
    }

    func testHttpErrorStatusThrows() async throws {
        let script = """
        globalThis.source = { async browse() { await http.getJSON('https://api.example.org/x'); return { items: [] }; } };
        """
        let transport = FakeTransport(statusRoutes: [("api.example.org/x", 503, "down")])
        let source = try JSSource(manifest: manifest, script: script, transport: transport, envProvider: { [:] })
        do {
            _ = try await source.browse(query: nil, page: 0)
            XCTFail("должна быть ошибка")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("503"), error.localizedDescription)
        }
    }

    func testMissingMethodGivesClearError() async throws {
        let script = "globalThis.source = {};"
        let source = try JSSource(manifest: manifest, script: script, transport: FakeTransport([]), envProvider: { [:] })
        do {
            _ = try await source.chapters(for: MangaSummary(id: "1", sourceID: "test", title: "t", coverURL: nil))
            XCTFail("должна быть ошибка")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("chapters"), error.localizedDescription)
        }
    }

    func testSyntaxErrorFailsOnLoad() {
        XCTAssertThrowsError(try JSRuntime(name: "broken", script: "globalThis.source = {", transport: FakeTransport([])))
        XCTAssertThrowsError(try JSRuntime(name: "nosource", script: "var x = 1;", transport: FakeTransport([])))
    }

    func testPagesAcceptStringsAndObjectsAndMergeImageHeaders() async throws {
        let script = """
        globalThis.source = {
          async pages() {
            return ['https://img.example.org/1.jpg', { url: 'https://img.example.org/2.jpg', headers: { 'Referer': 'https://other.org/' } }];
          },
        };
        """
        let source = try JSSource(manifest: manifest, script: script, transport: FakeTransport([]), envProvider: { [:] })
        let chapter = Chapter(id: "c", sourceID: "test", mangaID: "m", number: 1, volume: nil, title: nil,
                              language: nil, scanlator: nil, publishedAt: nil)

        let pages = try await source.pages(for: chapter)

        XCTAssertEqual(pages.map(\.url.lastPathComponent), ["1.jpg", "2.jpg"])
        XCTAssertEqual(pages[0].headers["Referer"], "https://example.org/")  // из манифеста
        XCTAssertEqual(pages[1].headers["Referer"], "https://other.org/")    // переопределено страницей
    }

    func testParallelCallsDoNotInterfere() async throws {
        let script = """
        globalThis.source = {
          async browse({ query }) {
            const data = await http.getJSON('https://api.example.org/echo/' + query);
            return { items: [{ id: data.v, title: query }] };
          },
        };
        """
        let transport = FakeTransport([("echo/a", #"{"v":"A"}"#), ("echo/b", #"{"v":"B"}"#), ("echo/c", #"{"v":"C"}"#)])
        let source = try JSSource(manifest: manifest, script: script, transport: transport, envProvider: { [:] })

        async let a = source.browse(query: "a", page: 0)
        async let b = source.browse(query: "b", page: 0)
        async let c = source.browse(query: "c", page: 0)
        let results = try await [a, b, c].map { $0.items.first?.id }

        XCTAssertEqual(results, ["A", "B", "C"])
    }
    func testHTMLSelectAndNestedSelection() async throws {
        let script = """
        globalThis.source = {
          async browse() {
            const page = '<div><ul><li class="item" data-id="1"><a href="/a">Первый</a> <b>x</b></li><li class="item" data-id="2"><a href="/b">Второй</a></li></ul></div>';
            const doc = html.parse(page);
            const items = doc.select('li.item').map(li => ({
              id: li.attr('data-id'),
              title: li.selectFirst('a').text + '|' + li.selectFirst('a').attr('href') + '|' + (li.selectFirst('i') === null),
            }));
            const none = html.selectFirst(page, '.missing');
            return { items, hasMore: none === null };
          },
        };
        """
        let source = try JSSource(manifest: manifest, script: script, transport: FakeTransport([]), envProvider: { [:] })

        let result = try await source.browse(query: nil, page: 0)

        XCTAssertEqual(result.items.map(\.id), ["1", "2"])
        XCTAssertEqual(result.items.map(\.title), ["Первый|/a|true", "Второй|/b|true"])
        XCTAssertTrue(result.hasMore)
    }

    func testSleepResolves() async throws {
        let script = """
        globalThis.source = { async browse() { const t = Date.now(); await sleep(50); return { items: [{ id: String(Date.now() - t >= 40), title: 't' }] }; } };
        """
        let source = try JSSource(manifest: manifest, script: script, transport: FakeTransport([]), envProvider: { [:] })
        let result = try await source.browse(query: nil, page: 0)
        XCTAssertEqual(result.items.first?.id, "true")
    }
}
