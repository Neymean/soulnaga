import Foundation

enum HTTPError: LocalizedError {
    case badStatus(Int)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .badStatus(429): return "Слишком много запросов. Подождите немного и повторите."
        case .badStatus(let code): return "Ошибка сервера (HTTP \(code))"
        case .invalidURL: return "Некорректный адрес"
        }
    }
}

final class HTTPClient {
    static let shared = HTTPClient()

    let session: URLSession
    let cache: URLCache

    init() {
        cache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20, directory: nil)
        let config = URLSessionConfiguration.default
        config.urlCache = cache
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": "SoulNaga/0.1 (iOS manga reader)"]
        session = URLSession(configuration: config)
    }

    func data(from url: URL) async throws -> Data {
        try await data(for: URLRequest(url: url))
    }

    func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.badStatus(http.statusCode)
        }
        return data
    }

    func decode<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        let data = try await data(from: url)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
