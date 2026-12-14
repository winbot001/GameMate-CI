import XCTest
@testable import GameMate

/// 今日一刻：kind 按本地日期确定性轮换，内容仍来自现有文库。
final class DailyMomentTests: XCTestCase {
    private func calendar(_ zone: String = "Asia/Shanghai") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 12,
        _ minute: Int = 0,
        calendar: Calendar
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    // MARK: - 轮换

    func testKindIsStableWithinTheSameDay() {
        let cal = calendar()
        let morning = date(2026, 12, 13, 0, 5, calendar: cal)
        let noon = date(2026, 12, 13, 12, 0, calendar: cal)
        let night = date(2026, 12, 13, 23, 55, calendar: cal)

        let kind = DailyMomentEngine.kind(now: morning, calendar: cal)
        XCTAssertEqual(DailyMomentEngine.kind(now: noon, calendar: cal), kind)
        XCTAssertEqual(DailyMomentEngine.kind(now: night, calendar: cal), kind)
    }

    func testThreeConsecutiveDaysCoverAllKinds() {
        let cal = calendar()
        let kinds = (13...15).map { day in
            DailyMomentEngine.kind(now: date(2026, 12, day, calendar: cal), calendar: cal)
        }

        XCTAssertEqual(Set(kinds).count, DailyMomentKind.allCases.count)
    }

    func testSixConsecutiveDaysRotateTwice() {
        let cal = calendar()
        let kinds = (13...18).map { day in
            DailyMomentEngine.kind(now: date(2026, 12, day, calendar: cal), calendar: cal)
        }

        for kind in DailyMomentKind.allCases {
            XCTAssertEqual(kinds.filter { $0 == kind }.count, 2)
        }
    }

    func testCrossingMidnightAdvancesKind() {
        let cal = calendar()
        let lateNight = date(2026, 12, 13, 23, 59, calendar: cal)
        let nextMorning = date(2026, 12, 14, 0, 1, calendar: cal)

        XCTAssertNotEqual(
            DailyMomentEngine.kind(now: lateNight, calendar: cal),
            DailyMomentEngine.kind(now: nextMorning, calendar: cal)
        )
    }

    /// 同一个本地日期，不管设备在哪个时区，看到的是同一种。
    func testSameLocalDateIsStableAcrossTimeZones() {
        let zones = ["Asia/Shanghai", "America/Los_Angeles", "Europe/Berlin"]
        let kinds = zones.map { zone in
            let cal = calendar(zone)
            return DailyMomentEngine.kind(
                now: date(2026, 3, 8, 12, 0, calendar: cal),
                calendar: cal
            )
        }

        XCTAssertEqual(Set(kinds).count, 1)
    }

    /// 时区不同但本地日期相邻：轮换照样向后走一格。
    func testNextLocalDayAdvancesKindInEveryTimeZone() {
        for zone in ["Asia/Shanghai", "America/Los_Angeles", "Europe/Berlin"] {
            let cal = calendar(zone)
            let first = DailyMomentEngine.kind(
                now: date(2026, 3, 8, 22, 0, calendar: cal),
                calendar: cal
            )
            let next = DailyMomentEngine.kind(
                now: date(2026, 3, 9, 2, 0, calendar: cal),
                calendar: cal
            )
            XCTAssertNotEqual(first, next, zone)
        }
    }

    /// 夏令时切换那天仍然是「一天一格」，不能因为 23/25 小时错位。
    func testDaylightSavingDayStillCountsAsOneStep() {
        let cal = calendar("America/Los_Angeles")
        let before = DailyMomentEngine.kind(
            now: date(2026, 3, 7, 23, 30, calendar: cal),
            calendar: cal
        )
        let after = DailyMomentEngine.kind(
            now: date(2026, 3, 8, 23, 30, calendar: cal),
            calendar: cal
        )
        XCTAssertNotEqual(before, after)

        let sameDay = DailyMomentEngine.kind(
            now: date(2026, 3, 8, 1, 30, calendar: cal),
            calendar: cal
        )
        XCTAssertEqual(
            DailyMomentEngine.kind(now: date(2026, 3, 8, 3, 30, calendar: cal), calendar: cal),
            sameDay,
            "夏令时切换当天 01:30 与 03:30 仍是同一天"
        )
    }

    // MARK: - 内容

    func testQuizKindHasNoPassage() {
        let cal = calendar()
        let moment = DailyMomentEngine.moment(
            now: date(2026, 12, 13, calendar: cal),
            kind: .quiz,
            calendar: cal
        )
        XCTAssertEqual(moment.kind, .quiz)
        XCTAssertNil(moment.passage)
    }

    func testExcerptKindUsesClassicProse() {
        let cal = calendar()
        let moment = DailyMomentEngine.moment(
            now: date(2026, 12, 13, calendar: cal),
            kind: .excerpt,
            calendar: cal
        )
        let passage = moment.passage
        XCTAssertNotNil(passage)
        XCTAssertEqual(passage?.isFamousQuote, false)
        XCTAssertFalse(passage?.text.isEmpty ?? true)
        XCTAssertFalse(passage?.source.isEmpty ?? true)
    }

    func testQuoteKindUsesFamousQuotes() {
        let cal = calendar()
        let moment = DailyMomentEngine.moment(
            now: date(2026, 12, 13, calendar: cal),
            kind: .quote,
            calendar: cal
        )
        let passage = moment.passage
        XCTAssertNotNil(passage)
        XCTAssertEqual(passage?.isFamousQuote, true)
        XCTAssertFalse(passage?.text.isEmpty ?? true)
        XCTAssertFalse(passage?.source.isEmpty ?? true)
    }

    func testDayKeyMatchesExperienceCalendar() {
        let cal = calendar()
        let now = date(2026, 12, 13, 9, 30, calendar: cal)
        let moment = DailyMomentEngine.moment(now: now, calendar: cal)

        XCTAssertEqual(
            moment.dayKey,
            ExperienceCalendar.dayKey(now, timeZone: cal.timeZone)
        )
    }

    func testDefaultMomentKindMatchesKindFunction() {
        let cal = calendar()
        let now = date(2026, 12, 13, 9, 30, calendar: cal)

        XCTAssertEqual(
            DailyMomentEngine.moment(now: now, calendar: cal).kind,
            DailyMomentEngine.kind(now: now, calendar: cal)
        )
    }

    // MARK: - 划掉后的替代卡

    func testDismissedQuizFallsBackToLibraryCard() {
        XCTAssertTrue(DailyMomentPresentation.showsFallback(
            kind: .quiz,
            hasQuizState: false
        ))
        XCTAssertFalse(DailyMomentPresentation.showsFallback(
            kind: .quiz,
            hasQuizState: true
        ))
        XCTAssertFalse(DailyMomentPresentation.showsFallback(
            kind: .quiz,
            hasQuizState: false,
            isLoaded: false
        ), "首帧还没读出 quizState 时不能抢先显示替代卡")
        XCTAssertFalse(DailyMomentPresentation.showsFallback(
            kind: .excerpt,
            hasQuizState: false
        ))
        XCTAssertFalse(DailyMomentPresentation.showsFallback(
            kind: .quote,
            hasQuizState: false
        ))
    }
}