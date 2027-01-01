import XCTest
@testable import GameMate

/// 板块二：代码块与表格解析（渲染层横向滑动 + 一键复制的数据来源）。
final class MarkdownBlockTests: XCTestCase {

    func testPlainParagraphStaysOneBlock() {
        let text = "第一段。\n\n第二段里有 **加粗** 和 `行内代码`。"
        let blocks = MarkdownBlockParser.parse(text)

        XCTAssertEqual(blocks.count, 1)
        guard case .paragraph(let paragraph) = blocks[0] else {
            return XCTFail("应该是一个段落块")
        }
        XCTAssertTrue(paragraph.contains("第二段里有"))
        XCTAssertTrue(paragraph.contains("**加粗**"))
    }

    func testEmptyTextProducesNoBlocks() {
        XCTAssertTrue(MarkdownBlockParser.parse("   \n\n ").isEmpty)
    }

    func testFencedCodeBlockWithLanguage() throws {
        let text = """
        看这段：
        ```swift
        let a = 1
        let b = 2
        ```
        就这些。
        """
        let blocks = MarkdownBlockParser.parse(text)
        XCTAssertEqual(blocks.count, 3)

        guard case .code(let language, let code) = blocks[1] else {
            return XCTFail("中间应该是代码块")
        }
        XCTAssertEqual(language, "swift")
        XCTAssertEqual(code, "let a = 1\nlet b = 2")
    }

    func testFencedCodeBlockWithoutLanguage() throws {
        let text = "```\nx\n```"
        let blocks = MarkdownBlockParser.parse(text)
        guard case .code(let language, let code) = blocks.first else {
            return XCTFail("应该是代码块")
        }
        XCTAssertNil(language)
        XCTAssertEqual(code, "x")
    }

    func testUnclosedCodeFenceKeepsEveryLine() throws {
        let text = "```python\nprint(1)\nprint(2)"
        let blocks = MarkdownBlockParser.parse(text)
        guard case .code(_, let code) = blocks.first else {
            return XCTFail("应该是代码块")
        }
        // 不吞字：没闭合也把剩下的行都留下
        XCTAssertEqual(code, "print(1)\nprint(2)")
    }

    func testTableParsingWithAlignment() throws {
        let text = """
        | 工具 | 价格 | 备注 |
        | :--- | ---: | :---: |
        | Swift | 免费 | 官方 |
        | Loom | 付费 | 插件 |
        """
        let blocks = MarkdownBlockParser.parse(text)
        XCTAssertEqual(blocks.count, 1)

        guard case .table(let table) = blocks[0] else {
            return XCTFail("应该是表格块")
        }
        XCTAssertEqual(table.header, ["工具", "价格", "备注"])
        XCTAssertEqual(table.rowCount, 2)
        XCTAssertEqual(table.rows.last, ["Loom", "付费", "插件"])
        XCTAssertEqual(table.alignment(at: 0), .leading)
        XCTAssertEqual(table.alignment(at: 1), .trailing)
        XCTAssertEqual(table.alignment(at: 2), .center)
    }

    func testTableMarkdownRoundTrip() throws {
        let text = "| a | b |\n| --- | --- |\n| 1 | 2 |"
        guard case .table(let table) = try XCTUnwrap(MarkdownBlockParser.parse(text).first) else {
            return XCTFail("应该是表格块")
        }
        XCTAssertEqual(table.markdown(), "| a | b |\n| --- | --- |\n| 1 | 2 |")
    }

    func testShortRowsArePaddedToHeaderWidth() throws {
        let text = "| a | b | c |\n| --- | --- | --- |\n| 1 |"
        guard case .table(let table) = try XCTUnwrap(MarkdownBlockParser.parse(text).first) else {
            return XCTFail("应该是表格块")
        }
        XCTAssertEqual(table.rows.first, ["1", "", ""])
    }

    func testDelimiterRowMustMatchHeaderColumnCount() {
        let bad = ["| a | b |", "| --- |", "| 1 | 2 |"]
        XCTAssertFalse(MarkdownBlockParser.isTableStart(bad, at: 0))

        let good = ["| a | b |", "| --- | --- |", "| 1 | 2 |"]
        XCTAssertTrue(MarkdownBlockParser.isTableStart(good, at: 0))
    }

    func testPlainTextWithPipesButNoDelimiterIsNotATable() {
        let lines = ["a | b", "下一行不是分隔行"]
        XCTAssertFalse(MarkdownBlockParser.isTableStart(lines, at: 0))
    }

    func testCellsStripOuterPipes() {
        XCTAssertEqual(MarkdownBlockParser.cells(of: "| a | b |"), ["a", "b"])
        XCTAssertEqual(MarkdownBlockParser.cells(of: "a | b"), ["a", "b"])
        XCTAssertTrue(MarkdownBlockParser.cells(of: "没有竖线").isEmpty)
    }

    func testCodeBlockFollowedByTableBothKept() {
        let text = """
        ```json
        {"a": 1}
        ```

        | k | v |
        | --- | --- |
        | a | 1 |
        """
        let blocks = MarkdownBlockParser.parse(text)
        XCTAssertEqual(blocks.count, 2)
        guard case .code = blocks[0], case .table = blocks[1] else {
            return XCTFail("应该是代码块 + 表格")
        }
    }
}