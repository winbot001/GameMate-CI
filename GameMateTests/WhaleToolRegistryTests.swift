import XCTest
@testable import GameMate

/// 标准工具注册表的契约：9 个 canonical 工具、schema 形状、参数分发、超时与错误兜底。
@MainActor
final class WhaleToolRegistryTests: XCTestCase {

    private func context() -> ToolContext {
        ToolContext(settings: SettingsStore(), todos: TodoStore(), diary: DiaryStore())
    }

    private func payload(_ text: String) -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return object
    }

    func testRegistryCoversSevenStandardTools() {
        let names = WhaleToolRegistry.all.map(\.name)

        // 30→27 确认口径：删除 get_stock_quote / get_footprint_summary / manage_diary
        // HelloGitHub 月刊接入后新增 hellogithub_periodical → 8 个
        XCTAssertEqual(names.count, 8)
        XCTAssertEqual(Set(names).count, names.count, "工具名不能重复")
        XCTAssertEqual(
            Set(names),
            Set([
                "web_search", "github_repo_brief", "hellogithub_periodical", "get_weather",
                "get_discover_feed", "manage_todos", "save_user_rule", "search_knowledge_base"
            ])
        )
    }

    /// 每一个都要是 OpenAI 兼容的 function 形状，否则模型那边的 tools 会 400
    func testEveryToolHasValidOpenAISchema() {
        for tool in WhaleToolRegistry.all {
            XCTAssertEqual(tool.spec["type"] as? String, "function", "\(tool.name) 缺少 type=function")

            guard let function = tool.spec["function"] as? [String: Any] else {
                XCTFail("\(tool.name) 缺少 function")
                continue
            }
            XCTAssertEqual(function["name"] as? String, tool.name)
            let description = (function["description"] as? String) ?? ""
            XCTAssertFalse(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(tool.name) 缺少描述")

            guard let parameters = function["parameters"] as? [String: Any] else {
                XCTFail("\(tool.name) 缺少 parameters")
                continue
            }
            XCTAssertEqual(parameters["type"] as? String, "object")
            XCTAssertNotNil(parameters["properties"] as? [String: Any])
            XCTAssertNotNil(parameters["required"] as? [String])

            XCTAssertFalse(tool.displayTitle.isEmpty, "\(tool.name) 缺少过程卡标题")
            XCTAssertGreaterThan(tool.timeout, 0, "\(tool.name) 必须带超时")
            XCTAssertLessThanOrEqual(tool.timeout, 20, "\(tool.name) 超时太长会把对话拖死")
        }
    }

    /// 合并进请求时按名字去重：既有的 web_search / get_weather / manage_todos 只留一份
    func testMergedSpecsDeduplicatesAgainstToolbox() {
        let merged = WhaleToolRegistry.mergedSpecs(AssistantToolbox.specs)
        let names = merged.compactMap { WhaleToolRegistry.functionName($0) }

        XCTAssertEqual(names.count, merged.count)
        XCTAssertEqual(Set(names).count, names.count, "合并后出现了同名工具")

        let overlaps = Set(WhaleToolRegistry.all.map(\.name))
            .intersection(Set(AssistantToolbox.all.map(\.name)))
        XCTAssertEqual(overlaps, ["web_search", "get_weather", "manage_todos"])

        // 既有 23 个 + 本表新增的 5 个（另外 3 个和既有同名，不重复发）= 28
        XCTAssertEqual(merged.count, AssistantToolbox.all.count + 5)
        XCTAssertEqual(merged.count, 28, "对外工具总数应为 28")
        XCTAssertEqual(Set(names), Set(AssistantToolbox.all.map(\.name)).union([
            "github_repo_brief", "hellogithub_periodical", "get_discover_feed", "save_user_rule", "search_knowledge_base"
        ]))
    }

    /// 语音模式只要既有过滤生效（不带联网搜索），合并后也不能把 web_search 塞回来
    func testMergedSpecsKeepsVoiceFilter() {
        let names = WhaleToolRegistry.mergedSpecs(AssistantToolbox.callSpecs)
            .compactMap { WhaleToolRegistry.functionName($0) }

        XCTAssertFalse(names.contains("web_search"))
        XCTAssertFalse(names.contains("fetch_url"))
        XCTAssertTrue(names.contains("get_weather"))
        XCTAssertTrue(names.contains("github_repo_brief"))
        XCTAssertTrue(names.contains("save_user_rule"))
    }

    func testHandlesOnlyOwnTools() {
        XCTAssertTrue(WhaleToolRegistry.handles("github_repo_brief"))
        XCTAssertTrue(WhaleToolRegistry.handles("hellogithub_periodical"))
        XCTAssertTrue(WhaleToolRegistry.handles("save_user_rule"))
        XCTAssertFalse(WhaleToolRegistry.handles("set_alarm"))
        XCTAssertNotNil(WhaleToolRegistry.tool(named: "get_discover_feed"))
        XCTAssertNil(WhaleToolRegistry.tool(named: "get_footprint_summary"))
        XCTAssertNil(WhaleToolRegistry.tool(named: "get_stock_quote"))
        XCTAssertNil(WhaleToolRegistry.tool(named: "manage_diary"))
    }

    /// 没有这个工具：把错误压成 JSON 交给模型，不抛异常、不卡住
    func testUnknownToolReturnsStructuredError() async {
        let result = await WhaleToolRegistry.run(name: "no_such_tool", arguments: [:], context: context())
        let object = payload(result)

        XCTAssertEqual(object["tool"] as? String, "no_such_tool")
        XCTAssertNotNil(object["error"] as? String)
    }

    /// 参数分发：缺必填参数时给模型一句能读懂的错误，而不是 500
    func testMissingArgumentReturnsReadableError() async {
        let result = await WhaleToolRegistry.run(
            name: "github_repo_brief",
            arguments: [:],
            context: context()
        )
        let object = payload(result)

        XCTAssertNotNil(object["error"] as? String)
        XCTAssertTrue((object["error"] as? String ?? "").contains("仓库"))
    }

    func testBlankRuleIsRejected() async {
        let result = await WhaleToolRegistry.run(
            name: "save_user_rule",
            arguments: ["content": "   "],
            context: context()
        )
        XCTAssertNotNil(payload(result)["error"] as? String)
    }

    /// 单工具超时：到点必须熔断成结构化错误，不能让整轮对话挂死
    func testTimeoutIsConvertedToStructuredError() async {
        let result = await WhaleToolRegistry.runWithTimeout(toolName: "slow_tool", timeout: 0.05) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return #"{"ok":true}"#
        }
        let object = payload(result)

        XCTAssertEqual(object["tool"] as? String, "slow_tool")
        let error = object["error"] as? String ?? ""
        XCTAssertTrue(error.contains("太久了"), "超时文案不对：\(error)")
    }

    func testFastToolPassesThroughUntouched() async {
        let result = await WhaleToolRegistry.runWithTimeout(toolName: "quick", timeout: 2) {
            #"{"ok":true}"#
        }
        XCTAssertEqual(result, #"{"ok":true}"#)
    }

    /// 状态判定：只看顶层字段，不被正文里的 "error" 字样带偏
    func testStatusMapping() {
        XCTAssertEqual(WhaleToolRegistry.status(forResult: #"{"error":"没搜到"}"#), .failed)
        XCTAssertEqual(WhaleToolRegistry.status(forResult: #"{"fallback":true,"items":[]}"#), .fallback)
        XCTAssertEqual(WhaleToolRegistry.status(forResult: #"{"degraded":true}"#), .fallback)
        XCTAssertEqual(WhaleToolRegistry.status(forResult: #"{"items":[{"text":"error 这个词出现在结果里"}]}"#), .success)
        XCTAssertEqual(WhaleToolRegistry.status(forResult: "纯文本"), .success)
    }

    func testResultBriefIsShortAndHonest() {
        XCTAssertEqual(
            WhaleToolRegistry.resultBrief(forResult: #"{"error":"没搜到"}"#),
            "失败：没搜到"
        )
        XCTAssertEqual(
            WhaleToolRegistry.resultBrief(forResult: #"{"items":[{},{},{}]}"#),
            "3 条"
        )
        XCTAssertEqual(
            WhaleToolRegistry.resultBrief(forResult: #"{"saved":"介绍项目先写安装命令"}"#),
            "已保存：介绍项目先写安装命令"
        )
    }

    /// 过程卡上的入参摘要必须是能看懂的一句，不能是整段 JSON
    func testQuerySummaryIsHumanReadable() {
        XCTAssertEqual(
            WhaleToolRegistry.querySummary(for: "github_repo_brief", arguments: ["repo": "a/b"]),
            "a/b"
        )
        XCTAssertEqual(
            WhaleToolRegistry.querySummary(for: "get_weather", arguments: [:]),
            ""
        )
        XCTAssertEqual(
            WhaleToolRegistry.querySummary(for: "get_activity_status", arguments: ["days": 7]),
            "近 7 天"
        )
        XCTAssertEqual(
            WhaleToolRegistry.querySummary(for: "manage_todos", arguments: ["action": "add", "title": "交周报"]),
            "add · 交周报"
        )
    }

    func testDisplayTitlesMatchTheAbility() {
        XCTAssertEqual(WhaleToolRegistry.displayTitle(for: "github_repo_brief"), "读取 GitHub README")
        XCTAssertEqual(WhaleToolRegistry.displayTitle(for: "get_activity_status"), "查今日活动")
        XCTAssertEqual(WhaleToolRegistry.displayTitle(for: "save_user_rule"), "记住这条规则")
        // 老工具也有说人话的标题，不暴露工具名
        XCTAssertEqual(WhaleToolRegistry.displayTitle(for: "get_stock"), "查行情")
        XCTAssertFalse(WhaleToolRegistry.displayTitle(for: "update_todo").contains("_"))
    }
}