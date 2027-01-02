import XCTest
@testable import GameMate

final class TodoLookupTests: XCTestCase {

    private func item(_ title: String) -> TodoItem {
        var item = TodoItem()
        item.title = title
        return item
    }

    /// 命中几条就返回几条，交给上层决定要不要追问
    func testFindsEveryMatch() {
        let items = [item("买牛奶"), item("牛奶到货"), item("交周报")]

        XCTAssertEqual(TodoLookup.matches("牛奶", in: items).map(\.title), ["买牛奶", "牛奶到货"])
    }

    func testSingleMatch() {
        let items = [item("买牛奶"), item("交周报")]

        XCTAssertEqual(TodoLookup.matches("周报", in: items).map(\.title), ["交周报"])
    }

    /// 空关键词不能匹配所有待办——那是改错数据的入口
    func testEmptyQueryMatchesNothing() {
        XCTAssertTrue(TodoLookup.matches("   ", in: [item("买牛奶")]).isEmpty)
        XCTAssertTrue(TodoLookup.matches("", in: [item("买牛奶")]).isEmpty)
    }
}
