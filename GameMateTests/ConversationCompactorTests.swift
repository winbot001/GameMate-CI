import XCTest
@testable import GameMate

/// 板块二：长对话自动结构化压缩（阈值、保留最近 8 条、旧会话兼容、摘要拼装）。
final class ConversationCompactorTests: XCTestCase {

    // MARK: - 造数据

    private func messages(_ count: Int, textLength: Int = 12) -> [ChatMessage] {
        (0..<count).map { index in
            let body = String(repeating: "字", count: textLength) + "-\(index)"
            return ChatMessage(
                role: index.isMultiple(of: 2) ? .user : .assistant,
                parts: [.text(body)]
            )
        }
    }

    // MARK: - 阈值

    func testShortConversationNeverCompacts() {
        XCTAssertFalse(ConversationCompactor.shouldCompact([]))
        XCTAssertFalse(ConversationCompactor.shouldCompact(messages(5)))
        XCTAssertNil(ConversationCompactor.plan(for: messages(5)))
    }

    func testMessageCountThresholdTriggers() {
        XCTAssertFalse(ConversationCompactor.shouldCompact(messages(ConversationCompactor.messageThreshold - 1)))
        XCTAssertTrue(ConversationCompactor.shouldCompact(messages(ConversationCompactor.messageThreshold)))
    }

    func testCharacterThresholdTriggersEvenWithFewMessages() {
        let long = messages(4, textLength: 5_000)
        XCTAssertTrue(ConversationCompactor.shouldCompact(long))
    }

    func testCharacterCountSumsText() {
        // 每条 = 10 个「字」+ "-0"/"-1"/"-2" 两字符 = 12
        XCTAssertEqual(ConversationCompactor.characterCount(messages(3, textLength: 10)), 36)
    }

    // MARK: - 计划

    func testPlanKeepsExactlyTheRecentEight() throws {
        let all = messages(20)
        let plan = try XCTUnwrap(ConversationCompactor.plan(for: all))

        XCTAssertEqual(plan.retained.count, ConversationCompactor.retainRecentCount)
        XCTAssertEqual(plan.compacted.count, 20 - ConversationCompactor.retainRecentCount)
        XCTAssertEqual(plan.retained.map(\.id), Array(all.suffix(8)).map(\.id))
        XCTAssertEqual(plan.throughMessageID, all[20 - 8 - 1].id)
    }

    func testPlanOnlyCompactsUncompactedTail() throws {
        let all = messages(30)
        let through = all[9].id
        let plan = try XCTUnwrap(ConversationCompactor.plan(for: all, alreadyCompactedThrough: through))

        XCTAssertEqual(plan.compacted.first?.id, all[10].id)
        XCTAssertEqual(plan.retained.count, ConversationCompactor.retainRecentCount)
        XCTAssertEqual(plan.throughMessageID, all[30 - 8 - 1].id)
    }

    func testPlanIsNilWhenNothingLeftAfterThrough() {
        let all = messages(20)
        XCTAssertNil(ConversationCompactor.plan(for: all, alreadyCompactedThrough: all.last?.id))
    }

    func testPlanIsNilWhenTailIsTooShortToCompress() {
        let all = messages(20)
        // 压缩到倒数第 8 条之后：只剩 7 条，不够「保留 8 条 + 至少压 1 条」
        XCTAssertNil(ConversationCompactor.plan(for: all, alreadyCompactedThrough: all[11].id))
    }

    func testFallbackWindowKeepsTheTail() {
        let all = messages(20)
        let window = ConversationCompactor.fallbackWindow(all)

        XCTAssertEqual(window.count, ConversationCompactor.retainRecentCount)
        XCTAssertEqual(window.last?.id, all.last?.id)
    }

    // MARK: - 请求与结果

    func testRequestMessagesAreMinimalSystemPlusUser() throws {
        let plan = try XCTUnwrap(ConversationCompactor.plan(for: messages(20)))
        let request = ConversationCompactor.requestMessages(for: plan)

        XCTAssertEqual(request.count, 2)
        XCTAssertEqual(request[0]["role"] as? String, "system")
        XCTAssertEqual(request[1]["role"] as? String, "user")
        let user = try XCTUnwrap(request[1]["content"] as? String)
        XCTAssertTrue(user.contains("关键结论"))
        XCTAssertTrue(user.contains("未完事项"))
    }

    func testTranscriptKeepsEveryMessageAndLabels() {
        let list = messages(4)
        let transcript = ConversationCompactor.transcript(of: list)

        XCTAssertTrue(transcript.contains("用户："))
        XCTAssertTrue(transcript.contains("鲸："))
    }

    func testTranscriptBudgetKeepsTheNewestPart() {
        let all = messages(6, textLength: 100)
        let transcript = ConversationCompactor.transcript(of: all, budget: 120)

        XCTAssertTrue(transcript.hasPrefix("（更早的内容已省略）"))
        XCTAssertTrue(transcript.contains("5"))
    }

    func testSummaryStripsCodeFence() {
        let raw = "```\n1. 关键结论：做完了\n```"
        XCTAssertEqual(ConversationCompactor.summary(fromReply: raw), "1. 关键结论：做完了")
    }

    func testSummaryIsNilForBlank() {
        XCTAssertNil(ConversationCompactor.summary(fromReply: nil))
        XCTAssertNil(ConversationCompactor.summary(fromReply: "   \n "))
        XCTAssertNil(ConversationCompactor.summary(fromReply: "```\n```"))
    }

    func testSummaryIsClamped() throws {
        let raw = String(repeating: "字", count: ConversationCompactor.summaryCharacterBudget + 100)
        let summary = try XCTUnwrap(ConversationCompactor.summary(fromReply: raw))

        XCTAssertEqual(summary.count, ConversationCompactor.summaryCharacterBudget + 1)
    }

    func testPromptFragmentMentionsCount() {
        let fragment = ConversationCompactor.promptFragment(summary: "要点：A 已决定", compactedCount: 12)
        XCTAssertTrue(fragment.contains("12"))
        XCTAssertTrue(fragment.contains("要点：A 已决定"))
    }

    // MARK: - 回归：二次压缩不丢早期前情 / 请求窗口不重复

    /// 40 条消息连续压两次：第二次请求必须带上旧摘要（含第 1 条的关键结论），
    /// 并且只压 `through` 之后的新消息。
    func testSecondCompactionMergesPreviousSummaryAndKeepsFirstConclusion() throws {
        let all = (0..<40).map { index in
            ChatMessage(
                role: index.isMultiple(of: 2) ? .user : .assistant,
                parts: [.text("MSG\(index) 内容")]
            )
        }

        let firstPlan = try XCTUnwrap(ConversationCompactor.plan(for: Array(all[0..<20])))
        let firstSummary = "关键结论：MSG0 决定采用方案 A"

        let secondPlan = try XCTUnwrap(
            ConversationCompactor.plan(for: all, alreadyCompactedThrough: firstPlan.throughMessageID)
        )
        let request = ConversationCompactor.requestMessages(for: secondPlan, previousSummary: firstSummary)
        let user = try XCTUnwrap(request[1]["content"] as? String)

        XCTAssertTrue(user.contains(firstSummary), "第二次压缩必须把旧摘要送回模型合并")
        XCTAssertTrue(user.contains("MSG12"), "新对话也应一起压缩")
        XCTAssertFalse(user.contains("MSG0 内容"), "已压缩的原文不应重复送进压缩请求")
        XCTAssertEqual(secondPlan.compacted.first?.id, all[12].id)
    }

    /// 请求窗口按「已压缩消息条数」跳过前缀；工具调用 / 工具结果不占消息名额。
    func testRequestWindowSkipsCompactedMessagesAndIgnoresToolEntries() throws {
        let all = messages(40)

        var history: [[String: Any]] = [
            ["role": "user", "content": all[0].text],
            ["role": "assistant", "tool_calls": [["id": "call_1"]]],
            ["role": "tool", "content": "{}"],
            ["role": "assistant", "content": all[1].text]
        ]
        history += all[2...].map { message -> [String: Any] in
            ["role": message.role.rawValue, "content": message.text]
        }

        // 前 32 条（all[0...31]）已进摘要
        let start = try XCTUnwrap(
            ConversationCompactor.requestWindowStart(in: history, afterCompacting: 32)
        )
        let window = Array(history[start...])

        XCTAssertEqual(window.first?["content"] as? String, all[32].text)
        XCTAssertFalse(window.contains { ($0["content"] as? String) == all[0].text })
        XCTAssertNil(ConversationCompactor.requestWindowStart(in: [], afterCompacting: 1))
    }
}

/// 长对话压缩字段的落盘与旧会话兼容。
final class ConversationCompactionStoreTests: XCTestCase {

    private func tempRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @MainActor
    func testSetReadResetCompaction() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ConversationStore(root: root)
        let id = store.newConversation()

        XCTAssertNil(store.compaction(for: id))

        let through = UUID()
        store.saveCompaction("关键结论：已定方案 A", through: through, messageCount: 10, for: id)

        let saved = try XCTUnwrap(store.compaction(for: id))
        XCTAssertEqual(saved.summary, "关键结论：已定方案 A")
        XCTAssertEqual(saved.through, through)
        XCTAssertEqual(saved.messageCount, 10)

        store.resetCompaction(for: id)
        XCTAssertNil(store.compaction(for: id))
    }

    @MainActor
    func testCompactionSurvivesReload() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = ConversationStore(root: root)
        let id = first.newConversation()
        first.saveCompaction("前情摘要正文", through: nil, messageCount: 9, for: id)

        let second = ConversationStore(root: root)
        let restored = try XCTUnwrap(second.compaction(for: id))
        XCTAssertEqual(restored.summary, "前情摘要正文")
        XCTAssertEqual(restored.messageCount, 9)
    }

    func testLegacyMetaJSONWithoutCompactionFieldsDecodes() throws {
        let legacy = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF",
          "title":"老会话","preview":"一句话",
          "createdAt":760000000,"updatedAt":760000000}]
        """
        let list = try JSONDecoder().decode([ConversationMeta].self, from: Data(legacy.utf8))

        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].title, "老会话")
        XCTAssertNil(list[0].compactedSummary)
        XCTAssertNil(list[0].compactedThroughMessageId)
        XCTAssertEqual(list[0].compactedMessageCount, 0)
        XCTAssertFalse(list[0].hasCompaction)
    }

    func testMetaRoundTripsCompactionFields() throws {
        let meta = ConversationMeta(
            id: UUID(),
            title: "新会话",
            preview: "预览",
            createdAt: Date(timeIntervalSince1970: 760_000_000),
            updatedAt: Date(timeIntervalSince1970: 760_000_100),
            compactedSummary: "摘要",
            compactedThroughMessageId: UUID(),
            compactedMessageCount: 15
        )
        let data = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(ConversationMeta.self, from: data)

        XCTAssertEqual(decoded.compactedSummary, "摘要")
        XCTAssertEqual(decoded.compactedThroughMessageId, meta.compactedThroughMessageId)
        XCTAssertEqual(decoded.compactedMessageCount, 15)
        XCTAssertTrue(decoded.hasCompaction)
    }

    func testMetaDropsThroughWhenSummaryIsBlank() throws {
        let json = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF",
         "title":"t","preview":"p",
         "createdAt":760000000,"updatedAt":760000000,
         "compactedSummary":"   ",
         "compactedThroughMessageId":"11111111-1111-1111-1111-111111111111",
         "compactedMessageCount":7}
        """
        let meta = try JSONDecoder().decode(ConversationMeta.self, from: Data(json.utf8))

        XCTAssertNil(meta.compactedSummary)
        XCTAssertNil(meta.compactedThroughMessageId)
        XCTAssertEqual(meta.compactedMessageCount, 0)
    }

    func testChatMessageModelLabelIsBackwardCompatible() throws {
        // 老消息没有 modelLabel 键
        let legacy = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"assistant",
         "parts":[{"type":"text","text":"旧回答"}],"date":760000000}
        """
        let old = try JSONDecoder().decode(ChatMessage.self, from: Data(legacy.utf8))
        XCTAssertNil(old.modelLabel)

        let withLabel = ChatMessage(role: .assistant, parts: [.text("新回答")], modelLabel: "GLM-4-Flash")
        let data = try JSONEncoder().encode(withLabel)
        let restored = try JSONDecoder().decode(ChatMessage.self, from: data)
        XCTAssertEqual(restored.modelLabel, "GLM-4-Flash")
    }

    func testReplacingTextKeepsModelLabelUnlessOverridden() {
        let original = ChatMessage(role: .assistant, parts: [.text("旧正文")], modelLabel: "DeepSeek")

        XCTAssertEqual(original.replacingText("新正文", isInterrupted: false).modelLabel, "DeepSeek")
        XCTAssertEqual(
            original.replacingText("新正文", isInterrupted: false, modelLabel: "GLM-4-Flash").modelLabel,
            "GLM-4-Flash"
        )
    }
}