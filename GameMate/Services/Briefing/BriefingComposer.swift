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
        self.title = HTMLText.plain(title).trimmingCharacters(in: .whitespacesAndNewlines)
        // 所有来源（不只 GitHub）的素材都先洗掉 HTML：裸标签、实体、图片噪音不许进简报正文
        self.detail = HTMLText.sanitizedMarkdown(detail).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.url = (cleanedURL?.isEmpty ?? true) ? nil : cleanedURL
        self.publishedAt = publishedAt
        self.tags = tags
            .map { HTMLText.plain($0) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
        if topic.kind.isCustom {
            let requirement = topic.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !requirement.isEmpty {
                lines.append("")
                lines.append("**订阅要求**：" + requirement)
            }
        }

        guard !facts.isEmpty else {
            let emptyMessage = topic.kind.isCustom
                ? "这一轮没拿到可用的真实内容，为避免编造不做推测；可以稍后重试或调整订阅要求。"
                : "这一轮没拿到可用的新内容，等下个时间点再试。"
            return lines.joined(separator: "\n") + "\n\n" + emptyMessage
        }

        for (index, fact) in facts.enumerated() {
            lines.append("")
            lines.append("### \(index + 1). " + fact.title)
            if !fact.tagLine.isEmpty {
                lines.append("")
                lines.append("**" + fact.tagLine + "**")
            }
            // 双保险：即使调用方在构造后改过 detail，进正文前再清洗一次
            let body = HTMLText.sanitizedMarkdown(fact.detail).trimmingCharacters(in: .whitespacesAndNewlines)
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
    ///
    /// 自定义订阅会把用户写的主题 / 要求原样放进指令里，但它和预设主题共用同一套真实数据约束：
    /// 只能引用抓到的素材，没拿到的部分如实写「没拿到」，绝不靠模型记忆补全。
    static func modelPrompt(topic: BriefingTopic, facts: [BriefingFact], generatedAt: Date = Date()) -> String {
        var lines: [String] = []
        lines.append("下面是 \(Format.zhDateTime(generatedAt)) 抓到的真实素材，请据此整理一份「\(topic.title)」简报：")
        if topic.kind.isCustom {
            let requirement = topic.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !requirement.isEmpty {
                lines.append("用户的订阅主题与要求：\(requirement)")
            }
        }
        lines.append("1. 只能用素材里出现的事实，缺数据就写「没拿到」，不要推测、不要补编；")
        lines.append("2. 用简体中文 Markdown，开头一个二级标题，随后每个条目一个小标题 + 一到两段说明；")
        lines.append("3. 保留每条事实的来源链接（就用素材里的原始链接），不要改写链接；")
        lines.append("4. 不要写开场寒暄，也不要问问题，直接给简报正文。")
        if topic.kind.isCustom {
            lines.append("5. 严格按用户的订阅主题与要求组织内容；素材没有覆盖到的部分如实写「这次没拿到相关真实数据」，不要用记忆或常识补全。")
        }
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

    // MARK: - 自定义主题检索词

    /// 生成检索词时先去掉的时间 / 动作 / 格式类虚词
    private static let customStopPhrases: [String] = [
        "每个交易日", "每个工作日", "每天早上", "每天晚上", "每天下午", "每天上午",
        "每天", "每周", "工作日", "上午", "下午", "中午", "晚上", "早上", "凌晨",
        "推送", "发送", "生成", "整理", "汇总", "给我", "一下",
        "摘要", "简报", "快报", "日报", "周报", "重要", "最新", "相关",
        "新闻", "消息", "动态", "进展", "资讯"
    ]

    /// 单独出现时没有检索意义的泛词
    private static let customGenericTerms: Set<String> = [
        "行业", "领域", "板块", "市场", "新闻", "资讯", "动态", "消息", "进展",
        "摘要", "简报", "每日", "今日", "最新", "重要", "相关", "内容", "方面",
        "情况", "分析", "解读", "推荐", "推送", "关注", "交易", "交易日"
    ]

    /// 中文主题词后缀：去掉后能得到更宽泛的检索词（半导体板块异动 → 半导体）
    private static let customSuffixes: [String] = [
        "板块异动", "异动", "板块", "行业", "领域", "新闻", "资讯", "动态",
        "消息", "进展", "摘要", "日报", "周报", "早报"
    ]

    private static let querySeparators = CharacterSet(
        charactersIn: " \t\n\r,，.。、;；:：!！?？()（）[]【】\"'“”‘’/\\|-—~·"
    )

    private static let timeNoiseScalars = CharacterSet(
        charactersIn: "0123456789０１２３４５６７８９:：.点分时秒半整号"
    )

    /// 纯拉丁 / 数字词，比如 AI、LLM、iOS、5G
    static func isLatinToken(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        return trimmed.range(of: "^[A-Za-z0-9+#.\\-]+$", options: .regularExpression) != nil
    }

    private static func isTimeNoise(_ value: String) -> Bool {
        guard !value.isEmpty else { return true }
        return value.unicodeScalars.allSatisfy { timeNoiseScalars.contains($0) }
    }

    private static func stripped(_ raw: String) -> String {
        var text = raw
        for phrase in customStopPhrases {
            text = text.replacingOccurrences(of: phrase, with: " ")
        }
        return text
    }

    /// 从自定义订阅的标题与要求里提取有意义的主题词（供联网检索、GitHub 搜索与财经新闻过滤共用）
    static func customKeywords(for topic: BriefingTopic) -> [String] {
        guard topic.kind.isCustom else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        func add(_ raw: String) {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2, cleaned.count <= 24 else { return }
            let key = cleaned.lowercased()
            guard seen.insert(key).inserted else { return }
            result.append(cleaned)
        }

        for source in [topic.title, topic.prompt] {
            let chunks = stripped(source)
                .components(separatedBy: querySeparators)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for chunk in chunks {
                if isTimeNoise(chunk) { continue }
                if isLatinToken(chunk) {
                    add(chunk)
                    continue
                }
                guard !customGenericTerms.contains(chunk) else { continue }
                add(chunk)
                for suffix in customSuffixes where chunk.hasSuffix(suffix) && chunk.count > suffix.count {
                    let shorter = String(chunk.dropLast(suffix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !customGenericTerms.contains(shorter) { add(shorter) }
                }
            }
        }
        return result
    }

    /// 需要联网检索的查询词：标题优先，其次是英文关键词（AI、iOS 等）与去虚词后的中文短语
    static func customSearchQueries(for topic: BriefingTopic) -> [String] {
        guard topic.kind.isCustom else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { return }
            let clipped = String(trimmed.prefix(60))
            let key = clipped.lowercased()
            guard seen.insert(key).inserted else { return }
            result.append(clipped)
        }

        // 标题是用户明确写的才单独作为一个查询；没填标题时自动取的开头可能带着
        // 「每天早上 8 点推送」这类虚词，不拿来搜。
        let autoTitle = BriefingTopic.suggestedTitle(from: topic.prompt)
        if !topic.title.isEmpty, topic.title != BriefingTopicKind.custom.title, topic.title != autoTitle {
            let cleanedTitle = stripped(topic.title)
                .components(separatedBy: querySeparators)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !isTimeNoise($0) }
                .joined(separator: " ")
            add(cleanedTitle)
        }

        let keywords = customKeywords(for: topic)
        let latin = keywords.filter { isLatinToken($0) }
        if !latin.isEmpty {
            add(latin.prefix(4).joined(separator: " "))
        }

        let phraseChunks = stripped(topic.prompt)
            .components(separatedBy: querySeparators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isTimeNoise($0) && !customGenericTerms.contains($0) }
        if !phraseChunks.isEmpty {
            add(phraseChunks.joined(separator: " "))
        }

        let chinese = keywords
            .filter { !isLatinToken($0) }
            .sorted { $0.count < $1.count }
        for keyword in chinese.prefix(2) {
            add(keyword)
        }
        return Array(result.prefix(4))
    }

    /// 自定义主题是否偏财经 / 市场，是的话额外补一份新浪财经滚动新闻
    static func looksLikeFinanceTopic(_ topic: BriefingTopic) -> Bool {
        guard topic.kind.isCustom else { return false }
        let text = (topic.title + " " + topic.prompt).lowercased()
        let markers = [
            "股", "基金", "板块", "行情", "交易", "涨跌", "财经", "证券", "持仓",
            "大盘", "指数", "异动", "市场", "半导体", "芯片", "港股", "美股",
            "期货", "债券", "汇率"
        ]
        return markers.contains { text.contains($0) }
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