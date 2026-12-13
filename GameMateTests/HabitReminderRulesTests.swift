import XCTest
@testable import GameMate

final class HabitReminderRulesTests: XCTestCase {
    private func calendar(_ timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var utc: Calendar { calendar("UTC") }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int,
        calendar: Calendar
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components)!
    }

    private func delivery(
        _ slot: HabitReminderSlot,
        at deliveredAt: Date,
        openedAt: Date? = nil,
        dayKey: String = "test"
    ) -> HabitReminderDelivery {
        HabitReminderDelivery(
            slot: slot,
            dayKey: dayKey,
            scheduledAt: deliveredAt,
            deliveredAt: deliveredAt,
            openedAt: openedAt
        )
    }

    // MARK: - 时段计算

    func testNextMorningBeforeSlotStaysToday() {
        let now = date(2026, 12, 11, 6, 0, calendar: utc)
        let next = HabitReminderRules.nextOccurrence(.morning, after: now, calendar: utc)!

        XCTAssertEqual(next, date(2026, 12, 11, 7, 30, calendar: utc))
    }

    func testNextMorningAfterSlotMovesToTomorrow() {
        let now = date(2026, 12, 11, 8, 0, calendar: utc)
        let next = HabitReminderRules.nextOccurrence(.morning, after: now, calendar: utc)!

        XCTAssertEqual(next, date(2026, 12, 12, 7, 30, calendar: utc))
    }

    func testNextOccurrenceAtSlotTimeMovesToTomorrow() {
        let now = date(2026, 12, 11, 7, 30, calendar: utc)
        let next = HabitReminderRules.nextOccurrence(.morning, after: now, calendar: utc)!

        XCTAssertEqual(next, date(2026, 12, 12, 7, 30, calendar: utc))
    }

    func testNextOccurrenceUsesInjectedTimeZone() {
        let instant = date(2026, 12, 11, 8, 0, calendar: utc)
        let shanghai = calendar("Asia/Shanghai")
        let next = HabitReminderRules.nextOccurrence(.morning, after: instant, calendar: shanghai)

        let components = shanghai.dateComponents([.year, .month, .day, .hour, .minute], from: next!)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, 7)
        XCTAssertEqual(components.minute, 30)
    }

    func testNextOccurrenceCrossesDaylightSavingTime() {
        let la = calendar("America/Los_Angeles")
        // 2026-03-08 凌晨美国进入夏令时；前一晚 22:00 的下一次 07:30 应仍是本地 07:30。
        let now = date(2026, 3, 7, 22, 0, calendar: la)
        let next = HabitReminderRules.nextOccurrence(.morning, after: now, calendar: la)!

        let components = la.dateComponents([.month, .day, .hour, .minute], from: next)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 8)
        XCTAssertEqual(components.hour, 7)
        XCTAssertEqual(components.minute, 30)
        // 夏令时让这一天少一小时：22:00 → 次日 07:30 只有 8.5 小时。
        XCTAssertEqual(next.timeIntervalSince(now), 8.5 * 3600, accuracy: 1)
    }

    // MARK: - 静默时段

    func testQuietWindowBoundaries() {
        XCTAssertFalse(HabitReminderRules.isQuiet(date(2026, 12, 11, 22, 59, calendar: utc), calendar: utc))
        XCTAssertTrue(HabitReminderRules.isQuiet(date(2026, 12, 11, 23, 0, calendar: utc), calendar: utc))
        XCTAssertTrue(HabitReminderRules.isQuiet(date(2026, 12, 11, 6, 59, calendar: utc), calendar: utc))
        XCTAssertFalse(HabitReminderRules.isQuiet(date(2026, 12, 11, 7, 0, calendar: utc), calendar: utc))
    }

    // MARK: - 预算与去重

    func testPlanSchedulesOnePerEnabledSlot() {
        let now = date(2026, 12, 11, 6, 0, calendar: utc)
        let plan = HabitReminderRules.plan(
            state: HabitReminderState(),
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: utc
        )

        XCTAssertEqual(plan[.morning], date(2026, 12, 11, 7, 30, calendar: utc))
        XCTAssertEqual(plan[.midday], date(2026, 12, 11, 12, 30, calendar: utc))
        XCTAssertEqual(plan[.night], date(2026, 12, 11, 21, 30, calendar: utc))
    }

    func testPlanSkipsDisabledSlot() {
        let now = date(2026, 12, 11, 6, 0, calendar: utc)
        let preferences = HabitReminderPreferences(middayEnabled: false)
        let plan = HabitReminderRules.plan(
            state: HabitReminderState(),
            preferences: preferences,
            now: now,
            calendar: utc
        )

        XCTAssertNil(plan[.midday])
        XCTAssertNotNil(plan[.morning])
        XCTAssertNotNil(plan[.night])
    }

    func testPlanSkipsSlotAlreadyDeliveredSameDay() {
        let now = date(2026, 12, 11, 6, 0, calendar: utc)
        let key = HabitReminderRules.dayKey(now, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            HabitReminderDelivery(
                slot: .morning,
                dayKey: key,
                scheduledAt: date(2026, 12, 11, 7, 30, calendar: utc),
                deliveredAt: nil,
                openedAt: nil
            )
        ]

        let plan = HabitReminderRules.plan(
            state: state,
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: utc
        )

        XCTAssertNil(plan[.morning])
        XCTAssertNotNil(plan[.midday])
    }

    func testDailyBudgetBlocksAllSlotsWhenDayIsFull() {
        // 22:00 之后，下一次三个时段都落在 12 月 12 日；该日已有 3 条投递。
        let now = date(2026, 12, 11, 22, 0, calendar: utc)
        let key = "2026-12-12"
        var state = HabitReminderState()
        state.deliveries = [
            HabitReminderDelivery(
                slot: .morning,
                dayKey: key,
                scheduledAt: date(2026, 12, 12, 7, 30, calendar: utc),
                deliveredAt: date(2026, 12, 12, 7, 30, calendar: utc),
                openedAt: date(2026, 12, 12, 7, 40, calendar: utc)
            ),
            HabitReminderDelivery(
                slot: .midday,
                dayKey: key,
                scheduledAt: date(2026, 12, 12, 12, 30, calendar: utc),
                deliveredAt: date(2026, 12, 12, 12, 30, calendar: utc),
                openedAt: date(2026, 12, 12, 12, 35, calendar: utc)
            ),
            HabitReminderDelivery(
                slot: .night,
                dayKey: key,
                scheduledAt: date(2026, 12, 12, 21, 30, calendar: utc),
                deliveredAt: date(2026, 12, 12, 21, 30, calendar: utc),
                openedAt: date(2026, 12, 12, 21, 35, calendar: utc)
            )
        ]

        let plan = HabitReminderRules.plan(
            state: state,
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: utc
        )

        XCTAssertTrue(plan.isEmpty)
    }

    func testDayKeyFollowsCalendarTimeZone() {
        let instant = date(2026, 12, 11, 23, 30, calendar: utc)
        XCTAssertEqual(HabitReminderRules.dayKey(instant, calendar: utc), "2026-12-11")
        XCTAssertEqual(HabitReminderRules.dayKey(instant, calendar: calendar("Asia/Shanghai")), "2026-12-12")
    }

    // MARK: - 降频判定

    func testIgnoredStreakCountsConsecutiveUnopened() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        let day3 = date(2026, 12, 3, 7, 30, calendar: utc)
        let deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2),
            delivery(.morning, at: day3)
        ]

        let now = day3.addingTimeInterval(HabitReminderRules.ignoredWindow + 1)
        XCTAssertEqual(HabitReminderRules.ignoredStreak(slot: .morning, in: deliveries, now: now), 3)
    }

    func testOpenedWithinTwoHoursBreaksStreak() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        let day3 = date(2026, 12, 3, 7, 30, calendar: utc)
        let deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2),
            delivery(.morning, at: day3, openedAt: day3.addingTimeInterval(30 * 60))
        ]

        let now = day3.addingTimeInterval(HabitReminderRules.ignoredWindow + 1)
        XCTAssertEqual(HabitReminderRules.ignoredStreak(slot: .morning, in: deliveries, now: now), 0)
    }

    func testOpenedAfterTwoHoursStillCountsAsIgnored() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        let day3 = date(2026, 12, 3, 7, 30, calendar: utc)
        let deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2),
            delivery(.morning, at: day3, openedAt: day3.addingTimeInterval(3 * 3600))
        ]

        let now = day3.addingTimeInterval(HabitReminderRules.ignoredWindow + 1)
        XCTAssertEqual(HabitReminderRules.ignoredStreak(slot: .morning, in: deliveries, now: now), 3)
    }

    func testTwoIgnoredDoesNotPause() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2)
        ]

        let now = day2.addingTimeInterval(HabitReminderRules.ignoredWindow + 1)
        let reconciled = HabitReminderRules.reconciled(state, now: now, authorized: true, calendar: utc)

        XCTAssertNil(reconciled.pauseUntil[HabitReminderSlot.morning.rawValue])
    }

    func testThreeIgnoredPausesSlotForSevenDays() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        let day3 = date(2026, 12, 3, 7, 30, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2),
            delivery(.morning, at: day3)
        ]

        let now = day3.addingTimeInterval(HabitReminderRules.ignoredWindow + 1)
        let reconciled = HabitReminderRules.reconciled(state, now: now, authorized: true, calendar: utc)

        let expected = day3
            .addingTimeInterval(HabitReminderRules.ignoredWindow)
            .addingTimeInterval(HabitReminderRules.pauseDuration)
        XCTAssertEqual(reconciled.pauseUntil[HabitReminderSlot.morning.rawValue], expected)
    }

    func testPauseExpiryClearsHistoryAndDoesNotRepause() {
        let day1 = date(2026, 12, 1, 7, 30, calendar: utc)
        let day2 = date(2026, 12, 2, 7, 30, calendar: utc)
        let day3 = date(2026, 12, 3, 7, 30, calendar: utc)
        let now = date(2026, 12, 11, 8, 0, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            delivery(.morning, at: day1),
            delivery(.morning, at: day2),
            delivery(.morning, at: day3)
        ]
        state.pauseUntil[HabitReminderSlot.morning.rawValue] = now.addingTimeInterval(-1)

        let reconciled = HabitReminderRules.reconciled(state, now: now, authorized: true, calendar: utc)

        XCTAssertNil(reconciled.pauseUntil[HabitReminderSlot.morning.rawValue])
        XCTAssertFalse(reconciled.deliveries.contains { $0.slot == .morning })
    }

    func testPausedSlotIsNotPlanned() {
        let now = date(2026, 12, 11, 6, 0, calendar: utc)
        var state = HabitReminderState()
        state.pauseUntil[HabitReminderSlot.morning.rawValue] = now.addingTimeInterval(24 * 3600)

        let plan = HabitReminderRules.plan(
            state: state,
            preferences: HabitReminderPreferences(),
            now: now,
            calendar: utc
        )

        XCTAssertNil(plan[.morning])
        XCTAssertNotNil(plan[.midday])
        XCTAssertNotNil(plan[.night])
    }

    func testManualResumeClearsPauseAndHistory() {
        var state = HabitReminderState()
        state.pauseUntil[HabitReminderSlot.night.rawValue] = Date().addingTimeInterval(3600)
        state.deliveries = [delivery(.night, at: Date())]

        let resumed = HabitReminderRules.resumed(state, slot: .night)

        XCTAssertNil(resumed.pauseUntil[HabitReminderSlot.night.rawValue])
        XCTAssertTrue(resumed.deliveries.isEmpty)
    }

    // MARK: - 对账

    func testReconcileMarksPastScheduledAsDelivered() {
        let now = date(2026, 12, 11, 8, 0, calendar: utc)
        let scheduled = date(2026, 12, 11, 7, 30, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            HabitReminderDelivery(
                slot: .morning,
                dayKey: HabitReminderRules.dayKey(scheduled, calendar: utc),
                scheduledAt: scheduled,
                deliveredAt: nil,
                openedAt: nil
            )
        ]

        let reconciled = HabitReminderRules.reconciled(state, now: now, authorized: true, calendar: utc)

        XCTAssertEqual(reconciled.deliveries.first?.deliveredAt, Optional(scheduled))
    }

    func testReconcileDropsUndeliveredWhenUnauthorized() {
        let now = date(2026, 12, 11, 8, 0, calendar: utc)
        let scheduled = date(2026, 12, 11, 7, 30, calendar: utc)
        var state = HabitReminderState()
        state.deliveries = [
            HabitReminderDelivery(
                slot: .morning,
                dayKey: HabitReminderRules.dayKey(scheduled, calendar: utc),
                scheduledAt: scheduled,
                deliveredAt: nil,
                openedAt: nil
            )
        ]

        let reconciled = HabitReminderRules.reconciled(state, now: now, authorized: false, calendar: utc)

        XCTAssertTrue(reconciled.deliveries.isEmpty)
    }
}