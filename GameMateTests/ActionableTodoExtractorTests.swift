import XCTest
@testable import GameMate

/// 板块二：从 AI 回复里抽「可勾选待办」并批量入库。
final class ActionableTodoExtractorTests: XCTestCase {

    func testCheckboxItemsAreExtracted() {
        let text = """
        明天可以先做这几件：
        - [ ] 把周报写完
        - [ ] 给测试同学发版本
        - [x] 已经跑过一遍自测
        """
        let items = ActionableTodoExtractor.items(in: text)

        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.first?.title, "把周报写完")
        XCTAssertEqual(items.first?.isAlreadyChecked, false)
        XCTAssertEqual(items.last?.isAlreadyChecked, true)
    }

    func testPendingItemsExcludeAlreadyChecked() {
        let text = "- [ ] 做 A\n- [x] 做 B"
        let pending = ActionableTodoExtractor.pendingItems(in: text)

        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.title, "做 A")
    }

    func testSectionHeadingBulletsBecomeTodos() {
        let text = """
        结论很清楚。

        ## 待办
        - 补一版说明文档
        - 把链接发给运营
        """
        let items = ActionableTodoExtractor.items(in: text)

        XCTAssertEqual(items.map(\.title), ["补一版说明文档", "把链接发给运营"])
    }

    func testNumberedItemsUnderActionSection() {
        let text = """
        **行动清单**
        1. 先复现问题
        2. 再补回归用例
        """
        let items = ActionableTodoExtractor.items(in: text)

        XCTAssertEqual(items.map(\.title), ["先复现问题", "再补回归用例"])
    }

    func testBulletsOutsideTodoSectionAreIgnored() {
        let text = """
        ## 优点
        - 启动快
        - 体积小
        """
        XCTAssertTrue(ActionableTodoExtractor.items(in: text).isEmpty)
    }

    func testCodeFenceContentIsIgnored() {
        let text = """
        ```markdown
        - [ ] 这行是示例，不该被抽出来
        ```
        - [ ] 这行才是真待办
        """
        let items = ActionableTodoExtractor.items(in: text)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "这行才是真待办")
    }

    func testDuplicateItemsAreCollapsed() {
        let text = "- [ ] 写周报\n- [ ]  写周报  "
        XCTAssertEqual(ActionableTodoExtractor.items(in: text).count, 1)
    }

    func testStableIDIgnoresWhitespaceAndCase() {
        XCTAssertEqual(
            ActionableTodoExtractor.stableID(for: "Write Report"),
            ActionableTodoExtractor.stableID(for: " write  report ")
        )
    }

    func testTodoTitleIsClampedWithoutBreakingWords() {
        let item = ActionableTodo(title: String(repeating: "字", count: 80))
        let title = ActionableTodoExtractor.todoTitle(for: item, limit: 10)

        XCTAssertEqual(title.count, 11)
        XCTAssertTrue(title.hasSuffix("…"))
    }

    func testEmptyTextYieldsNothing() {
        XCTAssertTrue(ActionableTodoExtractor.items(in: "").isEmpty)
        XCTAssertTrue(ActionableTodoExtractor.items(in: "   \n ").isEmpty)
    }

    func testCheckboxParserRejectsPlainLinks() {
        XCTAssertNil(ActionableTodoExtractor.checkboxItem("[链接](https://example.com)"))
        XCTAssertNil(ActionableTodoExtractor.checkboxItem("- [ ]    "))
        XCTAssertEqual(ActionableTodoExtractor.checkboxItem("- [ ] 干活")?.title, "干活")
    }
}