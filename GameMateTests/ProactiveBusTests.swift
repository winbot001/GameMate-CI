import XCTest
@testable import GameMate

/// 收口 P0：一个出站闸门。
final class ProactiveBusTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func request(
        _ source: ProactiveSource,
        _ key: String,
        _ date: Date
    ) -> ProactiveRequest {
        ProactiveRequest(source: source, key: key, date: date)
    }

    private func makeBus() -> (ProactiveBus, UserDefaults, String) {
        let suite = "ProactiveBusTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (ProactiveBus(defaults: defaults, storageKey: "test.bus"), defaults, suite)
    }

    // MARK: - 纯规则

    func testOneDayAllSourcesStayWithinThreeAndUsePriority() {
        let requests = [
            request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 7, 30)),
            request(.todoDue, "todo-A", date(11, 9)),
            request(.openLoop, "openloop-1", date(11, 10)),
            request(.threeSlotReminder, "habit-midday-2026-12-11", date(11, 12, 30)),
            request(.brief, "brief-noon", date(11, 13)),
            request(.threeSlotReminder, "habit-night-2026-12-11", date(11, 21, 30)),
            request(.todoDue, "todo-night", date(11, 23, 30)),
            request(.todoDue, "todo-A", date(11, 9, 30))
        ]

        let planned = ProactiveBus.plan(requests, calendar: calendar)

        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(Set(planned.map(\.key)).count, planned.count)
        XCTAssertEqual(
            planned.map(\.key),
            ["todo-A", "habit-midday-2026-12-11", "habit-night-2026-12-11"]
        )
        // 到期待办顶掉同段的早间提醒；23:30 静默，不排。
        XCTAssertFalse(planned.contains { $0.key == "habit-morning-2026-12-11" })
        XCTAssertFalse(planned.contains { $0.key == "todo-night" })
        XCTAssertEqual(planned.map(\.source.priority), [0, 1, 1])
    }

    func testQuietWindowProducesZeroTouches() {
        let requests = [
            request(.todoDue, "todo-late", date(11, 23, 30)),
            request(.threeSlotReminder, "habit-night", date(11, 23, 0)),
            request(.brief, "brief-early", date(11, 6, 59))
        ]

        XCTAssertTrue(ProactiveBus.plan(requests, calendar: calendar).isEmpty)
    }

    func testSamePriorityKeepsEarlierTime() {
        let requests = [
            request(.brief, "brief-late", date(11, 14)),
            request(.brief, "brief-early", date(11, 13))
        ]

        XCTAssertEqual(
            ProactiveBus.plan(requests, calendar: calendar).map(\.key),
            ["brief-early"]
        )
    }

    func testCrossSlotRequestsAllFitUnderDailyLimit() {
        let requests = [
            request(.morningRitual, "ritual-morning", date(11, 8)),
            request(.eveningRitual, "ritual-evening", date(11, 21)),
            request(.threeSlotReminder, "habit-midday", date(11, 12, 30))
        ]

        let planned = ProactiveBus.plan(requests, calendar: calendar)
        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(planned.map(\.key), ["ritual-morning", "habit-midday", "ritual-evening"])
    }

    // MARK: - 运行时闸门

    func testAdmissionDeduplicatesKeysAndRejectsQuiet() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let morning = request(.todoDue, "todo-A", date(11, 9))
        XCTAssertTrue(bus.admit(morning, now: date(11, 8), calendar: calendar).accepted)
        bus.recordScheduled(morning, now: date(11, 8), calendar: calendar)

        XCTAssertFalse(bus.admit(morning, now: date(11, 8), calendar: calendar).accepted)
        XCTAssertFalse(
            bus.admit(
                request(.todoDue, "todo-late", date(11, 23, 30)),
                now: date(11, 8),
                calendar: calendar
            ).accepted
        )
    }

    func testHigherPriorityEvictsScheduledLowerPriority() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let habit = request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 7, 30))
        XCTAssertTrue(bus.admit(habit, now: date(11, 7), calendar: calendar).accepted)
        bus.recordScheduled(habit, now: date(11, 7), calendar: calendar)

        let todo = request(.todoDue, "todo-A", date(11, 9))
        let admission = bus.admit(todo, now: date(11, 7), calendar: calendar)

        XCTAssertTrue(admission.accepted)
        XCTAssertEqual(admission.evictedKeys, ["habit-morning-2026-12-11"])
    }

    func testDeliveredSlotCannotBeReplaced() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let habit = request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 7, 30))
        XCTAssertTrue(bus.admit(habit, now: date(11, 7), calendar: calendar).accepted)
        bus.recordDelivered(habit, now: date(11, 7, 30), calendar: calendar)

        let todo = request(.todoDue, "todo-A", date(11, 9))
        XCTAssertFalse(bus.admit(todo, now: date(11, 9), calendar: calendar).accepted)
    }

    func testNextDayStartsWithFreshBudget() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        for (hour, key) in [(8, "morning"), (13, "afternoon"), (19, "evening")] {
            let item = request(.threeSlotReminder, key, date(11, hour))
            XCTAssertTrue(bus.admit(item, now: date(11, 7), calendar: calendar).accepted)
            bus.recordScheduled(item, now: date(11, 7), calendar: calendar)
        }

        XCTAssertFalse(
            bus.admit(
                request(.threeSlotReminder, "more", date(11, 20)),
                now: date(11, 7),
                calendar: calendar
            ).accepted
        )
        XCTAssertTrue(
            bus.admit(
                request(.threeSlotReminder, "tomorrow", date(12, 8)),
                now: date(11, 7),
                calendar: calendar
            ).accepted
        )
    }

    func testResetClearsTheLedger() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let item = request(.brief, "brief-morning", date(11, 8))
        XCTAssertTrue(bus.admit(item, now: date(11, 7), calendar: calendar).accepted)
        bus.recordScheduled(item, now: date(11, 7), calendar: calendar)
        bus.reset()
        XCTAssertTrue(bus.admit(item, now: date(11, 7), calendar: calendar).accepted)
    }

    // MARK: - 单账本：跨来源

    /// 三时段 + 待办 + 简报 + 仪式混在一起时，所有来源只读写同一份账本。
    func testCrossSourceAdmissionsShareOneLedger() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(11, 7)
        let habits = [
            request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 7, 30)),
            request(.threeSlotReminder, "habit-midday-2026-12-11", date(11, 12, 30)),
            request(.threeSlotReminder, "habit-night-2026-12-11", date(11, 21, 30))
        ]
        for habit in habits {
            XCTAssertTrue(bus.admit(habit, now: now, calendar: calendar).accepted)
            bus.recordScheduled(habit, now: now, calendar: calendar)
        }

        // 同一时段 + 全天已满：简报直接被统一账本拒绝。
        let brief = request(.brief, "brief-afternoon", date(11, 13))
        XCTAssertFalse(bus.admit(brief, now: now, calendar: calendar).accepted)

        // 待办优先级最高：顶掉早上的三时段提醒，且旧占位同步释放。
        let todo = request(.todoDue, "todo-A", date(11, 9))
        let todoAdmission = bus.admit(todo, now: now, calendar: calendar)
        XCTAssertTrue(todoAdmission.accepted)
        XCTAssertEqual(todoAdmission.evictedKeys, ["habit-morning-2026-12-11"])
        bus.evict(keys: todoAdmission.evictedKeys)
        bus.recordScheduled(todo, now: now, calendar: calendar)

        // 晚仪式与夜间提醒同段，但优先级更低：被统一账本拒绝。
        XCTAssertFalse(
            bus.admit(
                request(.eveningRitual, "ritual-evening", date(11, 19)),
                now: now,
                calendar: calendar
            ).accepted
        )

        // 账本里仍是 3 条：todo + 午间 + 夜间。
        XCTAssertFalse(
            bus.admit(
                request(.brief, "brief-late-afternoon", date(11, 16)),
                now: now,
                calendar: calendar
            ).accepted
        )
    }

    // MARK: - 连续无视降频

    func testTwoIgnoresDoNotReduceButThirdDoesAndRecoversAfterSevenDays() throws {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(11, 8)
        bus.recordIgnored(at: now)
        bus.recordIgnored(at: now)
        XCTAssertFalse(bus.isReduced(at: now))
        XCTAssertEqual(bus.limit(at: now), 3)

        bus.recordIgnored(at: now)
        XCTAssertTrue(bus.isReduced(at: now))
        XCTAssertEqual(bus.limit(at: now), 1)
        let until = try XCTUnwrap(bus.reducedUntil)
        XCTAssertEqual(
            until.timeIntervalSince(now),
            ProactiveBus.reductionDuration,
            accuracy: 0.001
        )

        let recovered = now.addingTimeInterval(ProactiveBus.reductionDuration + 1)
        XCTAssertFalse(bus.isReduced(at: recovered))
        XCTAssertEqual(bus.limit(at: recovered), 3)
    }

    func testManualResumeClearsHistoryAndRestartsCounting() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(11, 8)
        for _ in 0..<3 {
            bus.recordIgnored(at: now)
        }
        XCTAssertTrue(bus.isReduced(at: now))

        bus.resumeReduction(at: now)
        XCTAssertFalse(bus.isReduced(at: now))
        XCTAssertEqual(bus.limit(at: now), 3)

        // 手动恢复清掉历史：重新从 0 计数，两次不降频。
        bus.recordIgnored(at: now)
        bus.recordIgnored(at: now)
        XCTAssertFalse(bus.isReduced(at: now))
        bus.recordIgnored(at: now)
        XCTAssertTrue(bus.isReduced(at: now))
    }

    func testReducedLimitAdmitsOnlyOneTouchPerDay() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(11, 7)
        for _ in 0..<3 {
            bus.recordIgnored(at: now)
        }

        let morning = request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 8))
        XCTAssertTrue(bus.admit(morning, now: now, calendar: calendar).accepted)
        bus.recordScheduled(morning, now: now, calendar: calendar)

        XCTAssertFalse(
            bus.admit(
                request(.threeSlotReminder, "habit-midday-2026-12-11", date(11, 13)),
                now: now,
                calendar: calendar
            ).accepted
        )

        // 降频期内第二天同样只允许 1 条。
        let nextDay = request(.threeSlotReminder, "habit-morning-2026-12-12", date(12, 8))
        XCTAssertTrue(bus.admit(nextDay, now: now, calendar: calendar).accepted)
        bus.recordScheduled(nextDay, now: now, calendar: calendar)
        XCTAssertFalse(
            bus.admit(
                request(.threeSlotReminder, "habit-midday-2026-12-12", date(12, 13)),
                now: now,
                calendar: calendar
            ).accepted
        )
    }

    func testReconcileUnansweredReturnsSourceAndCountsTowardReduction() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let sentAt = date(11, 8)
        let sent = request(.openLoop, "openloop-1", sentAt)
        bus.recordSent(sent, now: sentAt, calendar: calendar)
        XCTAssertEqual(bus.awaitingReplySince, sentAt)
        XCTAssertEqual(bus.lastSentSource, ProactiveSource.openLoop)

        XCTAssertNil(bus.reconcileUnanswered(now: date(11, 13), threshold: 6 * 3600))
        XCTAssertEqual(
            bus.reconcileUnanswered(now: date(11, 15), threshold: 6 * 3600),
            ProactiveSource.openLoop
        )
        XCTAssertNil(bus.awaitingReplySince)
    }

    // MARK: - evict

    /// 撤销后同一 key 不应被旧预算 / 时段占位卡住。
    func testEvictReleasesSameKeyBudgetPlaceholder() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let habit = request(.threeSlotReminder, "habit-morning-2026-12-11", date(11, 7, 30))
        XCTAssertTrue(bus.admit(habit, now: date(11, 7), calendar: calendar).accepted)
        bus.recordScheduled(habit, now: date(11, 7), calendar: calendar)
        XCTAssertFalse(bus.admit(habit, now: date(11, 7), calendar: calendar).accepted)

        bus.evict(keys: [habit.key])
        XCTAssertTrue(bus.admit(habit, now: date(11, 7), calendar: calendar).accepted)
    }

    // MARK: - 旧账本只读迁移

    func testLegacyReductionStateIsMigratedOnce() throws {
        let suite = "ProactiveBusTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        struct LegacySeed: Encodable {
            var reducedUntil: Date
            var consecutiveIgnored: Int
            var awaitingReplySince: Date?
            var lastSentAt: Date?
            var lastSentKind: String?
        }
        // 迁移只接收当前仍有效的降频。固定的 2026 年截止日期会随真实时间过期。
        let now = Date()
        let until = now.addingTimeInterval(2 * 24 * 3600)
        let seed = LegacySeed(
            reducedUntil: until,
            consecutiveIgnored: 0,
            awaitingReplySince: nil,
            lastSentAt: nil,
            lastSentKind: "openLoop"
        )
        defaults.set(try JSONEncoder().encode(seed), forKey: ProactiveBus.legacyStorageKey)

        let bus = ProactiveBus(defaults: defaults, storageKey: ProactiveBus.defaultStorageKey)
        XCTAssertTrue(bus.isReduced(at: now))
        XCTAssertEqual(
            try XCTUnwrap(bus.reducedUntil).timeIntervalSince1970,
            until.timeIntervalSince1970,
            accuracy: 0.001
        )
        XCTAssertFalse(bus.isReduced(at: until))
        bus.resumeReduction(at: now)
        let reopened = ProactiveBus(defaults: defaults, storageKey: ProactiveBus.defaultStorageKey)
        XCTAssertNil(reopened.reducedUntil, "恢复后重开，旧账本不能再次触发降频")
    }

    func testExpiredLegacyReductionIsNotMigrated() throws {
        let suite = "ProactiveBusTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let seed = ["reducedUntil": Date().addingTimeInterval(-86400)]
        defaults.set(try JSONEncoder().encode(seed), forKey: ProactiveBus.legacyStorageKey)
        let bus = ProactiveBus(defaults: defaults, storageKey: ProactiveBus.defaultStorageKey)
        XCTAssertNil(bus.reducedUntil)
    }
}
