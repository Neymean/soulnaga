import Foundation

struct Episode: Identifiable, Hashable {
    let id: String
    let sourceID: String
    let animeID: String
    var number: Double?
    var title: String?
    var thumbnailURL: URL?
    /// Длительность в секундах
    var duration: Double?
    var publishedAt: Date?

    var key: String { "\(sourceID):\(id)" }

    var displayTitle: String {
        let base = number.map { "Серия \(Chapter.format($0))" } ?? "Серия"
        if let title, !title.isEmpty { return "\(base): \(title)" }
        return base
    }

    static func sortedAscending(_ episodes: [Episode]) -> [Episode] {
        episodes.enumerated().sorted { lhs, rhs in
            switch (lhs.element.number, rhs.element.number) {
            case let (a?, b?): return a == b ? lhs.offset < rhs.offset : a < b
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return lhs.offset < rhs.offset
            }
        }
        .map(\.element)
    }
}

struct VideoStream: Identifiable, Hashable {
    let url: URL
    let quality: String
    var headers: [String: String] = [:]

    var id: String { "\(quality)|\(url.absoluteString)" }
}

/// Отрезок для «Пропустить опенинг/эндинг» (секунды).
struct SkipRange: Hashable {
    let start: Double
    let stop: Double

    func contains(_ time: Double) -> Bool { time >= start && time < stop - 1 }
}

/// Озвучка или субтитры от конкретной команды.
struct StreamVariant: Identifiable, Hashable {
    let id: String
    let title: String
}

struct StreamSet: Hashable {
    var streams: [VideoStream]
    var opening: SkipRange?
    var ending: SkipRange?
    var variants: [StreamVariant] = []
    var variantID: String?
    var subtitlesURL: URL?

    var currentVariant: StreamVariant? { variants.first { $0.id == variantID } }

    /// Поток нужного качества или лучший доступный.
    func preferred(_ quality: String?) -> VideoStream? {
        if let quality, let match = streams.first(where: { $0.quality == quality }) { return match }
        return streams.max { Self.rank($0.quality) < Self.rank($1.quality) }
    }

    static func rank(_ quality: String) -> Int {
        Int(quality.filter(\.isNumber)) ?? 0
    }
}

enum DurationFormat {
    /// 1420 → "24 мин", 5400 → "1 ч 30 мин"
    static func short(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 { return "\(minutes / 60) ч \(minutes % 60) мин" }
        return "\(max(minutes, 1)) мин"
    }

    /// 125 → "2:05", 3725 → "1:02:05"
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
