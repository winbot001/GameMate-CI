import XCTest
@testable import GameMate

/// 鲸智能模块 2.0：话题记忆召回、长对话前情提要、实时语音动态上下文、
/// 人味状态文案、语音意图路由、6 轮工具上限与「卡片不复读」宪法。
@MainActor
final class BrainIntelligenceTests: XCTestCase {

    // MARK: - 三层记忆按话题召回

    func testRelevantFactsRanksPinnedAndQueryMatches() {
        let now = Date()
        let pinned = AssistantMemoryFact(text: "用户常驻上海", kind: .preference, layer: .longTerm, pinned: true)
        let study = AssistantMemoryFact(
            text: "最近在准备考研", kind: .event, createdAt: now, layer: .recentFocus
        )
        let swift = AssistantMemoryFact(text: "喜欢用 SwiftUI 写 App", kind: .preference, layer: .longTerm)
        let facts = [swift, study, pinned]

        let weather = AssistantMemory.rank(facts: facts, query: "帮我查查上海周末天气", limit: 3, now: now)
        XCTAssertEqual(weather.first?.text, "用户常驻上海")

        let coding = AssistantMemory.rank(facts: facts, query: "SwiftUI 怎么学比较快", limit: 3, now: now)
        XCTAssertEqual(coding.first?.text, "用户常驻上海") // 置顶永远先带上
        XCTAssertLessThan(
            coding.firstIndex { $0.text.contains("SwiftUI") } ?? Int.max,
            coding.firstIndex { $0.text.contains("考研") } ?? Int.max
        )
    }

    func testRelevantFactsRespectsLimitAndExpiry() {
        let expired = AssistantMemoryFact(
            text: "过期的事",
            kind: .event,
            createdAt: Date().addingTimeInterval(-30 * 24 * 3600),
            layer: .recentFocus,
            expiresAt: Date().addingTimeInterval(-24 * 3600)
        )
        let facts = [
            AssistantMemoryFact(text: "喜欢喝美式", layer: .longTerm),
            AssistantMemoryFact(text: "最近在跑步", layer: .recentFocus),
            expired
        ]
        let ranked = AssistantMemory.rank(facts: facts, query: "今天喝什么", limit: 1)
        XCTAssertEqual(ranked.count, 1)
        XCTAssertFalse(ranked.contains { $0.text == "过期的事" })
    }

    func testTokenizationDropsStopwordsAndKeepsKeywords() {
        let tokens = AssistantMemory.tokens(from: "帮我查一下 SwiftUI 的学习路线")
        XCTAssertTrue(tokens.contains("swiftui"))
        XCTAssertTrue(tokens.contains("学习"))
        XCTAssertFalse(tokens.contains("帮我"))
        XCTAssertFalse(tokens.contains("一下"))
        XCTAssertTrue(tokens.allSatisfy { $0.count >= 2 })
    }

    // MARK: - 长对话防失忆

    func testConversationRecapCompressesOlderTurnsAndSkipsToolResults() {
        let history: [[String: Any]] = [
            ["role": "user", "content": "我想学 SwiftUI"],
            ["role": "assistant", "content": "先做个小项目，别啃文档"],
            ["role": "tool", "tool_call_id": "call_1", "content": "{\"huge\":\"tool data\"}"],
            ["role": "user", "content": "那推荐个练手项目"],
            ["role": "assistant", "content": NSNull()]
        ]
        let recap = ConversationRecap.make(from: history)
        XCTAssertNotNil(recap)
        XCTAssertTrue(recap?.contains("我想学 SwiftUI") ?? false)
        XCTAssertTrue(recap?.contains("先做个小项目") ?? false)
        XCTAssertFalse(recap?.contains("tool data") ?? true)
        XCTAssertEqual(ConversationRecap.recentWindow, 20)
    }

    func testConversationRecapIsNilWhenNothingUsable() {
        XCTAssertNil(ConversationRecap.make(from: []))
        XCTAssertNil(ConversationRecap.make(from: [["role": "tool", "content": "{}"]]))
    }

    // MARK: - 实时语音动态上下文

    func testVoiceLiveContextInjectsEverything() {
        let context = VoiceLiveContext.build(
            liveSnapshot: "此刻：晚上 21:00\n待办：今天到期 2 件\n活动：今日 3200 步",
            memory: "【长期偏好】\n- 常驻上海",
            recentTopics: ["SwiftUI 项目推荐", "今晚吃什么"]
        )
        for needle in ["21:00", "今天到期 2 件", "3200 步", "常驻上海", "SwiftUI 项目推荐", "今晚吃什么"] {
            XCTAssertTrue(context.contains(needle), "动态上下文缺少：\(needle)")
        }
        XCTAssertFalse(context.contains("性格"), "语音上下文不再注入性格")
        XCTAssertTrue(context.contains("不要逐条念"))
    }

    func testVoiceLiveContextEmptyStaysEmpty() {
        XCTAssertEqual(
            VoiceLiveContext.build(liveSnapshot: " ", memory: "", recentTopics: []),
            ""
        )
    }

    // MARK: - 人味状态文案

    func testStatusCopyIsHumanAndNeverExposesToolNames() {
        XCTAssertEqual(AssistantStatusCopy.thinking(for: "fetch_url"), "去翻一下它的主页和说明…")
        XCTAssertTrue(AssistantStatusCopy.thinking(for: "web_search").contains("联网"))
        XCTAssertEqual(AssistantStatusCopy.label(for: "web_search"), "联网核实")
        for tool in ["get_weather", "fetch_url", "plan_day", "get_activity_status", "unknown_tool"] {
            let copy = AssistantStatusCopy.thinking(for: tool)
            XCTAssertFalse(copy.contains(tool), "状态文案不该出现工具名：\(copy)")
            XCTAssertFalse(copy.contains("正在调用"))
            XCTAssertFalse(copy.hasSuffix("."))
        }
    }

    // MARK: - 语音意图路由

    func testVoiceRouterRoutesFactAndProjectQuestions() {
        for text in [
            "帮我查一下最新的开源项目",
            "GitHub 上有什么值得看的",
            "今天走了多少步",
            "现在适合出门吗",
            "帮我分析一下这个仓库",
            "股价现在怎么样？"
        ] {
            XCTAssertTrue(VoiceCommandRouter.shouldRoute(text), "应交给工具链：\(text)")
        }
    }

    func testVoiceRouterLeavesSmallTalkAlone() {
        for text in ["讲个笑话", "你好", "我喜欢你", "陪我聊会儿天"] {
            XCTAssertFalse(VoiceCommandRouter.shouldRoute(text), "不该触发工具链：\(text)")
        }
    }

    // MARK: - 6 轮工具 / 宪法 / 思考链过滤

    func testTextChatAllowsSixToolRounds() {
        XCTAssertEqual(AssistantViewModel.maxToolRounds(voiceCall: false), 6)
        XCTAssertEqual(AssistantViewModel.maxToolRounds(voiceCall: true), 3)
    }

    func testSystemPromptIsMinimalAndHasNoPersonaRules() {
        let model = AssistantViewModel()
        let text = model.systemPrompt(callMode: false)
        XCTAssertTrue(text.contains("你是「鲸」"))
        // 工具与事实规则必须留着
        XCTAssertTrue(text.contains("web_search"))
        XCTAssertTrue(text.contains("get_stock"))
        // 性格 / 长度 / 句式 / 话术模板一律不注入
        for banned in ["宪法", "性格", "微信", "2–4 句", "一两句", "不要列清单", "不完美", "先接人", "最多 2 句", "说话方式"] {
            XCTAssertFalse(text.contains(banned), "系统提示里不该再出现「\(banned)」这类降智约束")
        }
    }

    func testReasoningContentIsFilteredFromReply() {
        var accumulator = AISSEAccumulator()
        accumulator.consume(
            line: #"data: {"choices":[{"delta":{"reasoning_content":"内部思考：先列三个方案，不能给用户看"}}]}"#
        )
        let visible = accumulator.consume(
            line: #"data: {"choices":[{"delta":{"content":"说白了，先做最小可用版本。"}}]}"#
        )
        XCTAssertEqual(visible, "说白了，先做最小可用版本。")
        XCTAssertEqual(accumulator.text, "说白了，先做最小可用版本。")
        XCTAssertFalse(accumulator.text.contains("内部思考"))
    }
}