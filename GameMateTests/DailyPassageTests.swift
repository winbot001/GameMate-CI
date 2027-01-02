import XCTest
@testable import GameMate

final class DailyPassageTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func time(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    func testLibraryIsBundled() {
        XCTAssertEqual(DailyPassages.all.count, 730)
        XCTAssertTrue(DailyPassages.all.allSatisfy { !$0.title.isEmpty && !$0.text.isEmpty })
        XCTAssertEqual(Set(DailyPassages.all.map(\.id)).count, DailyPassages.all.count)
        // 原有古文全部不带名人名句出处，说明老数据结构没被改动。
        XCTAssertTrue(DailyPassages.all.allSatisfy { !$0.isFamousQuote })
    }

    // MARK: - 醍醐灌顶默认切到文库名人名句

    func testDefaultSourceIsFamousQuotes() {
        XCTAssertEqual(DailyPassageSource.current, .famousQuotes)
        XCTAssertEqual(DailyPassages.sourceTitle, "名人名句")
    }

    func testDefaultPassageComesFromFamousQuotes() {
        let passage = DailyPassages.passage(now: time(day: 5, hour: 9), calendar: calendar)
        XCTAssertTrue(passage.isFamousQuote)
        XCTAssertFalse(passage.source.isEmpty)
        XCTAssertNotNil(passage.attribution)
    }

    func testClassicProseStillAvailable() {
        let passage = DailyPassages.passage(
            now: time(day: 5, hour: 9),
            source: .classicProse,
            calendar: calendar
        )
        XCTAssertFalse(passage.isFamousQuote)
        XCTAssertFalse(passage.author.isEmpty)
        XCTAssertFalse(passage.title.isEmpty)
    }

    func testFamousQuotesAreRichAndAttributed() {
        XCTAssertGreaterThanOrEqual(DailyPassages.famous.count, 100)
        XCTAssertTrue(DailyPassages.famous.allSatisfy { !$0.text.isEmpty && !$0.source.isEmpty })
        XCTAssertEqual(Set(DailyPassages.famous.map(\.id)).count, DailyPassages.famous.count)
        XCTAssertTrue(DailyPassages.famous.allSatisfy { $0.attribution != nil })
    }

    func testFamousQuotesRotateTwiceADayAndDoNotRepeat() {
        let morning = DailyPassages.passage(now: time(day: 5, hour: 9), calendar: calendar)
        let evening = DailyPassages.passage(now: time(day: 5, hour: 15), calendar: calendar)
        XCTAssertNotEqual(morning.id, evening.id)
        XCTAssertNotEqual(morning.text, evening.text)
    }

    func testTwoSlotsPerDayUseDifferentPassages() {
        let morning = DailyPassages.index(now: time(day: 5, hour: 9), calendar: calendar)
        let evening = DailyPassages.index(now: time(day: 5, hour: 15), calendar: calendar)
        XCTAssertNotEqual(morning, evening)
    }

    func testNextChangeIsNoonThenMidnight() {
        let noon = DailyPassages.nextChange(now: time(day: 5, hour: 9), calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: noon), 12)
        XCTAssertTrue(calendar.isDate(noon, inSameDayAs: time(day: 5, hour: 9)))

        let midnight = DailyPassages.nextChange(now: time(day: 5, hour: 15), calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: midnight), 0)
        XCTAssertTrue(calendar.isDate(midnight, inSameDayAs: time(day: 6, hour: 0)))
    }
}
