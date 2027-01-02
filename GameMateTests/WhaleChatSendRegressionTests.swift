import XCTest
@testable import GameMate

/// 真机反馈回归：在「鲸」页输入文字发送后，对话区变空白，刚发的消息和回复都不显示。
///
/// 锁住两条契约：
/// 1) 发送管线：用户消息先写进 `model.messages` 与当前会话，回复完成后助手消息也写进来；
///    `ChatStreamRowBuilder` 在思考 / 流式 / 定稿各阶段都把这些消息映射成可见行，
///    不丢消息、不出现重复行 id。
/// 2) 视图契约：消息列表保持惰性 `LazyVStack`（非惰性 `VStack` 在长对话里会让整页重算卡死），
///    贴底滚动延后到新行测高 / 键盘收起之后（同步 `scrollTo` 会把视口滚出内容之外只剩背景）。
@MainActor
final class WhaleChatSendRegressionTests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func codeOnly(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }

    private func slice(_ text: String, from start: String, to end: String) throws -> String {
        let startRange = try XCTUnwrap(text.range(of: start), "缺少起点标记 \(start)")
        let endRange = try XCTUnwrap(
            text.range(of: end, range: startRange.upperBound..<text.endIndex),
            "缺少终点标记 \(end)"
        )
        return String(text[startRange.lowerBound..<endRange.lowerBound])
    }

    /// 临时目录 + 临时会话存储隔离；同时还原全局 Key / 提供商 / 当前会话键
    private func makeIsolatedModel() -> (model: AssistantViewModel, store: ConversationStore) {
        let defaults = UserDefaults.standard
        let previousCurrent = defaults.string(forKey: "gm.conversations.currentID")
        let previousProvider = defaults.string(forKey: AIProviderKeys.provider)
        addTeardownBlock {
            AIChatConfig.inject("", for: .deepseek)
            if let previousProvider {
                defaults.set(previousProvider, forKey: AIProviderKeys.provider)
            } else {
                defaults.removeObject(forKey: AIProviderKeys.provider)
            }
            if let previousCurrent {
                defaults.set(previousCurrent, forKey: "gm.conversations.currentID")
            } else {
                defaults.removeObject(forKey: "gm.conversations.currentID")
            }
        }

        defaults.set(AIProvider.deepseek.rawValue, forKey: AIProviderKeys.provider)
        AIChatConfig.inject("test-key", for: .deepseek)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("whale-chat-send-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }

        let store = ConversationStore(root: root)
        return (AssistantViewModel(conversations: store), store)
    }

    func testSendKeepsUserMessageAndReplyInModelStoreAndRows() async throws {
        let (model, store) = makeIsolatedModel()
        let sentText = "你好"
        let replyText = "你好，我在。"
        let pendingID = UUID()
        let baseCount = model.messages.count
        XCTAssertEqual(baseCount, 0, "新会话在发送前应为空")
        var sawUserRowDuringThinking = false

        model.streamReply = { [weak model] request in
            guard let model else {
                XCTFail("模型已释放")
                throw DeepSeekError.missingKey
            }
            // 发送中：用户刚发的话已经写进消息列表，并出现在渲染行里
            XCTAssertEqual(model.messages.map(\.text), [sentText])
            XCTAssertTrue(model.isThinking)

            let thinkingRows = ChatStreamRowBuilder.rows(
                messages: model.messages,
                isThinking: model.isThinking,
                streamingText: model.streamingText,
                pendingAssistantID: pendingID,
                pendingAssistantBaseCount: baseCount,
                pendingAssistantDate: Date(),
                regeneratingMessageID: nil,
                continuingMessageID: nil,
                isDemo: false
            )
            XCTAssertEqual(thinkingRows.map(\.message.text), [sentText, ""])
            XCTAssertEqual(thinkingRows.last?.id, pendingID)
            XCTAssertEqual(Set(thinkingRows.map(\.id)).count, thinkingRows.count)
            sawUserRowDuringThinking = thinkingRows.contains {
                $0.message.role == .user && $0.message.text == sentText
            }

            request.onDelta("你好，")
            // 流式阶段：用户行原样保留，草稿挂在同一条占位行上
            let streamingRows = ChatStreamRowBuilder.rows(
                messages: model.messages,
                isThinking: true,
                streamingText: "你好，",
                pendingAssistantID: pendingID,
                pendingAssistantBaseCount: baseCount,
                pendingAssistantDate: Date(),
                regeneratingMessageID: nil,
                continuingMessageID: nil,
                isDemo: false
            )
            XCTAssertEqual(streamingRows.first?.message.text ?? "", sentText)
            XCTAssertEqual(streamingRows.last?.id, pendingID)
            XCTAssertEqual(streamingRows.last?.streamingText ?? "", "你好，")
            XCTAssertEqual(Set(streamingRows.map(\.id)).count, streamingRows.count)

            return DeepSeekReply(text: replyText, toolCalls: [])
        }

        let result = await model.send(
            sentText,
            settings: SettingsStore(),
            todos: TodoStore(),
            diary: DiaryStore(),
            speakReply: false,
            speaker: SpeechSpeaker()
        )

        XCTAssertEqual(result ?? "", replyText)
        XCTAssertTrue(sawUserRowDuringThinking, "发送过程中用户刚发的消息必须出现在渲染行里")
        XCTAssertFalse(model.isThinking)

        // 内存消息列表（视图的数据源）
        XCTAssertEqual(model.messages.map(\.text), [sentText, replyText])
        XCTAssertEqual(model.messages.map { $0.role.rawValue }, ["user", "assistant"])

        // 会话存储（写入源）和内存列表一致
        let conversationID = try XCTUnwrap(model.activeConversationID)
        XCTAssertEqual(store.messages(for: conversationID).map(\.text), [sentText, replyText])
        XCTAssertEqual(store.metas.first?.preview ?? "", replyText)

        // 定稿后的渲染行同时包含刚发的消息和回复，id 不重复
        let finalRows = ChatStreamRowBuilder.rows(
            messages: model.messages,
            isThinking: model.isThinking,
            streamingText: model.streamingText,
            pendingAssistantID: pendingID,
            pendingAssistantBaseCount: baseCount,
            pendingAssistantDate: Date(),
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(finalRows.map(\.message.text), [sentText, replyText])
        XCTAssertEqual(finalRows.map { $0.message.role.rawValue }, ["user", "assistant"])
        XCTAssertEqual(Set(finalRows.map(\.id)).count, finalRows.count)
        XCTAssertTrue(finalRows.allSatisfy { !$0.isStreaming })
    }

    /// 视图契约：消息列表保持惰性 LazyVStack，贴底滚动延后到布局落定之后
    func testTranscriptStaysLazyAndDefersScrollToBottom() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")

        XCTAssertTrue(
            assistant.contains("LazyVStack(spacing: Space.s) {"),
            "鲸页消息列表必须用 LazyVStack：非惰性 VStack 在长对话里每个字触发的整页重算会让真机卡死"
        )
        let raw = try String(
            contentsOf: repoRoot().appendingPathComponent("GameMate/Views/AssistantView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(raw.contains("会话消息用非惰性 VStack"), "不能改回非惰性 VStack")

        let jump = try slice(
            assistant,
            from: "private func jumpToBottom(_ proxy: ScrollViewProxy)",
            to: "private func timeText"
        )
        XCTAssertTrue(jump.contains("bottomScrollTask?.cancel()"), "连续贴底请求应合并")
        XCTAssertTrue(jump.contains("Task { @MainActor in"), "贴底必须等新行 / 键盘布局落定后再滚")
        XCTAssertTrue(jump.contains("proxy.scrollTo(\"bottom\", anchor: .bottom)"))
        XCTAssertTrue(jump.contains("Task.isCancelled"), "被后续贴底合并的旧任务不应再滚")
        XCTAssertTrue(jump.contains("300_000_000"), "键盘收起动画结束后再补一次贴底兜底")

        let streaming = try slice(
            assistant,
            from: ".onChange(of: model.streamingText)",
            to: ".onChange(of: model.activeConversationID)"
        )
        XCTAssertTrue(streaming.contains("jumpToBottom(proxy)"))
        XCTAssertFalse(streaming.contains("proxy.scrollTo("), "流式更新也要走延后贴底，不能同步 scrollTo")
    }
}
