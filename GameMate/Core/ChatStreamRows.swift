import Foundation

/// 对话列表的一条渲染行：既有消息直接用 `message.id`；正在流式生成的鲸回复用稳定
/// `pendingAssistantID`，定稿落库后仍映射回同一个 id，保证流式与完成是同一个气泡、同一行。
struct ChatRenderedRow: Identifiable {
    let id: UUID
    let message: ChatMessage
    let isStreaming: Bool
    let streamingText: String
}

/// 把「消息列表 + 当前生成状态」映射成渲染行的纯函数，正常发送 / 换模型重答 / 断流继续 / 截图演示共用。
enum ChatStreamRowBuilder {
    static func rows(
        messages: [ChatMessage],
        isThinking: Bool,
        streamingText: String,
        pendingAssistantID: UUID?,
        pendingAssistantBaseCount: Int?,
        pendingAssistantDate: Date,
        regeneratingMessageID: UUID?,
        continuingMessageID: UUID?,
        isDemo: Bool
    ) -> [ChatRenderedRow] {
        let streamingActive = !isDemo && (isThinking || !streamingText.isEmpty)
        let pendingIndex = pendingAssistantBaseCount.map { $0 + 1 }
        var rows: [ChatRenderedRow] = []
        rows.reserveCapacity(messages.count + 1)

        for (index, message) in messages.enumerated() {
            var rowID = message.id
            if let pendingAssistantID, index == pendingIndex {
                rowID = pendingAssistantID
            }
            let isStreaming = streamingActive && (
                message.id == regeneratingMessageID
                    || message.id == continuingMessageID
            )
            rows.append(ChatRenderedRow(
                id: rowID,
                message: message,
                isStreaming: isStreaming,
                streamingText: isStreaming ? streamingText : ""
            ))
        }

        // 正常发送时，最终助手消息落库前先在同一条左侧气泡里原地显示思考 / 流式文字。
        // 发送开始时 messages.count == base（上一条可能是 assistant）；用户消息落库后
        // count == base + 1 且最后一条是 user；助手定稿落库后 count == base + 2
        // （或 count == base + 1 且最后一条是 assistant），此时不再补占位行。
        if streamingActive, let pendingAssistantID {
            let assistantNotAppended: Bool
            if let base = pendingAssistantBaseCount {
                let beforeUserAppended = messages.count <= base
                let afterUserAppended = messages.count == base + 1 && messages.last?.role == .user
                assistantNotAppended = beforeUserAppended || afterUserAppended
            } else {
                assistantNotAppended = false
            }
            if assistantNotAppended {
                let placeholder = ChatMessage(role: .assistant, text: "", date: pendingAssistantDate)
                rows.append(ChatRenderedRow(
                    id: pendingAssistantID,
                    message: placeholder,
                    isStreaming: true,
                    streamingText: streamingText
                ))
            }
        }
        return rows
    }
}
