import XCTest
@testable import GameMate

@MainActor
final class AliveExperienceTests: XCTestCase {

    // MARK: - GMotion tokens

    func testMotionTokensMatchDesignSpec() {
        XCTAssertEqual(GMotion.instantDuration, 0.12, accuracy: 0.0001)
        XCTAssertEqual(GMotion.quickResponse, 0.32, accuracy: 0.0001)
        XCTAssertEqual(GMotion.quickDamping, 0.86, accuracy: 0.0001)
        XCTAssertEqual(GMotion.standardResponse, 0.40, accuracy: 0.0001)
        XCTAssertEqual(GMotion.standardDamping, 0.84, accuracy: 0.0001)
        XCTAssertEqual(GMotion.largeResponse, 0.50, accuracy: 0.0001)
        XCTAssertEqual(GMotion.largeDamping, 0.90, accuracy: 0.0001)
        XCTAssertEqual(GMotion.pageDuration, 0.52, accuracy: 0.0001)
        XCTAssertEqual(GMotion.pageControlPoints, [0.4, 0.0, 0.2, 1.0])
        XCTAssertEqual(GMotion.staggerStep, 0.018, accuracy: 0.0001)
        XCTAssertEqual(GMotion.staggerLimit, 5)
        XCTAssertEqual(GMotion.successDamping, 0.70, accuracy: 0.0001)
    }

    func testInteractionTokensMatchDesignSpec() {
        XCTAssertEqual(GMotion.pressToTalkDelay, 0.15, accuracy: 0.0001)
        XCTAssertEqual(GMotion.voiceCancelZone, 80)
        XCTAssertEqual(GMotion.voiceCancelPoint, 130)
        XCTAssertEqual(GMotion.pullDamping, 0.55, accuracy: 0.0001)
        XCTAssertEqual(GMotion.dockCollapseDuration, 0.42, accuracy: 0.0001)
        XCTAssertEqual(GMotion.receiptWindow, 4, accuracy: 0.0001)
    }

    func testStaggerCapsAtFiveItems() {
        XCTAssertEqual(GMotion.staggerDelay(0), 0, accuracy: 0.0001)
        XCTAssertEqual(GMotion.staggerDelay(4), 0.072, accuracy: 0.0001)
        XCTAssertEqual(GMotion.staggerDelay(10), 0.072, accuracy: 0.0001)
    }

    // MARK: - 早间仪式状态机

    private func tempStore() -> ExperienceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("alive-test-\(UUID().uuidString).json")
        return ExperienceStore(fileURL: url)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components) ?? Date()
    }

    func testRitualOnlyAppearsOncePerPeriod() {
        let store = tempStore()
        let morning = date(2026, 12, 10, 8, 0)

        XCTAssertEqual(store.sessionRitual(now: morning), .morning)
        XCTAssertNil(store.sessionRitual(now: morning.addingTimeInterval(600)))

        store.skipRitual(.morning, now: morning)
        XCTAssertEqual(store.morningSkipCount(), 1)

        // 21:00 后的晚间仪式已删除，sessionRitual 不再返回任何仪式。
        let evening = date(2026, 12, 10, 21, 30)
        XCTAssertNil(store.sessionRitual(now: evening))
        XCTAssertNil(store.sessionRitual(now: evening.addingTimeInterval(300)))
    }

    func testRitualComesBackNextDayAndSkipIsRecorded() {
        let store = tempStore()
        let morning = date(2026, 12, 10, 7, 30)
        XCTAssertEqual(store.sessionRitual(now: morning), .morning)
        store.skipRitual(.morning, now: morning)

        let nextMorning = date(2026, 12, 11, 7, 30)
        XCTAssertEqual(store.sessionRitual(now: nextMorning), .morning)
        XCTAssertEqual(store.morningSkipCount(), 1)
    }

    func testRitualWindow() {
        XCTAssertEqual(RitualEngine.window(for: date(2026, 12, 10, 5, 0)), .morning)
        XCTAssertEqual(RitualEngine.window(for: date(2026, 12, 10, 9, 59)), .morning)
        XCTAssertNil(RitualEngine.window(for: date(2026, 12, 10, 10, 0)))
        XCTAssertNil(RitualEngine.window(for: date(2026, 12, 10, 20, 59)))
        XCTAssertNil(RitualEngine.window(for: date(2026, 12, 10, 21, 0)))
        XCTAssertNil(RitualEngine.window(for: date(2026, 12, 10, 23, 59)))
    }

    /// 旧文件里残留的晚间仪式字段仍能解码，但不会再让今天显示为已结束。
    func testLegacyEveningStateNoLongerClosesToday() throws {
        let evening = date(2026, 12, 10, 21, 30)
        let key = ExperienceCalendar.dayKey(evening)
        var data = ExperienceData()
        data.closedDay = key
        data.eveningShownDay = key
        data.eveningEvaluatedDay = key
        data.eveningSkippedDay = key
        data.eveningSkipCount = 2
        data.eveningNote = "今天最想留下的是：早点睡"

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("alive-legacy-evening-\(UUID().uuidString).json")
        let encoded = try JSONEncoder().encode(data)
        try encoded.write(to: url)
        let store = ExperienceStore(fileURL: url)

        XCTAssertEqual(store.data.eveningNote, "今天最想留下的是：早点睡")
        XCTAssertEqual(store.data.eveningSkipCount, 2)
        XCTAssertFalse(store.isTodayClosed(now: evening))
        XCTAssertNil(store.sessionRitual(now: evening))
    }

    // MARK: - 第一次规则

    private func day(
        _ key: String,
        steps: Int = 0,
        focus: TimeInterval = 0,
        workout: TimeInterval = 0,
        firstOpen: Int? = nil,
        lastInteraction: Date? = nil,
        diary: Bool = false
    ) -> LifeDay {
        var day = LifeDay(dayKey: key)
        day.steps = steps
        day.focusSeconds = focus
        day.workoutSeconds = workout
        day.firstOpenMinutes = firstOpen
        day.lastInteractionAt = lastInteraction
        day.diaryWritten = diary
        return day
    }

    func testFirstThreeEarlyDaysUnlocks() {
        let history = FirstTimesHistory(
            days: [
                day("2026-12-01", firstOpen: 430),
                day("2026-12-02", firstOpen: 420),
                day("2026-12-03", firstOpen: 440)
            ],
            firstLaunchAt: date(2026, 11, 1, 8, 0),
            todayKey: "2026-12-11",
            now: date(2026, 12, 11, 12, 0)
        )
        let unlock = FirstTimesEngine.unlock(.earlyBird3, history: history)
        XCTAssertNotNil(unlock)
        XCTAssertTrue(unlock?.detail.contains("连续 3 天") ?? false)
    }

    func testFirstSevenEarlyDaysAndDiaryStreak() {
        let days = (1...7).map { day("2026-12-0\($0)", firstOpen: 420, diary: true) }
        let history = FirstTimesHistory(
            days: days,
            diaryDays: Set(days.map(\.dayKey)),
            firstLaunchAt: date(2026, 11, 1, 8, 0),
            todayKey: "2026-12-11",
            now: date(2026, 12, 11, 12, 0)
        )

        XCTAssertNotNil(FirstTimesEngine.unlock(.earlyBird7, history: history))
        XCTAssertNotNil(FirstTimesEngine.unlock(.diary7, history: history))
    }

    func testFirstStepsFocusAndPhoneDown() {
        let history = FirstTimesHistory(
            days: [
                day("2026-12-09", steps: 10240, focus: 8000),
                day("2026-12-10", lastInteraction: date(2026, 12, 10, 22, 41))
            ],
            firstLaunchAt: date(2026, 11, 1, 8, 0),
            todayKey: "2026-12-11",
            now: date(2026, 12, 11, 12, 0)
        )

        let steps = FirstTimesEngine.unlock(.steps10k, history: history)
        XCTAssertTrue(steps?.detail.contains("10,240") ?? false)

        let focus = FirstTimesEngine.unlock(.focus2h, history: history)
        XCTAssertTrue(focus?.detail.contains("2 小时") ?? false)

        let phone = FirstTimesEngine.unlock(.phoneDown23, history: history)
        XCTAssertTrue(phone?.detail.contains("22:41") ?? false)
    }

    func testFirstWorkoutWeekAndKnownThirtyDays() {
        let days = (7...11).map { day(String(format: "2026-12-%02d", $0), workout: 900) }
        let history = FirstTimesHistory(
            days: days,
            firstLaunchAt: date(2026, 11, 1, 8, 0),
            todayKey: "2026-12-11",
            now: date(2026, 12, 11, 22, 0)
        )
        let workout = FirstTimesEngine.unlock(.workout5, history: history)
        XCTAssertNotNil(workout)
        XCTAssertTrue(workout?.detail.contains("5 天") ?? false)

        let known = FirstTimesEngine.unlock(.known30, history: history)
        XCTAssertNotNil(known)
        XCTAssertTrue(known?.detail.contains("30") ?? false)
    }

    func testExistingFirstIsNotUnlockedTwice() {
        let history = FirstTimesHistory(
            days: [day("2026-12-09", steps: 12000)],
            firstLaunchAt: date(2026, 11, 1, 8, 0),
            todayKey: "2026-12-11",
            now: date(2026, 12, 11, 12, 0)
        )
        let unlocks = FirstTimesEngine.newUnlocks(
            history: history,
            existingIDs: [FirstRule.steps10k.rawValue]
        )
        XCTAssertFalse(unlocks.contains { $0.id == FirstRule.steps10k.rawValue })
    }

    // MARK: - 足迹空态

    func testEmptyStoryUsesRealOpenCount() {
        let input = DayStoryInput(
            day: LifeDay(dayKey: "2026-12-11"),
            steps: 0,
            now: date(2026, 12, 11, 12, 0)
        )
        let story = FootprintStoryEngine.dayStory(input)
        XCTAssertTrue(story.nodes.isEmpty)
        XCTAssertNotNil(story.emptyText)
        XCTAssertEqual(story.opens, 0)
        XCTAssertTrue(story.emptyText?.contains("还没打开过我") ?? false)
    }

    func testStoryHasThreeNumbersAndNodes() {
        let now = date(2026, 12, 10, 22, 0)
        let interactions = [
            date(2026, 12, 10, 8, 3),
            date(2026, 12, 10, 12, 10),
            date(2026, 12, 10, 22, 40)
        ]
        let input = DayStoryInput(
            day: LifeDay(dayKey: "2026-12-10"),
            interactions: interactions,
            completedTodos: [(title: "写周报", at: date(2026, 12, 10, 10, 40))],
            diary: [(title: "今天收尾", at: date(2026, 12, 10, 21, 10))],
            steps: 9240,
            focusSeconds: 3120,
            now: now
        )
        let story = FootprintStoryEngine.dayStory(input)
        XCTAssertEqual(story.steps, 9240)
        XCTAssertEqual(story.focusMinutes, 52)
        XCTAssertGreaterThanOrEqual(story.phoneDownCount, 1)
        XCTAssertTrue(story.title.contains("9,240"))
        XCTAssertGreaterThanOrEqual(story.nodes.count, 3)
    }

    func testWeeklyRecapSumsNumbers() {
        let days = [
            day("2026-12-07", steps: 4000, focus: 1200, firstOpen: 420, lastInteraction: date(2026, 12, 7, 22, 10), diary: true),
            day("2026-12-08", steps: 6000, focus: 1800, firstOpen: 430, lastInteraction: date(2026, 12, 8, 23, 30), diary: true)
        ]
        let recap = FootprintStoryEngine.week(
            containing: date(2026, 12, 9, 12, 0),
            days: days,
            todayDay: nil
        )
        XCTAssertEqual(recap.totalSteps, 10000)
        XCTAssertEqual(recap.focusMinutes, 50)
        XCTAssertEqual(recap.earliestRise, "07:00")
        XCTAssertEqual(recap.latestSleep, "23:30")
        XCTAssertEqual(recap.diaryDays, 2)
    }

    // MARK: - 收据撤销

    func testReceiptUndoWindowMatchesDeleteTimeline() {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let receipt = ActionReceipt(
            action: "todo.delete",
            target: "写周报",
            summary: "删除待办「写周报」",
            createdAt: created,
            undoable: true,
            payload: .removeTodo(UUID())
        )

        XCTAssertTrue(receipt.isUndoableNow(at: created.addingTimeInterval(3.9)))
        XCTAssertFalse(receipt.isUndoableNow(at: created.addingTimeInterval(4.0)))
        XCTAssertEqual(AliveDeleteTimeline.totalDuration, 0.35, accuracy: 0.0001)
        XCTAssertEqual(GMotion.receiptWindow, ActionReceipt.undoWindow, accuracy: 0.0001)
    }

    // MARK: - 猜谜揭晓

    func testQuizGuessUsesWeekdayAndRevealDifference() {
        let thursday = date(2026, 12, 10, 12, 0)
        let guess = DailyPlayEngine.guess(now: thursday, days: [])
        XCTAssertEqual(guess.value, 7000)
        XCTAssertTrue(guess.line.contains("7,000"))
        XCTAssertTrue(guess.line.contains("周四"))

        let low = DailyPlayEngine.revealLine(guess: 7000, actual: 9240)
        XCTAssertTrue(low.contains("2,240"))
        XCTAssertTrue(low.contains("低估"))

        let high = DailyPlayEngine.revealLine(guess: 7000, actual: 5000)
        XCTAssertTrue(high.contains("高估"))

        let close = DailyPlayEngine.revealLine(guess: 7000, actual: 7150)
        XCTAssertTrue(close.contains("差不多"))
    }

    // MARK: - 每日一问降频

    func testDailyQuestionPausesAfterThreeMissedDays() {
        var state = DailyQuestionState()
        state.lastPresentedDay = "2026-12-01"

        DailyPlayEngine.advance(&state, now: date(2026, 12, 2, 9, 0))
        XCTAssertEqual(state.missedStreak, 1)

        DailyPlayEngine.advance(&state, now: date(2026, 12, 3, 9, 0))
        XCTAssertEqual(state.missedStreak, 2)

        DailyPlayEngine.advance(&state, now: date(2026, 12, 4, 9, 0))
        XCTAssertEqual(state.missedStreak, 0)
        XCTAssertNotNil(state.pausedUntil)

        let pausedUntil = state.pausedUntil ?? Date()
        XCTAssertGreaterThan(pausedUntil, date(2026, 12, 4, 9, 0))

        DailyPlayEngine.advance(&state, now: date(2026, 12, 5, 9, 0))
        XCTAssertNotNil(state.pausedUntil)
        XCTAssertEqual(state.lastPresentedDay, "2026-12-05")

        DailyPlayEngine.advance(&state, now: pausedUntil.addingTimeInterval(3600))
        XCTAssertNil(state.pausedUntil)
        XCTAssertEqual(state.missedStreak, 0)
    }

    func testQuestionForDayIsStableAndNonEmpty() {
        let first = DailyPlayEngine.question(for: "2026-12-11")
        let second = DailyPlayEngine.question(for: "2026-12-11")
        XCTAssertEqual(first, second)
        XCTAssertFalse(first.isEmpty)
        XCTAssertTrue(DailyPlayEngine.questionPool.contains(first))
    }

    // MARK: - 怪事册永久删除

    func testDeletedOddityIsNotRegenerated() {
        let now = date(2026, 12, 10, 12, 0)
        let diary = [(date: now, text: "我每天早上都要喝一杯咖啡。")]
        let first = OddityEngine.refresh(existing: [], deletedKeys: [], diary: diary, chats: [], now: now)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.evidence, "我每天早上都要喝一杯咖啡")

        let deleted = Set([first[0].id])
        let second = OddityEngine.refresh(existing: first, deletedKeys: deleted, diary: diary, chats: [], now: now)
        XCTAssertTrue(second.isEmpty)
    }

    // MARK: - 下拉参数

    func testPullDampingAndThreshold() {
        XCTAssertEqual(AlivePullLogic.visualOffset(100), 55, accuracy: 0.0001)
        XCTAssertEqual(AlivePullLogic.visualOffset(-20), 0)
        XCTAssertTrue(AlivePullLogic.reachedThreshold(64))
        XCTAssertFalse(AlivePullLogic.reachedThreshold(63))
    }

    // MARK: - 重排理由

    func testMorningOrderMovesBriefFirstWithReason() {
        // 没有真实早间历史时，理由里绝不能出现捏造的时刻（旧版是「8:10」）。
        let order = TodayOrderEngine.order(now: date(2026, 12, 11, 8, 10), steps: 100)
        XCTAssertTrue(order.briefFirst)
        XCTAssertFalse(order.reason?.contains("8:10") ?? true)
        XCTAssertFalse(order.reason?.contains(":") ?? true)
        XCTAssertEqual(order.reason, "早上先看短的，省点力气")
    }

    func testMorningOrderUsesRealHabitualTimeOnlyWithHistory() {
        var days: [LifeDay] = []
        for (index, minutes) in [470, 480, 480].enumerated() {
            var day = LifeDay(dayKey: "2026-12-0\(index + 1)")
            day.firstOpenMinutes = minutes
            days.append(day)
        }
        let order = TodayOrderEngine.order(now: date(2026, 12, 11, 8, 10), steps: 100, recentDays: days)
        XCTAssertTrue(order.briefFirst)
        XCTAssertTrue(order.reason?.contains("08:00") ?? false)
        XCTAssertTrue(order.reason?.contains("一般在路上") ?? false)

        // 只有两天记录：还不够「高频」，退化回不带时刻的理由。
        let thin = TodayOrderEngine.order(
            now: date(2026, 12, 11, 8, 10),
            steps: 100,
            recentDays: Array(days.prefix(2))
        )
        XCTAssertEqual(thin.reason, "早上先看短的，省点力气")
    }

    func testMiddayKeepsDefaultOrder() {
        let order = TodayOrderEngine.order(now: date(2026, 12, 11, 12, 0), steps: 1200)
        XCTAssertFalse(order.briefFirst)
    }

    // MARK: - 旧数据可无损读取

    func testExperienceDataDecodesMissingFields() throws {
        let raw = Data("{\"schemaVersion\":1}".utf8)
        let data = try JSONDecoder().decode(ExperienceData.self, from: raw)
        XCTAssertEqual(data.schemaVersion, 1)
        XCTAssertTrue(data.days.isEmpty)
        XCTAssertTrue(data.firstUnlocks.isEmpty)
        XCTAssertTrue(data.oddities.isEmpty)
        XCTAssertEqual(data.question.missedStreak, 0)
    }

    // MARK: - 状态条

    func testStatusLineNeverShowsClosedEvenAtNight() {
        let line = DailyStatusEngine.line(
            now: date(2026, 12, 11, 22, 0),
            steps: 9240,
            focusSeconds: 3000,
            pendingTodos: 2,
            seed: 1,
            stepsUpdatedAt: nil
        )
        XCTAssertFalse(line.contains("今天收好了"))
        XCTAssertFalse(line.isEmpty)
    }

    func testStatusLineNoLongerAsksYouToComeBack() {
        let line = DailyStatusEngine.line(
            now: date(2026, 12, 11, 15, 0),
            steps: 3000,
            focusSeconds: 1200,
            pendingTodos: 1,
            seed: 42,
            stepsUpdatedAt: nil
        )
        XCTAssertFalse(line.isEmpty)
        XCTAssertFalse(line.contains("等你回来"))
        XCTAssertFalse(line.contains("先不打扰"))
    }
}
