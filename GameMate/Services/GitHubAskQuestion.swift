import Foundation

/// 「探索 › GitHub」推荐项目的主点击：不再默认跳 Safari，而是唤起鲸并自动带上下文分析。
/// 纯函数，便于单测：问题里必须包含仓库全名、语言、总星、今日涨星、简介与仓库链接。
enum GitHubAskQuestion {
    /// 把 "+1,234" / "1,234" / "+123★" 统一成"今日涨星数"的可读形式
    static func normalizedTodayStars(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "★", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasPrefix("+") ? trimmed : "+" + trimmed
    }

    /// 自动发送给鲸的分析请求
    static func question(
        fullName: String,
        language: String?,
        stars: String,
        todayStars: String?,
        summary: String?,
        link: URL?
    ) -> String {
        var facts: [String] = []
        if let language, !language.isEmpty { facts.append("语言 \(language)") }
        if !stars.isEmpty { facts.append("总星 \(stars)") }
        if let today = normalizedTodayStars(todayStars) { facts.append("今日 \(today)★") }
        if let summary, !summary.isEmpty { facts.append("简介：\(summary)") }
        if let link { facts.append("仓库：\(link.absoluteString)") }

        let detail = facts.isEmpty ? "" : "（" + facts.joined(separator: "，") + "）"
        return "帮我分析一下开源项目 \(fullName)\(detail)主要是干嘛的、为什么值得关注、适合什么场景用？"
            + "先翻一下它的 README 或仓库页面再回答，别只照着简介复读，也别编。"
    }

    /// 打开 Ask 层时带的跨页上下文
    static func context(fullName: String, language: String?, stars: String, link: URL?) -> AskContext {
        var context = AskContext(tab: "探索", pageDetail: "GitHub")
        context.itemTitle = fullName
        var subtitle: [String] = []
        if let language, !language.isEmpty { subtitle.append(language) }
        if !stars.isEmpty { subtitle.append("★ \(stars)") }
        context.itemSubtitle = subtitle.isEmpty ? nil : subtitle.joined(separator: " · ")
        context.itemURL = link
        return context
    }
}