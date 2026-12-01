import XCTest
@testable import SoulNaga

final class ChapterTests: XCTestCase {
    private func chapter(_ number: Double?, volume: String? = nil, title: String? = nil, id: String = UUID().uuidString) -> Chapter {
        Chapter(id: id, sourceID: "test", mangaID: "m", number: number, volume: volume, title: title,
                language: nil, scanlator: nil, publishedAt: nil)
    }

    func testFormatWholeAndFractionalNumbers() {
        XCTAssertEqual(Chapter.format(10), "10")
        XCTAssertEqual(Chapter.format(10.5), "10.5")
        XCTAssertEqual(Chapter.format(0), "0")
    }

    func testDisplayTitleCombinesVolumeNumberAndTitle() {
        XCTAssertEqual(chapter(3, volume: "1", title: "Начало").displayTitle, "Том 1 · Глава 3: Начало")
        XCTAssertEqual(chapter(3).displayTitle, "Глава 3")
        XCTAssertEqual(chapter(nil, title: "Oneshot").displayTitle, "Oneshot")
        XCTAssertEqual(chapter(nil).displayTitle, "Без номера")
    }

    func testSortedDescendingPutsUnnumberedLastAndIsStable() {
        let input = [
            chapter(1, id: "a"),
            chapter(nil, id: "x"),
            chapter(10, id: "b"),
            chapter(2, id: "c"),
            chapter(10, id: "d"), // дубль от другой группы — порядок сохраняется
        ]
        let ids = Chapter.sortedDescending(input).map(\.id)
        XCTAssertEqual(ids, ["b", "d", "c", "a", "x"])
    }

    func testNaturalSort() {
        let sorted = ["ch10.cbz", "ch2.cbz", "ch1.cbz"].sorted(by: NaturalSort.less)
        XCTAssertEqual(sorted, ["ch1.cbz", "ch2.cbz", "ch10.cbz"])
    }

    func testParseChapterNumber() {
        XCTAssertEqual(LocalSource.parseChapterNumber(from: "Vol.2 Ch.10.5 - Title"), 10.5)
        XCTAssertEqual(LocalSource.parseChapterNumber(from: "Глава 3"), 3)
        XCTAssertEqual(LocalSource.parseChapterNumber(from: "Berserk 005"), 5)
        XCTAssertEqual(LocalSource.parseChapterNumber(from: "chapter 12,5"), 12.5)
        XCTAssertNil(LocalSource.parseChapterNumber(from: "Oneshot"))
    }

    func testLanguageSettingsParsing() {
        XCTAssertEqual(AppSettings.parseLanguages("ru,en"), ["ru", "en"])
        XCTAssertEqual(AppSettings.parseLanguages(""), [])
        XCTAssertEqual(AppSettings.parseLanguages(",ru,,"), ["ru"])
    }
}
