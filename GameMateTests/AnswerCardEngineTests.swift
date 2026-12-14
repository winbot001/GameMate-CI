import XCTest
@testable import GameMate

final class AnswerCardEngineTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int, dayOffset: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 11 + dayOffset
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func todo(_ title: String, due: Date?, priority: TodoItem.Priority = .normal) -> TodoItem {
        var item = TodoItem()
        item.title = title
        item.dueDate = due
        item.priority = priority
        return item
    }

    private func input(
        todos: [TodoItem] = [],
        hasDiaryToday: Bool = true,
        proactive: [ProactiveMessage] = [],
        now: Date
    ) -> AnswerCardInput {
        AnswerCardInput(
            todos: todos,
            hasDiaryToday: hasDiaryToday,
            proactive: proactive,
            now: now
        )
    }

    func testOverdueTodoRanksBeforeTodayTodo() {
        let now = date(10, 0)
        let overdue = todo("交水电费", due: date(9, 0), priority: .high)
        let today = todo("写周报", due: date(11, 0), priority: .high)

        let candidates = AnswerCardEngine.candidates(
            input(todos: [today, overdue], now: now),
            calendar: calendar
        )

        XCTAssertEqual(candidates.first?.id, "todo-\(overdue.id.uuidString)")
        XCTAssertTrue(candidates.first?.reason.contains("已过截止时间") ?? false)
    }

    func testTodayTodoRanksBeforeDiaryAndProactive() {
        let now = date(10, 0)
        let today = todo("收尾笔记", due: date(10, 12))
        let message = ProactiveMessage(
            id: "brief-morning",
            title: "早间简报",
            detail: "待办与今天的安排",
            nextRun: date(10, 30),
            kind: .brief
        )

        let candidates = AnswerCardEngine.candidates(
            input(todos: [today], hasDiaryToday: false, proactive: [message], now: now),
            calendar: calendar
        )

        XCTAssertEqual(candidates.first?.action, AnswerCandidate.Action.completeTodo(today.id))
        XCTAssertTrue(candidates.contains { $0.id == "proactive-brief-morning" })
        XCTAssertTrue(candidates.contains { $0.id == "diary-today" })
    }

    func testReasonMentionsRemainingMinutes() {
        let now = date(10, 0)
        let today = todo("收尾笔记", due: date(10, 12))

        let candidates = AnswerCardEngine.candidates(
            input(todos: [today], now: now),
            calendar: calendar
        )

        XCTAssertEqual(candidates.first?.reason, "还有 12 分钟到期。")
    }

    func testProactiveOnlyIncludedWithinFourHours() {
        let now = date(10, 0)
        let far = ProactiveMessage(
            id: "brief-evening",
            title: "晚间回顾",
            detail: "完成情况与日记提醒",
            nextRun: date(21, 0),
            kind: .brief
        )

        let candidates = AnswerCardEngine.candidates(
            input(hasDiaryToday: true, proactive: [far], now: now),
            calendar: calendar
        )

        XCTAssertEqual(candidates.map(\.id), ["empty"])
        XCTAssertEqual(candidates.first?.title, "今天还没有安排")
    }

    func testProactiveIncludedWhenImminent() {
        let now = date(10, 0)
        let soon = ProactiveMessage(
            id: "brief-morning",
            title: "早间简报",
            detail: "待办与今天的安排",
            nextRun: date(11, 30),
            kind: .brief
        )

        let candidates = AnswerCardEngine.candidates(
            input(hasDiaryToday: true, proactive: [soon], now: now),
            calendar: calendar
        )

        XCTAssertEqual(candidates.first?.id, "proactive-brief-morning")
        XCTAssertEqual(candidates.first?.action, AnswerCandidate.Action.openProactive)
    }

    func testEmptyStateIsHonestAndActionable() {
        let candidates = AnswerCardEngine.candidates(
            input(now: date(10, 0)),
            calendar: calendar
        )

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.id, "empty")
        XCTAssertEqual(candidates.first?.title, "今天还没有安排")
        XCTAssertEqual(candidates.first?.actionTitle, "记一笔")
        XCTAssertEqual(candidates.first?.action, AnswerCandidate.Action.captureDiary)
    }

    func testCompletedTodosAreSkipped() {
        let now = date(10, 0)
        var done = todo("已经做完", due: date(9, 0))
        done.isDone = true
        done.completedAt = now

        let candidates = AnswerCardEngine.candidates(
            input(todos: [done], now: now),
            calendar: calendar
        )

        XCTAssertFalse(candidates.contains { $0.id == "todo-\(done.id.uuidString)" })
    }

    func testNextIndexCyclesAndNeverRepeatsCurrent() {
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 0, count: 3), 1)
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 1, count: 3), 2)
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 2, count: 3), 0)
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 9, count: 3), 1)
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 0, count: 1), 0)
        XCTAssertEqual(AnswerCardEngine.nextIndex(current: 4, count: 0), 0)
    }
}