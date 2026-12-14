import XCTest
@testable import GameMate

final class TimelineBuilderTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func time(day: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testSameDayMixesDiaryAndTodoInTimeOrder() {
        var todo = TodoItem()
        todo.title = "开会"
        todo.dueDate = time(day: 28, hour: 10)

        var entry = DiaryEntry()
        entry.text = "今天"
        entry.date = time(day: 28, hour: 9)

        let days = TimelineBuilder.days(todos: [todo], diary: [entry], calendar: calendar)

        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].items.count, 2)
        if case .diary = days[0].items[0] {} else { XCTFail("日记应该排在前面") }
        if case .todo = days[0].items[1] {} else { XCTFail("待办应该排在后面") }
    }

    func testUndatedTodoFallsBackToCreationDay() {
        var todo = TodoItem()
        todo.title = "随手记"
        todo.createdAt = time(day: 27, hour: 21)
        todo.dueDate = nil

        let days = TimelineBuilder.days(todos: [todo], diary: [], calendar: calendar)

        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(calendar.startOfDay(for: days[0].day), calendar.startOfDay(for: time(day: 27, hour: 0)))
    }

    func testNewerDaysComeFirst() {
        var first = TodoItem()
        first.title = "一号"
        first.dueDate = time(day: 1, hour: 9)

        var second = TodoItem()
        second.title = "二号"
        second.dueDate = time(day: 2, hour: 9)

        let days = TimelineBuilder.days(todos: [first, second], diary: [], calendar: calendar)
        XCTAssertEqual(days.count, 2)
        XCTAssertTrue(days[0].day > days[1].day)
    }
}
