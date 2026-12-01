import Foundation

/// Краткая карточка манги — то, что показывается в сетке поиска и библиотеки.
struct MangaSummary: Identifiable, Hashable, Codable {
    let id: String
    let sourceID: String
    var title: String
    var coverURL: URL?

    /// Уникальный ключ манги среди всех источников.
    var key: String { "\(sourceID):\(id)" }
}

enum PublicationStatus: String, Codable {
    case ongoing, completed, hiatus, cancelled, unknown

    var localized: String {
        switch self {
        case .ongoing: return "Выходит"
        case .completed: return "Завершена"
        case .hiatus: return "Перерыв"
        case .cancelled: return "Заброшена"
        case .unknown: return "Статус неизвестен"
        }
    }
}

struct MangaDetails: Hashable {
    var summary: MangaSummary
    var description: String?
    var authors: [String]
    var status: PublicationStatus
    var tags: [String]
}

struct Chapter: Identifiable, Hashable, Codable {
    let id: String
    let sourceID: String
    let mangaID: String
    var number: Double?
    var volume: String?
    var title: String?
    var language: String?
    var scanlator: String?
    var publishedAt: Date?

    var key: String { "\(sourceID):\(id)" }

    var displayTitle: String {
        var parts: [String] = []
        if let volume, !volume.isEmpty { parts.append("Том \(volume)") }
        if let number { parts.append("Глава \(Chapter.format(number))") }
        let base = parts.joined(separator: " · ")
        if let title, !title.isEmpty {
            return base.isEmpty ? title : "\(base): \(title)"
        }
        return base.isEmpty ? "Без номера" : base
    }

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 3
        f.usesGroupingSeparator = false
        return f
    }()

    /// 10 → "10", 10.5 → "10.5"
    static func format(_ number: Double) -> String {
        numberFormatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }

    /// Сортировка «новые сверху»: по номеру главы по убыванию,
    /// главы без номера — в конце, исходный порядок при равенстве сохраняется.
    static func sortedDescending(_ chapters: [Chapter]) -> [Chapter] {
        chapters.enumerated().sorted { lhs, rhs in
            switch (lhs.element.number, rhs.element.number) {
            case let (a?, b?):
                if a != b { return a > b }
                return lhs.offset < rhs.offset
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return lhs.offset < rhs.offset
            }
        }
        .map(\.element)
    }
}

struct SearchResult {
    var items: [MangaSummary]
    var hasMore: Bool
}

enum NaturalSort {
    /// "ch2" < "ch10" — как сортирует Finder.
    static func less(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
