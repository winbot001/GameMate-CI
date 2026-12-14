import XCTest
@testable import GameMate

@MainActor
final class ProactiveMessagesTests: XCTestCase {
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

    func testNextRunPicksTomorrowAfterTodaysSlot() {
        // 2026-12-01 是周二，21:00 之后下一次 08:00 是周三
        let next = ProactiveMessages.nextRun(
            hour: 8,
            minute: 0,
            weekdays: nil,
            after: date(2026, 12, 1, 21, 0),
            calendar: calendar
        )
        XCTAssertEqual(next.map { calendar.component(.day, from: $0) }, 2)
        XCTAssertEqual(next.map { calendar.component(.hour, from: $0) }, 8)
    }

    func testNextRunRespectsWeeklyDay() {
        // 周二是 3；周一晚上问，下一次应该是周二
        let next = ProactiveMessages.nextRun(
            hour: 8,
            minute: 0,
            weekdays: [3],
            after: date(2026, 11, 30, 21, 0),
            calendar: calendar
        )
        XCTAssertEqual(next.map { calendar.component(.weekday, from: $0) }, 3)
    }

    func testOverlapDetectsSameWindow() {
        var settings = SettingsStore()
        settings.morningBrief = true
        settings.eveningBrief = true

        let tasks = [
            ScheduledTask(prompt: "新闻", hour: 8, minute: 0, weekdays: nil),
            ScheduledTask(prompt: "复盘", hour: 21, minute: 0, weekdays: nil)
        ]
        XCTAssertEqual(
            ProactiveMessages.overlappingBriefs(settings: settings, tasks: tasks),
            ["早间", "晚间"]
        )
    }
}