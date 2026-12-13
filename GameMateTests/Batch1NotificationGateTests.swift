import XCTest
@testable import GameMate

/// Batch 1 · P1-2 / P1-3：统一静默边界，四条通知通道不再各自为政。
@MainActor
final class Batch1NotificationGateTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components)!
    }

    // MARK: - 边界

    func testQuietWindowBoundariesAt2315And0645() {
        XCTAssertTrue(QuietHours.contains(date(day: 11, hour: 23, minute: 15), calendar: calendar))
        XCTAssertTrue(QuietHours.contains(date(day: 11, hour: 6, minute: 45), calendar: calendar))
        XCTAssertFalse(QuietHours.contains(date(day: 11, hour: 22, minute: 59), calendar: calendar))
        XCTAssertFalse(QuietHours.contains(date(day: 11, hour: 7, minute: 0), calendar: calendar))

        // 三条旧边界（23:00–07:00 / 23:30–06:30 / 23:00–05:00）已收敛：
        // 23:15 和 06:45 在旧版里各模块判断互相矛盾，现在统一静默。
        XCTAssertTrue(HabitReminderRules.isQuiet(date(day: 11, hour: 23, minute: 15), calendar: calendar))
        XCTAssertTrue(HabitReminderRules.isQuiet(date(day: 11, hour: 6, minute: 45), calendar: calendar))
        XCTAssertEqual(TouchSlot.slot(for: date(day: 11, hour: 23, minute: 15), calendar: calendar), .quiet)
        XCTAssertEqual(TouchSlot.slot(for: date(day: 11, hour: 6, minute: 45), calendar: calendar), .quiet)
        XCTAssertEqual(HabitReminderRules.quietStartMinute, QuietHours.startMinute)
        XCTAssertEqual(HabitReminderRules.quietEndMinute, QuietHours.endMinute)
        // 对话低能量态与通知静默共用起点。
        XCTAssertEqual(TimeTone.standard.lateNightStartHour, QuietHours.startHour)
    }

    func testAllRegularChannelsRespectQuietWindow() {
        let quiet = date(day: 11, hour: 23, minute: 15)
        for channel in [NotificationChannel.habitReminder, .todoDue, .scheduledTask, .taskResult, .proactive] {
            XCTAssertFalse(
                NotificationGate.shouldSchedule(at: quiet, channel: channel, calendar: calendar),
                "\(channel.title) 不应绕过静默"
            )
        }
        // 用户显式设定的闹钟是唯一豁免通道。
        XCTAssertTrue(NotificationGate.shouldSchedule(at: quiet, channel: .alarm, calendar: calendar))
    }

    func testChannelsAllowDaytime() {
        let noon = date(day: 11, hour: 12, minute: 30)
        for channel in NotificationChannel.allCases {
            XCTAssertTrue(NotificationGate.shouldSchedule(at: noon, channel: channel, calendar: calendar))
        }
    }

    // MARK: - 顺延

    func testNextAllowedDateDefers2315ToNextMorning() {
        let late = date(day: 11, hour: 23, minute: 15)
        let next = NotificationGate.nextAllowedDate(after: late, channel: .todoDue, calendar: calendar)
        XCTAssertEqual(next, date(day: 12, hour: 7, minute: 0))
    }

    func testNextAllowedDateDefersEarlyMorningToSameDaySeven() {
        let early = date(day: 11, hour: 6, minute: 45)
        let next = NotificationGate.nextAllowedDate(after: early, channel: .taskResult, calendar: calendar)
        XCTAssertEqual(next, date(day: 11, hour: 7, minute: 0))
    }

    func testNextAllowedDateLeavesDaytimeUntouched() {
        let noon = date(day: 11, hour: 12, minute: 30)
        XCTAssertEqual(
            NotificationGate.nextAllowedDate(after: noon, channel: .todoDue, calendar: calendar),
            noon
        )
    }

    func testRepeatingTaskTimeMovesOutOfQuietWindow() {
        XCTAssertEqual(NotificationGate.gatedTime(hour: 23, minute: 15, channel: .scheduledTask).hour, 7)
        XCTAssertEqual(NotificationGate.gatedTime(hour: 23, minute: 15, channel: .scheduledTask).minute, 0)
        XCTAssertEqual(NotificationGate.gatedTime(hour: 6, minute: 45, channel: .scheduledTask).hour, 7)
        XCTAssertEqual(NotificationGate.gatedTime(hour: 12, minute: 30, channel: .scheduledTask).hour, 12)
        // 闹钟显式豁免，不改时间。
        XCTAssertEqual(NotificationGate.gatedTime(hour: 6, minute: 45, channel: .alarm).hour, 6)
        XCTAssertEqual(NotificationGate.gatedTime(hour: 6, minute: 45, channel: .alarm).minute, 45)
    }

    func testBudgetAndGateShareTheSameQuietWindow() {
        let suiteName = "Batch1Gate-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let bus = ProactiveBus(defaults: defaults, storageKey: "test.gate.bus")
        defer {
            bus.reset()
            defaults.removePersistentDomain(forName: suiteName)
        }

        func admission(_ hour: Int, _ minute: Int) -> ProactiveAdmission {
            bus.admit(
                ProactiveRequest(
                    source: .brief,
                    key: "gate-\(hour)-\(minute)",
                    date: date(day: 11, hour: hour, minute: minute)
                ),
                now: date(day: 11, hour: 7),
                calendar: calendar
            )
        }

        XCTAssertFalse(admission(23, 15).accepted)
        XCTAssertFalse(admission(6, 45).accepted)
        XCTAssertTrue(admission(7, 0).accepted)
    }
}