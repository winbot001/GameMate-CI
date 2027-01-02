import XCTest
@testable import GameMate

/// `search_knowledge_base` 工具的契约：schema 形状、命中转 sources、空结果处理。
///
/// 这个工具会打到 `KnowledgeBaseStore.shared`（App 真实的落盘库），
/// 所以每个用例开始前先清空一次，测试之间互不影响。
@MainActor
final class KnowledgeToolTests: XCTestCase {

    /// 每个用例开始前把共享库清空，并把来源登记表归零；
    /// 用例结束不强求清理（下一个用例自己会重置），避免在 `@MainActor` 类里
    /// 覆写非隔离的 `setUp/tearDown` 触发 actor 隔离告警。
    private func resetStore() async {
        try? await KnowledgeBaseStore.shared.deleteAll()
        SourceRegistry.reset()
    }

    private func payload(_ text: String) -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return object
    }

    private func context() -> ToolContext {
        ToolContext(settings: SettingsStore(), todos: TodoStore(), diary: DiaryStore())
    }

    // MARK: - schema

    func testToolIsRegisteredWithExpectedName() async {
        await resetStore()
        XCTAssertTrue(WhaleToolRegistry.handles("search_knowledge_base"))
        XCTAssertEqual(WhaleToolRegistry.displayTitle(for: "search_knowledge_base"), "查我的资料库")
        XCTAssertNotNil(WhaleToolRegistry.tool(named: "search_knowledge_base"))
    }

    func testSchemaDeclaresQueryAndOptionalLimit() throws {
        let tool = try XCTUnwrap(WhaleToolRegistry.tool(named: "search_knowledge_base"))
        XCTAssertEqual(tool.spec["type"] as? String, "function")

        let function = try XCTUnwrap(tool.spec["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, "search_knowledge_base")
        XCTAssertFalse((function["description"] as? String ?? "").isEmpty)

        let parameters = try XCTUnwrap(function["parameters"] as? [String: Any])
        XCTAssertEqual(parameters["type"] as? String, "object")
        let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
        let queryProperty = try XCTUnwrap(properties["query"] as? [String: Any])
        let limitProperty = try XCTUnwrap(properties["limit"] as? [String: Any])
        XCTAssertEqual(queryProperty["type"] as? String, "string")
        XCTAssertEqual(limitProperty["type"] as? String, "integer")

        let required = try XCTUnwrap(parameters["required"] as? [String])
        XCTAssertEqual(required, ["query"], "只有 query 是必填")
        XCTAssertGreaterThan(tool.timeout, 0)
        XCTAssertLessThanOrEqual(tool.timeout, 20)
    }

    func testQuerySummaryShowsTheKeyword() async {
        await resetStore()
        XCTAssertEqual(
            WhaleToolRegistry.querySummary(for: "search_knowledge_base", arguments: ["query": "着色器"]),
            "着色器"
        )
    }

    // MARK: - 参数校验

    func testEmptyQueryReturnsReadableError() async {
        await resetStore()
        let result = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "   "],
            context: context()
        )
        let object = payload(result)
        XCTAssertNotNil(object["error"] as? String)
    }

    // MARK: - 空结果

    func testEmptyLibraryReturnsHonestNote() async {
        await resetStore()
        let result = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "着色器"],
            context: context()
        )
        let object = payload(result)
        XCTAssertEqual(object["count"] as? Int, 0)
        XCTAssertEqual((object["items"] as? [Any])?.count, 0)
        let note = object["note"] as? String ?? ""
        XCTAssertTrue(note.contains("空"), "空资料库要给一句实话：\(note)")
        XCTAssertTrue(SourceRegistry.items.isEmpty, "没有命中就不该登记来源")
    }

    func testQueryMissReturnsNoItems() async throws {
        await resetStore()
        _ = try await KnowledgeBaseStore.shared.insertText("这里的着色器编译花了两秒。", title: "渲染", kind: .note)
        let result = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "股票行情"],
            context: context()
        )
        let object = payload(result)
        XCTAssertEqual(object["count"] as? Int, 0)
        XCTAssertTrue((object["note"] as? String ?? "").contains("没有"))
    }

    // MARK: - 命中

    func testHitsBecomeStructuredItems() async throws {
        await resetStore()
        _ = try await KnowledgeBaseStore.shared.insertText(
            String(repeating: "PDF 第 4 页讲的是着色器缓存。", count: 12),
            title: "显卡手册.pdf",
            kind: .pdf
        )

        let result = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "着色器", "limit": 3],
            context: context()
        )
        let object = payload(result)
        XCTAssertEqual(object["query"] as? String, "着色器")
        let items = try XCTUnwrap(object["items"] as? [[String: Any]])
        XCTAssertFalse(items.isEmpty)

        let first = items[0]
        XCTAssertEqual(first["doc_title"] as? String, "显卡手册.pdf")
        XCTAssertFalse((first["text"] as? String ?? "").isEmpty)
        XCTAssertNotNil(first["date"] as? String)
        XCTAssertEqual(first["source_kind"] as? String, "PDF")
        XCTAssertEqual(first["citation"] as? String, "资料库 · 《显卡手册.pdf》")
    }

    func testHitsAreRegisteredAsClickableSources() async throws {
        await resetStore()
        _ = try await KnowledgeBaseStore.shared.insertText(
            String(repeating: "这段正文里提到了着色器。", count: 20),
            title: "笔记.md",
            kind: .note
        )

        _ = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "着色器"],
            context: context()
        )

        XCTAssertFalse(SourceRegistry.items.isEmpty, "命中必须登记成来源")
        XCTAssertTrue(
            SourceRegistry.items.contains { $0.title.hasPrefix("资料库 · 《笔记.md》") },
            "来源标题口径不对：\(SourceRegistry.items.map(\.title))"
        )
        XCTAssertTrue(
            SourceRegistry.sourceLinks.contains { $0.url.hasPrefix("gamemate://knowledge") },
            "站内出处应该用 gamemate://knowledge 深链"
        )
    }

    func testToolResultStatusIsSuccess() async throws {
        await resetStore()
        _ = try await KnowledgeBaseStore.shared.insertText("这里的着色器很慢。", title: "性能", kind: .note)
        let result = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "着色器"],
            context: context()
        )
        XCTAssertEqual(WhaleToolRegistry.status(forResult: result), .success)
        XCTAssertEqual(WhaleToolRegistry.resultBrief(forResult: result), "1 条")
    }

    func testChineseAndEnglishQueriesBothWork() async throws {
        await resetStore()
        _ = try await KnowledgeBaseStore.shared.insertText(
            "awesome-gamedev 是一份游戏开发清单，里面讲了着色器优化的思路。",
            title: "清单",
            kind: .web
        )
        let chineseResult = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "着色器"],
            context: context()
        )
        let chinese = payload(chineseResult)
        XCTAssertEqual(chinese["count"] as? Int, 1)

        let englishResult = await WhaleToolRegistry.run(
            name: "search_knowledge_base",
            arguments: ["query": "awesome-gamedev"],
            context: context()
        )
        let english = payload(englishResult)
        XCTAssertEqual(english["count"] as? Int, 1)
    }
}