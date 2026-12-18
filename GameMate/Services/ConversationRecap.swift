import Foundation

/// 长对话防失忆：保留最近 20 条完整消息，更早的历史压缩成一段「本会话前情提要」，
/// 而不是直接从窗口里砍掉。只保留 user / assistant 的文字，工具调用与工具结果会被跳过。
enum ConversationRecap {
    /// 请求里保留的最近完整消息条数
    static let recentWindow = 20

    /// 从更早的历史生成前情提要；没有可用文字时返回 nil
    static func make(
        from history: [[String: Any]],
        maxItems: Int = 8,
        maxLength: Int = 600
    ) -> String? {
        guard !history.isEmpty, maxItems > 0 else { return nil }

        var lines: [String] = []
        for message in history {
            guard let role = message["role"] as? String,
                  role == "user" || role == "assistant",
                  let content = message["content"] as? String else { continue }
            let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let clipped = text.count > 60 ? String(text.prefix(60)) + "…" : text
            lines.append("\(role == "user" ? "用户" : "鲸")：\(clipped)")
        }

        // 只保留离现在最近的几条，别把最早的话题当成前情提要
        let picked = Array(lines.suffix(maxItems))
        guard !picked.isEmpty else { return nil }
        var joined = picked.joined(separator: "\n")
        if joined.count > maxLength {
            joined = String(joined.suffix(maxLength))
        }
        return joined
    }
}