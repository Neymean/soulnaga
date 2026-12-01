import Foundation
@testable import SoulNaga

/// Подставной HTTP: отвечает заготовленными телами по подстроке URL (первое совпадение).
final class FakeTransport: HTTPTransport {
    private let routes: [(match: String, status: Int, body: String)]
    private let lock = NSLock()
    private var _requests: [URLRequest] = []

    init(_ routes: [(String, String)]) {
        self.routes = routes.map { ($0.0, 200, $0.1) }
    }

    init(statusRoutes: [(String, Int, String)]) {
        self.routes = statusRoutes.map { ($0.0, $0.1, $0.2) }
    }

    var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    var requestedURLs: [String] { requests.compactMap { $0.url?.absoluteString } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock(); _requests.append(request); lock.unlock()
        let url = request.url!
        let route = routes.first { url.absoluteString.contains($0.match) }
        let response = HTTPURLResponse(url: url, statusCode: route?.status ?? 404, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        return (Data((route?.body ?? "not found").utf8), response)
    }
}

enum TestFiles {
    static func bundledExtensionScript(_ id: String) throws -> String {
        guard let url = Bundle.main.url(forResource: "source", withExtension: "js",
                                        subdirectory: "extensions/\(id)") else {
            throw NSError(domain: "tests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "extensions/\(id)/source.js не найден в бандле"])
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func manifest(id: String, version: Int = 1, script: String = "source.js") -> ExtensionManifest {
        ExtensionManifest(id: id, name: id.capitalized, version: version, lang: "ru", type: "manga", nsfw: false,
                          description: nil, icon: nil, script: script, imageHeaders: ["Referer": "https://example.org/"])
    }
}
