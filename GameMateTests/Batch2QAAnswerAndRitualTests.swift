import XCTest
@testable import GameMate

/// Batch 2 · 体验评测 P1 收口回归。
/// 每个 func 对应报告里的一条，命名带编号方便追溯。
@MainActor
final class Batch2QAAnswerAndRitualTests: XCTestCase {
    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var components = DateComponents()
        components.year = y
        components.month = m
        components.day = d
        components.hour = h
        components.minute = min
        return calendar().date(from: components)!
    }

    private func todo(_ title: String, due: Date?) -> TodoItem {
        var item = TodoItem(title: title)
        item.dueDate = due
        return item
    }

    private func candidate(id: String, title: String, reason: String) -> AnswerCandidate {
        AnswerCandidate(
            id: id,
            title: title,
            reason: reason,
            actionTitle: "完成",
            action: .completeTodo(UUID()),
            icon: "checklist"
        )
    }

    // MARK: - §2.1 仪式候选绑定

    func testRitualHandoffKeepsTheSameCandidateInsteadOfRecomputing() {
        let now = date(2026, 12, 12, 8, 0)
        let handoff = AnswerCardHandoff(candidateID: "todo-A", title: "写周报", startedAt: now)
        // 5 分钟后排序已经变了：A 从 today 挪进 overdue，但接力只认展示时锁定的那条。
        let candidates = [
            candidate(id: "todo-B", title: "交电费", reason: "今天 09:00 到期。"),
            candidate(id: "todo-A", title: "写周报", reason: "已过截止时间（昨天 18:00），今天先把它收尾。")
        ]

        let shown = AnswerCardEngine.displayCandidates(
            handoff,
            candidates: candidates,
            now: now.addingTimeInterval(300)
        )

        XCTAssertEqual(shown.first?.id, AnswerCardEngine.handoffPrefix + "todo-A")
        XCTAssertTrue(shown.first?.title.contains("写周报") ?? false)
        XCTAssertEqual(shown.dropFirst().map(\.id), ["todo-B"])
    }

    // MARK: - §2.1 5 秒内不重复同一句 reason

    func testRitualHandoffRewritesReasonSoItIsNotRepeatedVerbatim() {
        let now = date(2026, 12, 12, 8, 0)
        let reason = "今天 12:30 到期。"
        let handoff = AnswerCardHandoff(candidateID: "todo-A", title: "写周报", startedAt: now)
        let candidates = [candidate(id: "todo-A", title: "写周报", reason: reason)]

        let shown = AnswerCardEngine.displayCandidates(handoff, candidates: candidates, now: now)

        XCTAssertEqual(shown.count, 1)
        XCTAssertNotEqual(shown.first?.reason, reason)
        XCTAssertEqual(shown.first?.actionTitle, "做完了")
        XCTAssertTrue(shown.first?.title.hasPrefix("正在做：") ?? false)
    }

    func testRitualHandoffExpiresAndFallsBackToNormalOrder() {
        let now = date(2026, 12, 12, 8, 0)
        let handoff = AnswerCardHandoff(candidateID: "todo-A", title: "写周报", startedAt: now)
        let candidates = [candidate(id: "todo-A", title: "写周报", reason: "今天 12:30 到期。")]

        let later = now.addingTimeInterval(
            AnswerCardHandoff(candidateID: "todo-A", title: "写周报", startedAt: now).lifetime + 60
        )
        XCTAssertEqual(
            AnswerCardEngine.displayCandidates(handoff, candidates: candidates, now: later).map(\.id),
            ["todo-A"]
        )
    }

    func testHandoffDisappearsWhenTheBoundItemIsGone() {
        let now = date(2026, 12, 12, 8, 0)
        let handoff = AnswerCardHandoff(candidateID: "todo-A", title: "写周报", startedAt: now)
        let candidates = [candidate(id: "diary-today", title: "给今天留一句", reason: "今天还没写日记。")]

        XCTAssertEqual(
            AnswerCardEngine.displayCandidates(handoff, candidates: candidates, now: now).map(\.id),
            ["diary-today"]
        )
    }

    // MARK: - §2.1 RitualCard.fallback 可达

    func testFallbackRitualCardIsReachableWhenThereIsNothingToDo() {
        let now = date(2026, 12, 12, 8, 0)
        let input = AnswerCardInput(
            todos: [],
            hasDiaryToday: true,
            proactive: [],
            now: now
        )
        let candidates = AnswerCardEngine.candidates(input, calendar: calendar())

        XCTAssertEqual(candidates.map(\.id), [AnswerCardEngine.emptyCandidateID])
        XCTAssertTrue(AnswerCardEngine.needsFallback(candidates))
        XCTAssertEqual(RitualCard.fallback.actionTitle, "开始")
        XCTAssertFalse(RitualCard.fallback.reason.isEmpty)
    }

    func testRealCandidateIsNotTreatedAsFallback() {
        let now = date(2026, 12, 12, 8, 0)
        let input = AnswerCardInput(
            todos: [todo("写周报", due: date(2026, 12, 12, 12, 30))],
            hasDiaryToday: true,
            proactive: [],
            now: now
        )
        let candidates = AnswerCardEngine.candidates(input, calendar: calendar())

        XCTAssertFalse(AnswerCardEngine.needsFallback(candidates))
    }

    // MARK: - P1-11 0.4s 防连点

    func testTapThrottleSwallowsRepeatedTapsInsideWindow() {
        let start = date(2026, 12, 12, 8, 0)
        var throttle = TapThrottle()

        XCTAssertTrue(throttle.accept(at: start))
        XCTAssertFalse(throttle.accept(at: start.addingTimeInterval(0.1)))
        XCTAssertFalse(throttle.accept(at: start.addingTimeInterval(0.39)))
        // 用 0.45 而不是 0.4：0.4 是二进制不可表示的数，加再减会差一个 ulp。
        XCTAssertTrue(throttle.accept(at: start.addingTimeInterval(0.45)))
        XCTAssertEqual(TapThrottle.interval, 0.4)
    }

    func testTapThrottleResetAllowsImmediateTap() {
        let start = date(2026, 12, 12, 8, 0)
        var throttle = TapThrottle()
        XCTAssertTrue(throttle.accept(at: start))
        throttle.reset()
        XCTAssertTrue(throttle.accept(at: start.addingTimeInterval(0.01)))
    }
}

// MARK: - P1-9 回来感知

@MainActor
final class Batch2WelcomeBackTests: XCTestCase {
    private func tempStore() -> ExperienceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-welcome-\(UUID().uuidString).json")
        return ExperienceStore(fileURL: url)
    }

    /// 固定到「今天中午 12:00」，避开深夜静默态。
    private func noon(offsetMinutes: Int = 0) -> Date {
        let base = Calendar.current.date(
            bySettingHour: 12, minute: 0, second: 0, of: Date()
        ) ?? Date()
        return base.addingTimeInterval(TimeInterval(offsetMinutes * 60))
    }

    func testLongAwayLocksAwayMinutes() {
        let store = tempStore()
        let background = noon()
        let back = background.addingTimeInterval(130 * 60)

        store.markBackground(now: background)
        store.markActive(now: back)

        XCTAssertEqual(store.data.awayMinutes, 130)
        XCTAssertEqual(store.welcomeBackLine(now: back), "刚去忙了？2 小时 10 分钟没见。")
    }

    func testShortBackgroundDoesNotOverwriteTheLockedAwayMinutes() {
        let store = tempStore()
        let background = noon()
        let back = background.addingTimeInterval(130 * 60)
        store.markBackground(now: background)
        store.markActive(now: back)

        // 接个电话：切后台 1 分钟又回来，不能被改成「1 分钟没见」。
        let phoneStart = back.addingTimeInterval(60)
        let phoneEnd = phoneStart.addingTimeInterval(60)
        store.markBackground(now: phoneStart)
        store.markActive(now: phoneEnd)

        XCTAssertEqual(store.data.awayMinutes, 130)
        XCTAssertEqual(store.welcomeBackLine(now: phoneEnd), "刚去忙了？2 小时 10 分钟没见。")
    }

    func testDismissClearsLockedAwayMinutes() {
        let store = tempStore()
        let background = noon()
        let back = background.addingTimeInterval(95 * 60)
        store.markBackground(now: background)
        store.markActive(now: back)

        XCTAssertNotNil(store.welcomeBackLine(now: back))
        store.dismissWelcomeBack()
        XCTAssertNil(store.data.awayMinutes)
        XCTAssertNil(store.welcomeBackLine(now: back.addingTimeInterval(60)))
    }

    func testShortTripNeverCreatesAWelcomeBackLine() {
        let store = tempStore()
        let background = noon()
        store.markBackground(now: background)
        store.markActive(now: background.addingTimeInterval(10 * 60))

        XCTAssertNil(store.welcomeBackLine(now: background.addingTimeInterval(600)))
    }
}

// MARK: - P1-10 撤回可恢复

@MainActor
final class Batch2RetractionTests: XCTestCase {
    private func tempStore() -> ExperienceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-retract-\(UUID().uuidString).json")
        return ExperienceStore(fileURL: url)
    }

    func testRetractedAnswerCanBeRestoredTheSameDay() {
        let store = tempStore()
        let now = Date()

        store.retractAnswer(title: "写周报", now: now)
        XCTAssertEqual(store.retractedAnswer(now: now), "写周报")

        // 「恢复」按钮走的就是 clearRetractedAnswer()
        store.clearRetractedAnswer()
        XCTAssertNil(store.retractedAnswer(now: now))
    }

    func testRetractionDoesNotLeakIntoNextDay() {
        let store = tempStore()
        let now = Date()
        store.retractAnswer(title: "写周报", now: now)
        XCTAssertNil(store.retractedAnswer(now: now.addingTimeInterval(24 * 3600)))
    }
}

// MARK: - P1-11 多条收据排队

@MainActor
final class Batch2ReceiptQueueTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-receipts-\(UUID().uuidString).json")
    }

    func testTwoCompletionsProduceTwoQueuedUndoableReceipts() {
        let store = ActionReceiptStore(fileURL: tempURL())
        let now = Date()

        store.record(
            action: "todo.complete",
            target: "写周报",
            summary: "完成「写周报」",
            payload: .restoreTodo(TodoItem(title: "写周报"), index: 0)
        )
        store.record(
            action: "todo.complete",
            target: "交电费",
            summary: "完成「交电费」",
            payload: .restoreTodo(TodoItem(title: "交电费"), index: 1)
        )

        XCTAssertEqual(store.pendingUndoableCount(at: now), 2)
        // 排队按先进先出：最早的一条先展示，撤完自然轮到下一条。
        let queue = store.queuedUndoable(at: now)
        XCTAssertEqual(queue.map(\.target), ["写周报", "交电费"])
        XCTAssertEqual(store.liveUndoable(at: now)?.target, "写周报")
    }

    func testUndoRemovesOnlyTheAddressedReceipt() async {
        let store = ActionReceiptStore(fileURL: tempURL())
        let now = Date()
        let first = store.record(
            action: "todo.complete",
            target: "写周报",
            summary: "完成「写周报」",
            payload: .restoreTodo(TodoItem(title: "写周报"), index: 0)
        )
        store.record(
            action: "todo.complete",
            target: "交电费",
            summary: "完成「交电费」",
            payload: .restoreTodo(TodoItem(title: "交电费"), index: 1)
        )

        // 撤销第一条：队列里只剩第二条，不会把两条一起吞掉。
        let undone = await store.undo(id: first.id, todos: TodoStore(), diary: DiaryStore())
        XCTAssertNotNil(undone)
        XCTAssertEqual(store.pendingUndoableCount(at: now), 1)
        XCTAssertEqual(store.liveUndoable(at: now)?.target, "交电费")
    }

    func testExpiredReceiptIsNoLongerInQueue() {
        let store = ActionReceiptStore(fileURL: tempURL())
        store.record(
            action: "todo.complete",
            target: "写周报",
            summary: "完成「写周报」",
            payload: .restoreTodo(TodoItem(title: "写周报"), index: 0)
        )
        XCTAssertEqual(store.pendingUndoableCount(at: Date().addingTimeInterval(10)), 0)
    }
}
