import Foundation

/// Описание расширения (manifest.json / запись в index.json репозитория).
struct ExtensionManifest: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let version: Int
    let lang: String
    /// "manga" или "anime"
    let type: String?
    let nsfw: Bool?
    let description: String?
    /// SF Symbol для иконки
    let icon: String?
    /// Путь к скрипту относительно index.json
    var script: String
    /// Заголовки для загрузки картинок (например Referer)
    let imageHeaders: [String: String]?
    /// Страница входа на сайт: приложение откроет её во встроенном браузере и сохранит cookie.
    var loginURL: String? = nil

    var isValidID: Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
            && id.allSatisfy(\.isASCII)
    }
}

/// index.json репозитория расширений.
struct ExtensionRepository: Codable {
    let name: String
    let extensions: [ExtensionManifest]
}

struct AvailableExtension: Identifiable, Hashable {
    let manifest: ExtensionManifest
    let scriptURL: URL
    let repositoryName: String

    var id: String { "\(repositoryName)/\(manifest.id)" }
}

// MARK: - Ответы скриптов

struct JSMangaItem: Decodable {
    let id: String
    let title: String
    let cover: String?
}

struct JSBrowseResult: Decodable {
    let items: [JSMangaItem]
    let hasMore: Bool?
}

struct JSDetails: Decodable {
    let title: String?
    let cover: String?
    let description: String?
    let authors: [String]?
    let status: String?
    let tags: [String]?
}

struct JSChapter: Decodable {
    let id: String
    let number: Double?
    let volume: String?
    let title: String?
    let lang: String?
    let scanlator: String?
    /// Unix time в миллисекундах
    let date: Double?
}

/// Страница: либо строка-URL, либо { url, headers }.
struct JSPage: Decodable {
    let url: String
    let headers: [String: String]?

    private enum CodingKeys: String, CodingKey { case url, headers }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            url = single
            headers = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers)
    }
}

// MARK: - Аниме

struct JSEpisode: Decodable {
    let id: String
    let number: Double?
    let title: String?
    let thumbnail: String?
    let duration: Double?
    let date: Double?
}

struct JSStream: Decodable {
    let url: String
    let quality: String?
    let headers: [String: String]?
}

struct JSVariant: Decodable {
    let id: String
    let title: String
}

struct JSSkip: Decodable {
    let start: Double
    let stop: Double
}

/// streams(): либо массив потоков, либо { streams, opening, ending }.
struct JSStreamSet: Decodable {
    let streams: [JSStream]
    let opening: JSSkip?
    let ending: JSSkip?
    /// Варианты (озвучки/субтитры) и выбранный
    var variants: [JSVariant]? = nil
    var variant: String? = nil
    /// WebVTT-субтитры для выбранного варианта
    var subtitles: String? = nil

    private enum CodingKeys: String, CodingKey { case streams, opening, ending, variants, variant, subtitles }

    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([JSStream].self) {
            streams = list
            opening = nil
            ending = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        streams = try c.decode([JSStream].self, forKey: .streams)
        opening = try c.decodeIfPresent(JSSkip.self, forKey: .opening)
        ending = try c.decodeIfPresent(JSSkip.self, forKey: .ending)
        variants = try c.decodeIfPresent([JSVariant].self, forKey: .variants)
        variant = try c.decodeIfPresent(String.self, forKey: .variant)
        subtitles = try c.decodeIfPresent(String.self, forKey: .subtitles)
    }
}
