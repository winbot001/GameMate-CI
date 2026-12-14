import Foundation

/// 长对话防失忆：把早期轮次压成一份结构化的「前情摘要」，落盘在会话对象上。
///
/// 触发阈值：消息 ≥ 18 条，或估算字符数 > 16,000 字。
/// 压缩策略：**最近 8 条原样保留**，更早的才进摘要（含工具轮次一并进行文字化）。
/// 任何一步失败都静默退回「按窗口截取」，绝不阻塞聊天。
enum ConversationCompactor {
    /// 最近 8 条原样不动
    static let retainRecentCount = 8
    /// 消息条数阈值
    static let messageThreshold = 18
    /// 估算字符数阈值
    static let characterThreshold = 16_000
    /// 落盘摘要的长度上限
    static let summaryCharacterBudget = 2_400
    /// 送给模型压缩时的原文预算：超了只保留更近的部分
    static let transcriptBudget = 12_000

    /// 一次压缩的产物
    struct Plan: Equatable {
        /// 被压进摘要的早期消息
        let compacted: [ChatMessage]
        /// 保持原样的最近消息
        let retained: [ChatMessage]
        /// 压缩到了哪一条（下次从这里之后继续）
        let throughMessageID: UUID

        /// `ChatMessage` 未实现 `Equatable`，按消息 id 比较即可判断两份计划是否一致。
        static func == (lhs: Plan, rhs: Plan) -> Bool {
            lhs.throughMessageID == rhs.throughMessageID
                && lhs.compacted.map(\.id) == rhs.compacted.map(\.id)
                && lhs.retained.map(\.id) == rhs.retained.map(\.id)
        }
    }

    // MARK: - 触发判断

    /// 估算字符数：正文 + 附件摘要 + 卡片标题，够用来判断「这轮对话已经很长了」
    static func characterCount(_ messages: [ChatMessage]) -> Int {
        messages.reduce(0) { total, message in
            var size = message.text.count
            for attachment in message.attachmentList {
                size += attachment.fileName.count
                size += attachment.summaryLabel.count
            }
            for card in message.cards {
                if case .todo(let todo) = card { size += todo.title.count }
            }
            return total + size
        }
    }

    /// 条数或字符数任一超阈值就算「该压了」
    static func shouldCompact(_ messages: [ChatMessage]) -> Bool {
        guard !messages.isEmpty else { return false }
        return messages.count >= messageThreshold || characterCount(messages) >= characterThreshold
    }

    // MARK: - 压缩计划

    /// 算出「这次压哪几条、留哪几条」。
    ///
    /// - `alreadyCompactedThrough`：上一次压缩到的那条消息 id，之后的部分才需要再压；
    /// - 未压缩部分不足 9 条（保留 8 + 至少 1 条可压）时返回 nil，不做无意义的网络请求。
    static func plan(for messages: [ChatMessage], alreadyCompactedThrough: UUID? = nil) -> Plan? {
        guard messages.count > retainRecentCount else { return nil }

        let start: Int
        if let alreadyCompactedThrough,
           let index = messages.firstIndex(where: { $0.id == alreadyCompactedThrough }) {
            start = index + 1
        } else {
            start = 0
        }
        guard start < messages.count else { return nil }

        let candidates = Array(messages[start...])
        guard candidates.count > retainRecentCount else { return nil }
        guard shouldCompact(candidates) else { return nil }

        let compactCount = candidates.count - retainRecentCount
        let compacted = Array(candidates.prefix(compactCount))
        let retained = Array(candidates.suffix(retainRecentCount))
        guard let last = compacted.last else { return nil }

        return Plan(compacted: compacted, retained: retained, throughMessageID: last.id)
    }

    /// 压缩失败时的退路：只按窗口截取，宁可少一点上下文也不能卡住聊天
    static func fallbackWindow(_ messages: [ChatMessage], limit: Int = retainRecentCount) -> [ChatMessage] {
        guard limit > 0 else { return messages }
        return Array(messages.suffix(limit))
    }

    // MARK: - 请求与结果

    /// 压缩请求。系统提示极简，只交代「整理成结构化摘要」这一件事。
    ///
    /// - `previousSummary`：上一版摘要。第二次及以后的压缩必须把它一起送进去，
    ///   要求模型合并成一份新摘要，否则早期前情会被这次的新摘要覆盖掉。
    static func requestMessages(for plan: Plan, previousSummary: String? = nil) -> [[String: Any]] {
        let system = """
        你是「鲸」。把用户给出的这段对话压缩成一份结构化前情摘要，供后面的对话继续使用。
        只输出摘要正文，不要复述原句、不要解释你在做什么。
        """
        var user = """
        把下面这段对话压缩成前情摘要，按四块写清楚：
        1. 关键结论
        2. 已做决定
        3. 未完事项
        4. 核心实体（人名 / 项目 / 仓库 / 数字）

        """
        if let previous = previousSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !previous.isEmpty {
            user += """
            这是上一版前情摘要。请把它和后面的新对话合并成一份新的摘要：保留旧摘要里的关键结论、已做决定、未完事项与核心实体，再补上这段新内容带来的变化，不要丢掉旧信息。

            \(previous)

            新对话：

            """
        }
        user += transcript(of: plan.compacted)
        return [
            ["role": "system", "content": system],
            ["role": "user", "content": user]
        ]
    }

    /// 请求窗口的起点：`through`（含）之前已经压进摘要的消息不能再重复发给模型。
    ///
    /// `history` 是真正发请求的 role/content 数组，里面夹杂工具调用 / 工具结果；
    /// 只有 user，以及不带 `tool_calls` 的 assistant 才对应一条 `ChatMessage`。
    /// 找不到足够的对话消息（历史被删改）时返回 nil，调用方退回普通窗口。
    static func requestWindowStart(in history: [[String: Any]], afterCompacting count: Int) -> Int? {
        guard count > 0 else { return nil }
        var seen = 0
        for (index, entry) in history.enumerated() {
            let role = entry["role"] as? String
            let hasToolCalls = entry["tool_calls"] != nil
            if role == "user" || (role == "assistant" && !hasToolCalls) {
                seen += 1
                if seen >= count {
                    return index + 1
                }
            }
        }
        return nil
    }

    /// 把消息压成一段带角色标签的原文；超预算时只保留更近的部分（最新的先留）
    static func transcript(of messages: [ChatMessage], budget: Int = transcriptBudget) -> String {
        var lines: [String] = []
        for message in messages.reversed() {
            let speaker = message.role == .user ? "用户" : "鲸"
            var body = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty, !message.cards.isEmpty {
                body = "（附件 / 卡片：\(message.cards.count) 张）"
            }
            guard !body.isEmpty else { continue }
            lines.insert("\(speaker)：\(body)", at: 0)
        }

        var joined = lines.joined(separator: "\n\n")
        guard budget > 0, joined.count > budget else { return joined }
        // 超预算：从头部砍（更早的对话先丢），保证最新内容一定在
        joined = String(joined.suffix(budget))
        return "（更早的内容已省略）\n" + joined
    }

    /// 模型回来的摘要：去掉围栏、去空白，空就返回 nil；超长截断到上限
    static func summary(fromReply raw: String?) -> String? {
        guard var text = raw else { return nil }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 模型偶尔会套一层 ``` 围栏
        if text.hasPrefix("```") {
            text = text
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
                .joined(separator: "\n")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }

        if text.count > summaryCharacterBudget {
            text = String(text.prefix(summaryCharacterBudget)) + "…"
        }
        return text
    }

    /// 请求里拼进系统提示的那一段
    static func promptFragment(summary: String, compactedCount: Int) -> String {
        let countLine = compactedCount > 0 ? "（已整理早期 \(compactedCount) 条对话）" : ""
        return """
        本会话的前情摘要\(countLine)，只当背景，不要逐句复述：
        \(summary)
        """
    }
}