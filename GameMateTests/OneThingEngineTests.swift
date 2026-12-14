import XCTest
@testable import GameMate

/// 收口 P0：一个决策源，四个出口。
final class OneThingEngineTests: XCTestCase {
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

    private func todo(
        _ title: String,
        due: Date?,
        priority: TodoItem.Priority = .normal
    ) -> TodoItem {
        var item = TodoItem()
        item.title = title
        item.dueDate = due
        item.priority = priority
        return item
    }

    private func message(id: String, title: String, at nextRun: Date) -> ProactiveMessage {
        ProactiveMessage(
            id: id,
            title: title,
            detail: "待办与今天的安排",
            nextRun: nextRun,
            kind: .brief
        )
    }

    func testPriorityOrderMatchesAnswerCard() {
        let now = date(10, 10)
        let overdue = todo("逾期的报销", due: date(9, 10), priority: .high)
        let today = todo("今天下午的会", due: date(10, 12), priority: .high)
        let soon = message(id: "habit-morning", title: "早安简报", at: date(10, 11, 30))

        let items = OneThingEngine.candidates(
            AnswerCardInput(
                todos: [today, overdue],
                hasDiaryToday: false,
                proactive: [soon],
                now: now
            ),
            calendar: calendar
        )

        XCTAssertEqual(items.map(\.source), [.overdueTodo, .todayTodo, .proactive, .diary])
        XCTAssertEqual(items.first?.id, "todo-\(overdue.id.uuidString)")
        XCTAssertFalse(items.contains { $0.id == "empty" })
    }

    func testCandidateCarriesStableIDReasonAndUpdatedAt() {
        let now = date(11, 10)
        let item = todo("写周报", due: date(11, 13))
        let candidates = OneThingEngine.candidates(
            AnswerCardInput(todos: [item], hasDiaryToday: true, proactive: [], now: now),
            calendar: calendar
        )

        let first = candidates.first
        XCTAssertEqual(first?.id, "todo-\(item.id.uuidString)")
        XCTAssertEqual(first?.reason, "今天 13:00 到期。")
        XCTAssertEqual(first?.updatedAt, now)
        XCTAssertEqual(first?.done, false)
    }

    func testEmptyStateAndDiaryFallback() {
        let now = date(11, 10)
        let withoutDiary = OneThingEngine.candidates(
            AnswerCardInput(todos: [], hasDiaryToday: false, proactive: [], now: now),
            calendar: calendar
        )
        XCTAssertEqual(withoutDiary.map(\.source), [.diary])
        XCTAssertEqual(withoutDiary.first?.id, "diary-today")

        let withDiary = OneThingEngine.candidates(
            AnswerCardInput(todos: [], hasDiaryToday: true, proactive: [], now: now),
            calendar: calendar
        )
        XCTAssertEqual(withDiary.map(\.source), [.empty])
        XCTAssertEqual(withDiary.first?.id, OneThingEngine.emptyCandidateID)
        XCTAssertEqual(withDiary.first?.title, "今天还没有安排")
    }

    func testDoneTodoIsSkipped() {
        let now = date(11, 10)
        var done = todo("已经做完", due: date(10, 9))
        done.isDone = true
        let items = OneThingEngine.candidates(
            AnswerCardInput(todos: [done], hasDiaryToday: true, proactive: [], now: now),
            calendar: calendar
        )
        XCTAssertEqual(items.map(\.id), [OneThingEngine.emptyCandidateID])
    }

    func testRotationNeverRepeatsCurrentCandidate() {
        XCTAssertEqual(OneThingEngine.nextIndex(current: 0, count: 3), 1)
        XCTAssertEqual(OneThingEngine.nextIndex(current: 1, count: 3), 2)
        XCTAssertEqual(OneThingEngine.nextIndex(current: 2, count: 3), 0)
        XCTAssertEqual(OneThingEngine.nextIndex(current: 0, count: 1), 0)
        XCTAssertEqual(OneThingEngine.nextIndex(current: 8, count: 0), 0)
    }

    /// 四端读取同一份输入时，id / 标题 / Siri 播报必须一致。
    func testWidgetAndSiriShareTheSameCandidate() {
        let now = date(11, 10)
        let item = todo("交水电费", due: date(10, 9))
        let input = AnswerCardInput(
            todos: [item],
            hasDiaryToday: true,
            proactive: [],
            now: now
        )

        let card = OneThingEngine.candidates(input, calendar: calendar).first
        let resolved = OneThingResolver.resolve(
            todos: [item],
            hasDiaryToday: true,
            proactive: [],
            now: now,
            calendar: calendar
        )
        let snapshot = WidgetSnapshot(
            oneThingTitle: resolved.title,
            oneThingDone: resolved.isDone,
            oneThingTodoID: resolved.todoID?.uuidString,
            oneThingID: resolved.id
        )
        let spoken = TodaySummaryComposer.summary(snapshot: snapshot, period: .day)

        XCTAssertEqual(card?.id, resolved.id)
        XCTAssertEqual(card?.title, resolved.title)
        XCTAssertEqual(snapshot.oneThingID, card?.id)
        XCTAssertTrue(spoken.contains(resolved.title))
    }
}