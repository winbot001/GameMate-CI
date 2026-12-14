import XCTest
@testable import GameMate

final class OneThingResolverTests: XCTestCase {
    private func todo(
        _ title: String,
        done: Bool = false,
        due: Date? = nil,
        priority: TodoItem.Priority = .normal,
        created: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> TodoItem {
        var item = TodoItem()
        item.title = title
        item.isDone = done
        item.dueDate = due
        item.priority = priority
        item.createdAt = created
        return item
    }

    func testOverdueTodoComesFirst() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let overdue = todo("逾期的报销", due: now.addingTimeInterval(-3_600))
        let later = todo("今天下午的会", due: now.addingTimeInterval(3_600))

        let resolved = OneThingResolver.resolve(todos: [later, overdue], hasDiaryToday: true, now: now)
        XCTAssertEqual(resolved.title, "逾期的报销")
        XCTAssertEqual(resolved.todoID, overdue.id)
        XCTAssertFalse(resolved.isDone)
        XCTAssertEqual(resolved.id, "todo-\(overdue.id.uuidString)")
    }

    func testHighPriorityWinsAmongTodayItems() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let normal = todo("普通", due: now.addingTimeInterval(600))
        let high = todo("紧急", due: now.addingTimeInterval(3_600), priority: .high)

        let resolved = OneThingResolver.resolve(todos: [normal, high], hasDiaryToday: false, now: now)
        XCTAssertEqual(resolved.title, "紧急")
    }

    /// 没有截止时间的待办不再抢「今天一件事」：优先级沿用答案卡，
    /// 没有到期项时落到「给今天留一句」，与今天页完全一致。
    func testUndatedActiveTodoFallsThroughToDiary() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let noDue = todo("没有截止时间")
        let resolved = OneThingResolver.resolve(todos: [noDue], hasDiaryToday: false, now: now)
        XCTAssertEqual(resolved.title, "给今天留一句")
        XCTAssertEqual(resolved.id, "diary-today")
        XCTAssertNil(resolved.todoID)
    }

    func testCompletedTodosAreIgnored() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let done = todo("做完了", done: true, due: now)
        let resolved = OneThingResolver.resolve(todos: [done], hasDiaryToday: true, now: now)
        XCTAssertNil(resolved.todoID)
        XCTAssertFalse(resolved.isDone)
        XCTAssertEqual(resolved.title, "今天还没有安排")
        XCTAssertEqual(resolved.id, "empty")
    }

    func testEmptyStateWithoutDiaryAsksForOneLine() {
        let resolved = OneThingResolver.resolve(todos: [], hasDiaryToday: false)
        XCTAssertEqual(resolved.title, "给今天留一句")
        XCTAssertEqual(resolved.id, "diary-today")
        XCTAssertNil(resolved.todoID)
        XCTAssertFalse(resolved.isDone)
    }

    func testEmptyStateWithDiaryIsHonestEmptyState() {
        let resolved = OneThingResolver.resolve(todos: [], hasDiaryToday: true)
        XCTAssertEqual(resolved.title, "今天还没有安排")
        XCTAssertEqual(resolved.id, "empty")
        XCTAssertNil(resolved.todoID)
        XCTAssertFalse(resolved.isDone)
    }

    /// 小组件 / Siri 的解析结果必须与今天页答案卡指向同一个 id 和同一句话。
    func testWidgetResolverMatchesAnswerCard() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let high = todo("紧急", due: now.addingTimeInterval(3_600), priority: .high)
        let lower = todo("普通", due: now.addingTimeInterval(600))

        let card = AnswerCardEngine.candidates(
            AnswerCardInput(todos: [lower, high], hasDiaryToday: false, proactive: [], now: now)
        ).first
        let widget = OneThingResolver.resolve(
            todos: [lower, high],
            hasDiaryToday: false,
            proactive: [],
            now: now
        )

        XCTAssertEqual(card?.id, widget.id)
        XCTAssertEqual(card?.title, widget.title)
        XCTAssertEqual(card?.source, AnswerCandidate.Source.todayTodo)
    }
}