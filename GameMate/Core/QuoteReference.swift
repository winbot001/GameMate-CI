import Foundation

/// 「针对这段追问」的引用上下文。
///
/// 用户在气泡里长按某一段 →「针对这段追问」，输入框上方出现一颗引用卡；
/// 发送时把**这段精确原文**和追问一起交给模型，焦点明确，不会答偏到整条回复上。
enum QuoteReference {
    /// 带进提示词的引用上限：再长就截断并说明，绝不把整篇正文重复塞一遍
    static let maxSnippetLength = 1200
    /// 输入框上方那张卡片的预览字数
    static let cardPreviewLimit = 48

    /// 归一化：去掉首尾空白，超长安全截断（按字符切，不切碎 emoji）
    static func normalized(_ raw: String, limit: Int = maxSnippetLength) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0 else { return "" }
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }

    /// 至少两个字才值得做成「引用追问」，误触一个字符不弹卡
    static func shouldOffer(_ snippet: String) -> Bool {
        normalized(snippet).count >= 2
    }

    /// 引用卡上的预览：压成一行，超长截断
    static func cardPreview(_ snippet: String, limit: Int = cardPreviewLimit) -> String {
        let flattened = normalized(snippet)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0 else { return "" }
        guard flattened.count > limit else { return flattened }
        return String(flattened.prefix(limit)) + "…"
    }

    /// 发送时真正交给模型的正文：引用在前、追问在后，只写任务边界，不写语气
    static func prompt(question: String, quote: String) -> String {
        let body = normalized(quote)
        let ask = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return ask }

        var lines: [String] = []
        lines.append("针对下面这一段（只回答这一段里的内容，别扩到整条历史）：")
        lines.append(body)
        lines.append("")
        if ask.isEmpty {
            lines.append("把这一段讲清楚：它的含义、成立条件，以及我需要留意的点。")
        } else {
            lines.append("追问：" + ask)
        }
        return lines.joined(separator: "\n")
    }

    /// 只带引用、用户没打字时，输入框里预填的那句话
    static func defaultQuestion() -> String {
        "这一段是什么意思？"
    }
}