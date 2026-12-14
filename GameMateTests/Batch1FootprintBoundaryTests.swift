import XCTest
@testable import GameMate

/// Batch 1 · P0-1：周日周结算退化成当天、跨天 capture 污染、时区冻结。
@MainActor
final class Batch1FootprintBoundaryTests: XCTestCase {
    private func tempStore() -> ExperienceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch1-capture-\(UUID().uuidString).json")
        return ExperienceStore(fileURL: url)
    }

    private func shanghaiCalendar(firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var components = DateComponents()
        components.year = y
        components.month = m
        components.day = d
        components.hour = h
        components.minute = min
        return calendar.date(from: components)!
    }

    // MARK: - 周结算

    func testSundayWeeklyRecapCoversFullMondayToSunday() {
        // 模拟中文区默认 firstWeekday = 1：旧实现会在周日退化成只有当天 1 天。
        let calendar = shanghaiCalendar(firstWeekday: 1)
        let monday = date(calendar, 2026, 12, 7, 0)
        let sunday = date(calendar, 2026, 12, 13, 12)

        let steps = [1000, 2000, 3000, 4000, 5000, 6000, 700]
        var days: [LifeDay] = []
        for (offset, value) in steps.enumerated() {
            let day = calendar.date(byAdding: .day, value: offset, to: monday)!
            var lifeDay = LifeDay(dayKey: ExperienceCalendar.dayKey(day, timeZone: calendar.timeZone))
            lifeDay.steps = value
            lifeDay.firstOpenMinutes = 7 * 60 + offset
            lifeDay.lastInteractionAt = date(calendar, 2026, 12, 7 + offset, 22, 30)
            lifeDay.diaryWritten = true
            days.append(lifeDay)
        }

        let recap = FootprintStoryEngine.week(
            containing: sunday,
            days: days,
            todayDay: nil,
            calendar: calendar
        )

        XCTAssertEqual(recap.totalSteps, steps.reduce(0, +))
        XCTAssertNotEqual(recap.totalSteps, 700)
        XCTAssertEqual(recap.diaryDays, 7)
        XCTAssertEqual(recap.weekStartText, "12月7日")
        XCTAssertEqual(recap.earliestRise, "07:00")
    }

    func testSundayWeeklyRecapStillShowsSingleDayWhenOnlyOneDayExists() {
        let calendar = shanghaiCalendar()
        let sunday = date(calendar, 2026, 12, 13, 12)
        var only = LifeDay(dayKey: "2026-12-13")
        only.steps = 700
        let recap = FootprintStoryEngine.week(
            containing: sunday,
            days: [only],
            todayDay: nil,
            calendar: calendar
        )
        XCTAssertEqual(recap.totalSteps, 700)
    }

    // MARK: - 时区

    func testDayKeyFollowsTimeZoneInsteadOfFrozenFormatter() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let instant = date(utc, 2026, 12, 11, 23, 30)

        XCTAssertEqual(
            ExperienceCalendar.dayKey(instant, timeZone: TimeZone(identifier: "UTC")!),
            "2026-12-11"
        )
        XCTAssertEqual(
            ExperienceCalendar.dayKey(instant, timeZone: TimeZone(identifier: "Asia/Shanghai")!),
            "2026-12-12"
        )

        let parsed = ExperienceCalendar.date(
            fromDayKey: "2026-12-12",
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(
            ExperienceCalendar.dayKey(parsed!, timeZone: TimeZone(identifier: "Asia/Shanghai")!),
            "2026-12-12"
        )
    }

    // MARK: - 跨天 capture

    func testCaptureDropsYesterdayInteractions() {
        let store = tempStore()
        // capture 内部用系统当前时区的 dayKey，这里也按当前时区构造。
        let calendar = Calendar.current
        let yesterdayMorning = date(calendar, 2026, 12, 10, 6, 0)
        let today = date(calendar, 2026, 12, 11, 0, 5)
        let todayNoon = date(calendar, 2026, 12, 11, 12, 0)

        let snapshot = LifeSnapshot(
            steps: 1200,
            focusSeconds: 1800,
            workoutSeconds: 0,
            opens: 5,
            interactions: [yesterdayMorning, yesterdayMorning.addingTimeInterval(3600), todayNoon],
            diaryTodayCount: 0,
            completedTodos: 0,
            firstOpenAt: yesterdayMorning
        )

        store.capture(snapshot, now: today)
        let lifeDay = store.todayDay(now: today)

        // 第一打开时间不能被昨天的 06:00 污染，退回今天的 00:05。
        XCTAssertEqual(lifeDay.firstOpenMinutes, 5)
        // 最后一次交互只认今天。
        XCTAssertEqual(lifeDay.lastInteractionAt, todayNoon)
        // 打开次数按今天的会话算，昨天的两次不算。
        XCTAssertEqual(lifeDay.opens, 1)
        XCTAssertEqual(lifeDay.steps, 1200)
    }

    func testCaptureWithoutInteractionsKeepsCallerProvidedOpenCount() {
        let store = tempStore()
        let calendar = Calendar.current
        let today = date(calendar, 2026, 12, 11, 9, 0)

        store.capture(
            LifeSnapshot(steps: 0, opens: 3),
            now: today
        )
        XCTAssertEqual(store.todayDay(now: today).opens, 3)
    }
}