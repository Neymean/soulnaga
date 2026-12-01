import Foundation

/// Ответы MangaDex API v5 (https://api.mangadex.org/docs/).
enum MangaDexDTO {
    struct ListResponse<T: Decodable>: Decodable {
        let data: [T]
        let limit: Int
        let offset: Int
        let total: Int
    }

    struct EntityResponse<T: Decodable>: Decodable {
        let data: T
    }

    /// Локализованная строка `{"en": "...", "ru": "..."}`.
    /// Пустое значение MangaDex отдаёт как `[]` — это тоже обрабатываем.
    struct LocalizedString: Decodable, Equatable {
        let values: [String: String]

        init(_ values: [String: String]) { self.values = values }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            values = (try? container.decode([String: String].self)) ?? [:]
        }

        func value(preferring languages: [String]) -> String? {
            for lang in languages {
                if let v = values[lang], !v.isEmpty { return v }
            }
            return nil
        }

        func best(preferring languages: [String]) -> String? {
            if let v = value(preferring: languages + ["en"]) { return v }
            return values.keys.sorted().compactMap { values[$0] }.first { !$0.isEmpty }
        }
    }

    struct Manga: Decodable {
        let id: String
        let attributes: MangaAttributes
        let relationships: [Relationship]
    }

    struct MangaAttributes: Decodable {
        let title: LocalizedString
        let altTitles: [LocalizedString]?
        let description: LocalizedString?
        let status: String?
        let tags: [Tag]?
    }

    struct Tag: Decodable {
        let attributes: TagAttributes
    }

    struct TagAttributes: Decodable {
        let name: LocalizedString
    }

    struct Relationship: Decodable {
        let id: String
        let type: String
        let attributes: RelationshipAttributes?
    }

    /// Атрибуты связанных сущностей (обложка, автор, группа) — берём только нужное.
    struct RelationshipAttributes: Decodable {
        let fileName: String?
        let name: String?

        private enum CodingKeys: String, CodingKey { case fileName, name }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fileName = try? c.decodeIfPresent(String.self, forKey: .fileName)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
        }
    }

    struct Chapter: Decodable {
        let id: String
        let attributes: ChapterAttributes
        let relationships: [Relationship]
    }

    struct ChapterAttributes: Decodable {
        let volume: String?
        let chapter: String?
        let title: String?
        let translatedLanguage: String?
        let externalUrl: String?
        let publishAt: String?
        let pages: Int?
    }

    struct AtHome: Decodable {
        let baseUrl: String
        let chapter: AtHomeChapter
    }

    struct AtHomeChapter: Decodable {
        let hash: String
        let data: [String]
        let dataSaver: [String]
    }
}
