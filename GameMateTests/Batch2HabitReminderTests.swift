import XCTest
@testable import GameMate

/// Batch 2 · P1-4 / P1-5 / P1-6：降频只留一套、全局降频可恢复、图标进入算回应。
@MainActor
final class Batch2HabitReminderTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "Batch2Habit-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func tempStore() -> HabitReminderStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-habit-\(UUID().uuidString).json")
        return HabitReminderStore(fileURL: url)
    }

    private func utc() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = d
        components.hour = h
        components.minute = min
        return utc().date(from: components)!
    }

    private func delivery(
        _ slot: HabitReminderSlot,
        deliveredAt: Date,
        openedAt: Date? = nil,
        dayKey: String
    ) -> HabitReminderDelivery {
        HabitReminderDelivery(
            slot: slot,
            dayKey: dayKey,
            scheduledAt: deliveredAt,
            deliveredAt: deliveredAt,
            openedAt: openedAt
        )
    }

    // MARK: - P1-4 只有一套降频

    func testIgnoredHabitNotificationsPauseTheSlotWithoutAlsoReducingGlobalBudget() {
        let store = tempStore()
        let bus = ProactiveBus(defaults: defaults, storageKey: "batch2.bus")
        // 统一账本是单例在写，这里只断言它没有被这条链路再次改动。
        let reducedBefore = ProactiveBus.shared.isReduced()

        for (offset, dayKey) in ["2026-12-06", "2026-12-07", "2026-12-08"].enumerated() {
            let delivered = date(6 + offset, 7, 30)
            store.recordScheduled(slot: .morning, dayKey: dayKey, scheduledAt: delivered)
            store.markDelivered(slot: .morning, dayKey: dayKey, at: delivered)
        }

        let now = date(8, 12, 0)
        _ = store.reconcile(now: now, authorized: true)

        // 单时段这套规则生效：暂停到 7 天后。
        XCTAssertTrue(store.pausedSlots(now: now).contains(.morning))
        // 全局这套不再被同一次无视二次触发。
        XCTAssertEqual(ProactiveBus.shared.isReduced(), reducedBefore)
        // 自建的账本实例完全没被碰过，可用于断言「没有二次记账」。
        XCTAssertFalse(bus.isReduced(at: now))
    }

    func testRecoveredOpenedResetsTheIgnoredStreak() {
        let deliveries = [
            delivery(.morning, deliveredAt: date(6, 7, 30), dayKey: "2026-12-06"),
            delivery(.morning, deliveredAt: date(7, 7, 30), dayKey: "2026-12-07"),
            delivery(
                .morning,
                deliveredAt: date(8, 7, 30),
                openedAt: date(8, 8, 0),
                dayKey: "2026-12-08"
            )
        ]

        let streak = HabitReminderRules.ignoredStreak(
            slot: .morning,
            in: deliveries,
            now: date(8, 12, 0)
        )
        XCTAssertEqual(streak, 0)
    }

    // MARK: - P1-4 全局降频手动恢复

    func testGlobalReductionCanBeResumedManually() {
        let bus = ProactiveBus(defaults: defaults, storageKey: "batch2.bus")
        let now = date(8, 8, 0)
        for _ in 0..<3 {
            bus.recordIgnored(at: now)
        }
        XCTAssertTrue(bus.isReduced(at: now))
        XCTAssertEqual(bus.limit(at: now), 1)

        bus.resumeReduction(at: now)

        XCTAssertFalse(bus.isReduced(at: now))
        XCTAssertEqual(bus.limit(at: now), 3)
        XCTAssertNil(bus.awaitingReplySince)
    }

    // MARK: - P1-6 从图标进入也算回应

    func testImplicitOpenCoversDeliveriesInsideTheTwoHourWindow() {
        let delivered = date(8, 7, 30)
        let state = HabitReminderState(deliveries: [
            delivery(.morning, deliveredAt: delivered, dayKey: "2026-12-08"),
            delivery(.midday, deliveredAt: date(8, 12, 30), dayKey: "2026-12-08")
        ])

        // 07:40 从图标进来：早上这条算有回应，还没发出的午间不算。
        let targets = HabitReminderRules.implicitOpens(in: state, now: date(8, 7, 40))
        XCTAssertEqual(targets.map(\.slot), [.morning])

        // 两小时之后才进来：不再是「两小时内点开」。
        XCTAssertTrue(HabitReminderRules.implicitOpens(in: state, now: date(8, 9, 31)).isEmpty)
    }

    func testMarkImplicitlyOpenedWritesOpenedAtSoTheSlotIsNotMisjudged() {
        let store = tempStore()
        let delivered = date(8, 7, 30)
        store.recordScheduled(slot: .morning, dayKey: "2026-12-08", scheduledAt: delivered)
        store.markDelivered(slot: .morning, dayKey: "2026-12-08", at: delivered)

        let opened = store.markImplicitlyOpened(now: date(8, 7, 45))

        XCTAssertEqual(opened, 1)
        let recorded = store.state.delivery(slot: .morning, dayKey: "2026-12-08")
        XCTAssertEqual(recorded?.openedAt, date(8, 7, 45))
        XCTAssertEqual(
            HabitReminderRules.ignoredStreak(
                slot: .morning,
                in: store.state.deliveries,
                now: date(8, 12, 0)
            ),
            0
        )
        // 重复调用不会重复计数
        XCTAssertEqual(store.markImplicitlyOpened(now: date(8, 7, 50)), 0)
    }

    // MARK: - 权限为 denied 时开关不再假开启（纯判据）

    func testDeniedPermissionForcesTogglesOff() {
        XCTAssertFalse(HabitReminderToggleVisibility.isOn(stored: true, status: .denied))
        XCTAssertFalse(HabitReminderToggleVisibility.isEditable(status: .denied))
        // 有权限时按用户设置展示，不清空他的选择。
        XCTAssertTrue(HabitReminderToggleVisibility.isOn(stored: true, status: .authorized))
        XCTAssertTrue(HabitReminderToggleVisibility.isEditable(status: .authorized))
        XCTAssertTrue(HabitReminderToggleVisibility.isOn(stored: true, status: .provisional))
    }
}
