import Foundation

/// 一条调研素材：从真实数据源抓到的一条事实。
///
/// 「事实」这个人设很重要：它是标题、要点、链接，没有一句是模型编的。
/// 配了模型 Key 时交给模型组织语言，没配（或调用失败）时本地拼一份结构化 Markdown，
/// 两条路的素材完全一样，所以降级后的简报依旧是真干货。
struct BriefingFact: Identifiable, Hashable {
    let id: String
    var title: String
    /// 一段可读的说明，通常来自简介 / README 开头 / 资讯正文
    var detail: String
    var url: String?
    var publishedAt: Date?
    /// 附加的事实标签：`今天 +1,234 星`、`+2.31%`、`Swift`
    var tags: [String]

    init(
        id: String? = nil,
        title: String,
        detail: String = "",
        url: String? = nil,
        publishedAt: Date? = nil,
        tags: [String] = []
    ) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.url = (cleanedURL?.isEmpty ?? true) ? nil : cleanedURL
        self.publishedAt = publishedAt
        self.tags = tags.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        self.id = id ?? (self.url ?? self.title)
    }

    /// 一行事实标签：「今天 +1,234 星 · Swift」
    var tagLine: String {
        tags.joined(separator: " · ")
    }
}

/// 简报正文的纯函数拼装器。
///
/// 之所以把「怎么排版」抽成纯函数：本地降级与模型润色共用同一套摘要 / 来源生成规则，
/// 单测可以直接对结果断言，不需要联网也不需要 Key。
enum BriefingComposer {
    /// 从任意文本里取第一句，去掉 Markdown 记号，用作列表摘要
    static func firstSentence(of text: String, limit: Int = 56) -> String {
        var flattened = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .map { line -> String in
                var value = line.trimmingCharacters(in: .whitespaces)
                while value.hasPrefix("#") || value.hasPrefix(">") || value.hasPrefix("-") || value.hasPrefix("*") {
                    value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return value
            }
            .first { !$0.isEmpty } ?? ""

        flattened = flattened
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flattened.isEmpty else { return "" }

        let terminators = "。！？!?"
        if let index = flattened.firstIndex(where: { terminators.contains($0) }) {
            flattened = String(flattened[...index])
        }
        let safeLimit = max(8, limit)
        return flattened.count > safeLimit ? String(flattened.prefix(safeLimit)) + "…" : flattened
    }

    /// 列表上那一行：主题 + 第一条事实
    static func summaryLine(topic: BriefingTopic, facts: [BriefingFact]) -> String {
        guard let first = facts.first else {
            return "今天没查到新内容"
        }
        let head = firstSentence(of: first.title, limit: 30)
        guard facts.count > 1 else { return head }
        return head + " 等 \(facts.count) 条"
    }

    /// 素材 → 可点击来源（去重，保留抓到的顺序）
    static func sources(from facts: [BriefingFact]) -> [ChatSourceLink] {
        var seen = Set<String>()
        var result: [ChatSourceLink] = []
        for fact in facts {
            guard let url = fact.url, !url.isEmpty else { continue }
            guard seen.insert(url).inserted else { continue }
            let domain = ChatSourceLink.parsedHost(url)
            result.append(ChatSourceLink(
                title: fact.title,
                url: url,
                domain: domain,
                snippet: firstSentence(of: fact.detail, limit: 80)
            ))
        }
        return result
    }

    /// 没配模型 Key（或模型调用失败）时的本地结构化汇总。
    /// 只陈述抓到的真实字段，不预测、不加语气、不凑字数。
    static func localMarkdown(
        topic: BriefingTopic,
        facts: [BriefingFact],
        generatedAt: Date = Date()
    ) -> String {
        var lines: [String] = []
        lines.append("## " + topic.title)
        lines.append("")
        lines.append("> " + Format.zhDateTime(generatedAt) + " · 本地汇总")

        guard !facts.isEmpty else {
            return lines.joined(separator: "\n")
                + "\n\n这一轮没拿到可用的新内容，等下个时间点再试。"
        }

        for (index, fact) in facts.enumerated() {
            lines.append("")
            lines.append("### \(index + 1). " + fact.title)
            if !fact.tagLine.isEmpty {
                lines.append("")
                lines.append("**" + fact.tagLine + "**")
            }
            let body = fact.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                lines.append("")
                lines.append(body)
            }
            if let url = fact.url, !url.isEmpty {
                lines.append("")
                lines.append("[打开原文](" + url + ")")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 交给模型的任务说明：只写「要做什么、依据哪几条事实」，不写语气、不写句数、不写人设。
    static func modelPrompt(topic: BriefingTopic, facts: [BriefingFact]) -> String {
        var lines: [String] = []
        lines.append("下面是 \(Format.zhDateTime(Date())) 抓到的真实素材，请据此整理一份「\(topic.title)」简报：")
        lines.append("1. 只能用素材里出现的事实，缺数据就写没拿到，不要推测、不要补编；")
        lines.append("2. 用简体中文 Markdown，开头一个二级标题，随后每个条目一个小标题 + 一到两段说明；")
        lines.append("3. 保留每条事实的来源链接（就用素材里的原始链接），不要改写链接；")
        lines.append("4. 不要写开场寒暄，也不要问问题，直接给简报正文。")
        lines.append("")
        lines.append("素材：")
        for (index, fact) in facts.enumerated() {
            lines.append("")
            lines.append("【\(index + 1)】" + fact.title)
            if !fact.tagLine.isEmpty { lines.append("数据：" + fact.tagLine) }
            if !fact.detail.isEmpty { lines.append("说明：" + fact.detail) }
            if let url = fact.url { lines.append("链接：" + url) }
        }
        return lines.joined(separator: "\n")
    }

    /// 模型可能把整篇正文包在 ``` 里：剥掉围栏，避免详情页把内容当代码块渲染
    static func cleanedModelBody(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("```") else { return text }
        var lines = text.components(separatedBy: .newlines)
        guard !lines.isEmpty else { return text }
        lines.removeFirst()
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }
}