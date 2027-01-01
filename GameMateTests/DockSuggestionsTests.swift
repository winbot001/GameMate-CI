import XCTest
@testable import GameMate

final class DockSuggestionsTests: XCTestCase {
    private func todo(_ title: String) -> TodoItem {
        var item = TodoItem()
        item.title = title
        return item
    }

    func testHomeSuggestsTopTodoFirst() {
        let items = DockSuggestions.items(
            tab: .home,
            context: AskContext(tab: "今天"),
            todos: [todo("收尾昨晚的 SwiftUI 笔记")]
        )

        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(items[0].prompt.contains("收尾昨晚的 SwiftUI 笔记"))
        XCTAssertTrue(items[0].title.contains("收尾昨晚"))
        XCTAssertEqual(Set(items.map(\.id)).count, 3)
        XCTAssertTrue(items.allSatisfy { !$0.prompt.isEmpty })
    }

    func testHomeWithoutTodoFallsBackToPlanning() {
        let items = DockSuggestions.items(
            tab: .home,
            context: AskContext(tab: "今天"),
            todos: []
        )

        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].id, "home-plan")
        XCTAssertFalse(items[0].autoSend && items[0].title.isEmpty)
    }

    func testDiscoverUsesCurrentItemContext() {
        var context = AskContext(tab: "探索", pageDetail: "GitHub")
        context.itemTitle = "apple / swift-syntax"

        let items = DockSuggestions.items(tab: .discover, context: context, todos: [])

        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(items[0].title.contains("apple"))
        XCTAssertTrue(items[0].prompt.contains("apple / swift-syntax"))
    }

    func testNotesAlwaysReturnsThreeSuggestions() {
        let items = DockSuggestions.items(
            tab: .notes,
            context: AskContext(tab: "足迹", pageDetail: "日记"),
            todos: []
        )

        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(Set(items.map(\.id)).count, 3)
        XCTAssertTrue(items.allSatisfy { !$0.title.isEmpty && !$0.prompt.isEmpty })
    }
}