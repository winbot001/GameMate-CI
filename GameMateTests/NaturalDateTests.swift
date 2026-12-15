import XCTest
@testable import GameMate

final class NaturalDateTests: XCTestCase {
    /// 固定时区和「现在」，让周几的推算可复现：2026-11-25 是周三
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private var now: Date {
        date(11, 25, 12)
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    func testAbsoluteFormat() {
        XCTAssertEqual(NaturalDate.parse("2026-11-29 20:00", now: now, calendar: calendar), date(11, 29, 20))
    }

    func testTomorrowEvening() {
        XCTAssertEqual(NaturalDate.parse("明天晚上八点", now: now, calendar: calendar), date(11, 26, 20))
    }

    func testThisFridayAfternoon() {
        XCTAssertEqual(NaturalDate.parse("周五下午三点", now: now, calendar: calendar), date(11, 27, 15))
    }

    /// 「下周一」是下一个自然周的周一，不是本周周一再加七天
    func testNextMonday() {
        XCTAssertEqual(NaturalDate.parse("下周一下午两点", now: now, calendar: calendar), date(11, 30, 14))
    }

    func testLaterTodayStaysToday() {
        XCTAssertEqual(NaturalDate.parse("今天下午三点", now: now, calendar: calendar), date(11, 25, 15))
    }

    /// 说「今天」但时间已经过了，顺到明天，不排到过去
    func testPassedTodayMovesToTomorrow() {
        XCTAssertEqual(NaturalDate.parse("今天上午九点", now: now, calendar: calendar), date(11, 26, 9))
    }

    /// 只说钟点按今天算
    func testClockOnlyUsesToday() {
        XCTAssertEqual(NaturalDate.parse("下午三点", now: now, calendar: calendar), date(11, 25, 15))
    }

    func testChineseNumerals() {
        XCTAssertEqual(NaturalDate.parse("明天十一点", now: now, calendar: calendar), date(11, 26, 11))
    }

    /// 解析不出来就返回 nil，交给上层让用户重说
    func testGarbageReturnsNil() {
        XCTAssertNil(NaturalDate.parse("随便", now: now, calendar: calendar))
        XCTAssertNil(NaturalDate.parse("", now: now, calendar: calendar))
    }

    /// 只说钟点、但这个点已经过了：按明天算，别排出一条一生成就逾期的待办
    func testPassedClockOnlyMovesToTomorrow() {
        XCTAssertEqual(
            NaturalDate.parse("下午三点", now: date(11, 25, 16), calendar: calendar),
            date(11, 26, 15)
        )
    }

    /// 不带年份的月日按今年算，而不是 DateFormatter 默认的 2000 年
    func testMonthDayUsesCurrentYear() {
        XCTAssertEqual(NaturalDate.parse("11月29日", now: now, calendar: calendar), date(11, 29, 9))
    }

    /// 已经过去的月日指的是明年
    func testPastMonthDayRollsToNextYear() {
        XCTAssertEqual(
            NaturalDate.parse("1月5日", now: now, calendar: calendar),
            date(1, 5, 9, year: 2027)
        )
    }
}
