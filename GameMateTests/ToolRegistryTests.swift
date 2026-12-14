import XCTest
@testable import GameMate

@MainActor
final class ToolRegistryTests: XCTestCase {

    func testRegistryHasTwentyThreeUniqueTools() {
        let names = AssistantToolbox.all.map(\.name)

        XCTAssertEqual(names.count, 23)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertTrue(names.contains("manage_todos"))
        XCTAssertTrue(names.contains("plan_day"))
        XCTAssertTrue(names.contains("get_activity_status"))
    }

    /// 活动与运动状态是只读工具，不需要确认
    func testActivityStatusIsReadOnly() {
        let tool = AssistantToolbox.tool(named: "get_activity_status")
        XCTAssertEqual(tool?.access, .read)
        XCTAssertNil(tool?.confirmationText(for: [:]))
    }

    /// 注册表里的每个工具都必须出现在发给模型的描述里，
    /// 否则它能执行但模型不知道它存在
    func testEveryRegisteredToolIsAdvertised() {
        let advertised = AssistantToolbox.specs.compactMap { spec in
            (spec["function"] as? [String: Any])?["name"] as? String
        }

        XCTAssertEqual(Set(advertised), Set(AssistantToolbox.all.map(\.name)))
        XCTAssertEqual(advertised.count, AssistantToolbox.all.count)
    }

    /// 第三层补的工具都要真的进注册表，否则模型看不到
    func testActionToolsAreRegistered() {
        for name in ["get_stock", "manage_position", "write_diary", "update_todo", "set_alarm", "manage_alarms", "schedule_task", "manage_scheduled_tasks", "undo_last_action", "control_music", "open_screen"] {
            XCTAssertNotNil(AssistantToolbox.tool(named: name), "\(name) 没注册")
        }
    }

    /// S2：新增类写操作直接执行（access = .write），删除类才需要确认（.destructive）
    func testWritePolicySplitsAdditiveAndDestructive() {
        let writes = Set(AssistantToolbox.all.filter { $0.access == .write }.map(\.name))
        XCTAssertEqual(writes, [
            "manage_todos", "update_todo", "write_diary", "manage_position",
            "set_alarm", "manage_alarms", "schedule_task", "manage_scheduled_tasks",
            "undo_last_action", "remember"
        ])

        // 没有任何工具的 base access 是 destructive：是否危险按 action 动态判断
        XCTAssertTrue(AssistantToolbox.all.allSatisfy { $0.access != .destructive })
    }

    /// 删除待办是破坏性操作，要确认；新增待办直接执行
    func testTodoDeleteIsDestructiveButAddIsNot() {
        let tool = try? XCTUnwrap(AssistantToolbox.tool(named: "update_todo"))
        XCTAssertEqual(
            tool?.resolvedAccess(for: ["action": "delete", "query": "买牛奶"]),
            .destructive
        )
        XCTAssertEqual(
            tool?.resolvedAccess(for: ["action": "complete", "query": "买牛奶"]),
            .write
        )

        let manage = AssistantToolbox.tool(named: "manage_todos")
        XCTAssertEqual(manage?.resolvedAccess(for: ["action": "add", "title": "交周报"]), .write)
        // 新增不再弹确认卡，改成直接执行 + 收据
        XCTAssertNil(manage?.confirmationText(for: ["action": "add", "title": "交周报"]))
    }

    func testTodoDeleteAsksBeforeDeleting() {
        let tool = AssistantToolbox.tool(named: "update_todo")
        XCTAssertNotNil(tool)
        XCTAssertEqual(
            tool?.confirmationText(for: ["action": "delete", "query": "买牛奶"]),
            "要删除待办「买牛奶」吗？删除后仍可在「助手动作」里撤销。"
        )
    }

    /// 通话模式不带联网搜索，只保留本地/实时数据工具
    func testCallModeDoesNotAdvertiseWebSearch() {
        let names = AssistantToolbox.callSpecs.compactMap { spec in
            (spec["function"] as? [String: Any])?["name"] as? String
        }

        XCTAssertFalse(names.contains("web_search"))
        XCTAssertFalse(names.contains("fetch_url"))
        XCTAssertTrue(names.contains("get_weather"))
        XCTAssertEqual(names.count, AssistantToolbox.all.count - 2)
    }

    /// 设闹钟属于新增类：直接排，不再先问
    func testAlarmIsDirectWrite() {
        let tool = AssistantToolbox.tool(named: "set_alarm")
        XCTAssertNotNil(tool)
        XCTAssertEqual(tool?.resolvedAccess(for: ["time": "2026-11-30 07:00"]), .write)
        XCTAssertNil(tool?.confirmationText(for: ["time": "2026-11-30 07:00"]))
    }

    /// 取消闹钟是删除类
    func testCancelAlarmsIsDestructive() {
        let tool = AssistantToolbox.tool(named: "manage_alarms")
        XCTAssertEqual(tool?.resolvedAccess(for: ["action": "cancel"]), .destructive)
        XCTAssertEqual(tool?.resolvedAccess(for: ["action": "list"]), .read)
        XCTAssertEqual(
            tool?.confirmationText(for: ["action": "cancel"]),
            "要取消所有还没响的闹钟吗？"
        )
    }

    /// 创建定时任务直接执行；删除要确认
    func testScheduledTaskPolicy() {
        let create = AssistantToolbox.tool(named: "schedule_task")
        XCTAssertNil(create?.confirmationText(for: ["prompt": "推荐今天的 AI 新闻", "schedule": "每天 08:00"]))

        let manage = AssistantToolbox.tool(named: "manage_scheduled_tasks")
        XCTAssertEqual(manage?.resolvedAccess(for: ["action": "delete", "query": "复盘"]), .destructive)
        XCTAssertEqual(manage?.resolvedAccess(for: ["action": "list"]), .read)
    }

    func testUnknownToolIsNotRegistered() {
        XCTAssertNil(AssistantToolbox.tool(named: "open_settings"))
    }

    /// 改期属于新增/修改类，直接执行
    func testReschedulingATodoIsDirectWrite() {
        let tool = AssistantToolbox.tool(named: "update_todo")

        XCTAssertEqual(tool?.resolvedAccess(for: ["action": "reschedule", "query": "买牛奶"]), .write)
        XCTAssertNil(tool?.confirmationText(for: ["action": "reschedule", "query": "买牛奶", "due": "明天"]))
    }

    /// 日程提案是只读工具：只生成卡片，不自己写库
    func testPlanDayIsReadOnly() {
        let tool = AssistantToolbox.tool(named: "plan_day")
        XCTAssertEqual(tool?.access, .read)
        XCTAssertNil(tool?.confirmationText(for: ["items": []]))
    }

    func testErrorJSONKeepsToolAndMessage() throws {
        let text = ToolRunner.errorJSON(tool: "get_weather", message: "这次查得太久，先停一下")
        let data = try XCTUnwrap(text.data(using: .utf8))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(payload["tool"] as? String, "get_weather")
        XCTAssertEqual(payload["error"] as? String, "这次查得太久，先停一下")
    }

    /// 每个工具都要有能进请求的描述，否则模型看不到它
    func testEveryToolHasSpec() {
        for tool in AssistantToolbox.all {
            let function = tool.spec["function"] as? [String: Any]
            XCTAssertEqual(function?["name"] as? String, tool.name, "\(tool.name) 的描述对不上")
            XCTAssertNotNil(function?["description"] as? String)
        }
    }

    /// 足迹 › 状态只讲零配置的本机数据，不再提外部 App / 快捷指令
    func testActivityStatusCopyIsZeroConfigOnly() {
        let spec = AssistantToolbox.specs.first { spec in
            (spec["function"] as? [String: Any])?["name"] as? String == "get_activity_status"
        }
        let description = (spec?["function"] as? [String: Any])?["description"] as? String ?? ""

        XCTAssertFalse(description.contains("快捷指令"))
        XCTAssertFalse(description.contains("外部 App"))
        XCTAssertTrue(description.contains("本机"))
        XCTAssertTrue(description.contains("使用分布"))
    }
}