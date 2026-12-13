import XCTest
@testable import GameMate

/// Batch 1 · P1-1：一次 sync 排满未来 7 天，不开 App 也不会断联。
final class Batch1HabitReminderSchedulingTests: XCTestCase {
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

    private func key(_ date: Date) -> String {
        HabitReminderRules.dayKey(date, calendar: calendar)
    }

    // MARK: - 七天预排程

    func testWeeklyPlanCoversSevenDaysForEverySlot() {
        let now = date(day: 11, hour: 6, minute: 0)
        let plan = HabitReminderRules.weeklyPlan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(plan.count, 21)
        XCTAssertEqual(Set(plan.map(\.dayKey)).count, 7)
        XCTAssertEqual(plan.first?.fireDate, date(day: 11, hour: 7, minute: 30))

        for slot in HabitReminderSlot.allCases {
            let fires = plan.filter { $0.slot == slot }
            XCTAssertEqual(fires.count, 7, "\(slot.rawValue) 应排满 7 天")
            XCTAssertEqual(Set(fires.map(\.dayKey)).count, 7)
        }
    }

    func testWeeklyPlanStartsFromNextOccurrenceWhenTodayAlreadyPassed() {
        let now = date(day: 11, hour: 22, minute: 0)
        let plan = HabitReminderRules.weeklyPlan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar
        )

        // 今天三个时段都过了；窗口只覆盖 12–17 日 6 天，共 18 条。
        XCTAssertEqual(plan.count, 18)
        XCTAssertTrue(plan.allSatisfy { $0.fireDate > now })
        XCTAssertFalse(plan.contains { $0.dayKey == "2026-12-11" })
    }

    func testWeeklyPlanHonoursReducedBudgetOfOnePerDay() {
        let now = date(day: 11, hour: 6, minute: 0)
        let policy = HabitReminderBudgetPolicy(reducedUntil: date(day: 20, hour: 0))
        let plan = HabitReminderRules.weeklyPlan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar,
            budget: policy
        )

        XCTAssertEqual(plan.count, 7)
        for offset in 0..<7 {
            let dayKey = "2026-12-\(String(format: "%02d", 11 + offset))"
            let fires = plan.filter { $0.dayKey == dayKey }
            XCTAssertEqual(fires.count, 1, "降频期每天最多 1 条")
            XCTAssertEqual(fires.first?.slot, HabitReminderSlot.morning)
        }
    }

    func testWeeklyPlanSkipsPausedSlotAndResumesAfterManualResume() {
        let now = date(day: 11, hour: 6, minute: 0)
        var state = HabitReminderState()
        let pauseEnd = now.addingTimeInterval(24 * 3600)
        state.pauseUntil[HabitReminderSlot.morning.rawValue] = pauseEnd

        let paused = HabitReminderRules.weeklyPlan(
            state: state,
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar
        )
        // 暂停期内（12 月 11 日 07:30 与 12 日 06:00 之前）不排；暂停到期后自动恢复预排。
        XCTAssertFalse(paused.contains { $0.slot == .morning && $0.fireDate < pauseEnd })
        XCTAssertTrue(paused.contains { $0.slot == .morning && $0.fireDate > pauseEnd })

        let resumed = HabitReminderRules.resumed(state, slot: .morning)
        let planAfterResume = HabitReminderRules.weeklyPlan(
            state: resumed,
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(planAfterResume.filter { $0.slot == .morning }.count, 7)
    }

    func testWeeklyPlanSkipsDisabledSlot() {
        let now = date(day: 11, hour: 6, minute: 0)
        let plan = HabitReminderRules.weeklyPlan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(middayEnabled: false),
            now: now,
            calendar: calendar
        )
        XCTAssertFalse(plan.contains { $0.slot == .midday })
        XCTAssertEqual(plan.count, 14)
    }

    func testWeeklyPlanNeverSchedulesInsideQuietWindow() {
        let now = date(day: 11, hour: 6, minute: 0)
        let plan = HabitReminderRules.weeklyPlan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: calendar
        )
        for item in plan {
            XCTAssertFalse(
                QuietHours.contains(item.fireDate, calendar: calendar),
                "\(item.slot.rawValue) 排进了静默窗口"
            )
        }
    }

    // MARK: - id 兼容与清理

    func testPerDayIdentifiersParseAndKeepLegacyCompatibility() {
        let dayKey = "2026-12-13"
        let newID = HabitReminderSlot.morning.notificationIdentifier(for: dayKey)
        XCTAssertEqual(newID, "habit-morning-2026-12-13")
        XCTAssertEqual(HabitReminderSlot(notificationIdentifier: newID), HabitReminderSlot.morning)

        // 旧版固定 id 仍能解析，升级后点击旧通知不会丢动作。
        XCTAssertEqual(HabitReminderSlot(notificationIdentifier: "habit-midday"), HabitReminderSlot.midday)
        XCTAssertEqual(HabitReminderSlot(notificationIdentifier: "habit-night"), HabitReminderSlot.night)
        XCTAssertNil(HabitReminderSlot(notificationIdentifier: "habit-unknown"))
        XCTAssertNil(HabitReminderSlot(notificationIdentifier: "brief-morning"))
        XCTAssertTrue(newID.hasPrefix(HabitReminderRules.identifierPrefix))
    }

    // MARK: - 未来日期不冒充当天数据

    func testFutureDayContentHasNoTodaysNumbers() {
        let snapshot = HabitReminderSnapshot(
            steps: 9240,
            completedToday: 3,
            musicTitle: "Night Drive",
            hasDiaryToday: true
        )
        let night = HabitReminderContentBuilder.content(for: .night, snapshot: snapshot, futureDay: true)
        XCTAssertNotNil(night)
        XCTAssertNil(night?.draft)
        XCTAssertFalse(night?.body.contains("9240") ?? true)
        XCTAssertFalse(night?.body.contains("3 件") ?? true)

        let morning = HabitReminderContentBuilder.content(for: .morning, snapshot: snapshot, futureDay: true)
        XCTAssertEqual(morning?.source, HabitReminderContent.Source.fallback)
        XCTAssertFalse(morning?.body.contains("9240") ?? true)

        let midday = HabitReminderContentBuilder.content(for: .midday, snapshot: snapshot, futureDay: true)
        XCTAssertEqual(midday?.source, HabitReminderContent.Source.question)
    }
}