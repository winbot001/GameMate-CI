import XCTest
@testable import GameMate

final class ScheduledTaskRulesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func task(
        hour: Int = 8,
        minute: Int = 0,
        weekdays: [Int]? = nil
    ) -> ScheduledTask {
        ScheduledTask(prompt: "推荐今天的 AI 新闻", hour: hour, minute: minute, weekdays: weekdays)
    }

    func testIsDueInsideWindow() {
        let now = date(2026, 12, 1, 10, 0)
        XCTAssertTrue(ScheduledTaskRules.isDue(task(), now: now, calendar: calendar))
    }

    func testIsNotDueTooLate() {
        // 8:00 的任务，12:00 打开 App 不再补跑
        let now = date(2026, 12, 1, 12, 0)
        XCTAssertFalse(ScheduledTaskRules.isDue(task(), now: now, calendar: calendar))
    }

    func testIsNotDueBeforeTime() {
        let now = date(2026, 12, 1, 7, 0)
        XCTAssertFalse(ScheduledTaskRules.isDue(task(), now: now, calendar: calendar))
    }

    func testAlreadyRunTodayIsNotDue() {
        let now = date(2026, 12, 1, 9, 0)
        var item = task()
        item.lastRunKey = ScheduledTaskRules.dayKey(now, calendar: calendar)
        XCTAssertFalse(ScheduledTaskRules.isDue(item, now: now, calendar: calendar))
    }

    func testWeeklyTaskOnlyDueOnItsWeekday() {
        // 2026-11-30 是周一，2026-12-01 是周二
        let weekly = task(weekdays: [3])
        XCTAssertFalse(ScheduledTaskRules.isDue(
            weekly,
            now: date(2026, 11, 30, 9, 0),
            calendar: calendar
        ))
        XCTAssertTrue(ScheduledTaskRules.isDue(
            weekly,
            now: date(2026, 12, 1, 9, 0),
            calendar: calendar
        ))
    }

    func testTaskCreatedAfterTodaysTimeStartsNextCycle() {
        let now = date(2026, 12, 1, 20, 0)
        XCTAssertTrue(ScheduledTaskRules.shouldStartNextCycle(task(), now: now, calendar: calendar))

        var marked = task()
        marked.lastRunKey = ScheduledTaskRules.dayKey(now, calendar: calendar)
        XCTAssertFalse(ScheduledTaskRules.isDue(marked, now: now, calendar: calendar))
    }

    func testTaskCreatedBeforeTodaysTimeRunsToday() {
        let now = date(2026, 12, 1, 7, 0)
        XCTAssertFalse(ScheduledTaskRules.shouldStartNextCycle(task(), now: now, calendar: calendar))
    }

    func testWeeklyTaskCreatedAfterTodaysSlotDoesNotRunNow() {
        let now = date(2026, 12, 1, 21, 0)
        let weekly = task(hour: 20, weekdays: [3])
        XCTAssertTrue(ScheduledTaskRules.shouldStartNextCycle(weekly, now: now, calendar: calendar))
    }
}