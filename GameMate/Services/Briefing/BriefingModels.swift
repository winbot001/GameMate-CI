import Foundation

/// 简报订阅类型。每一个都是「拉真实数据 → 整理成一份可读的中文简报」，
/// 不做重复的站内推送，也不写固定式的开场白。
enum BriefingTopicKind: String, Codable, CaseIterable, Identifiable, Hashable {
    /// 保留旧版标识，避免单个下线主题导致整批历史订阅解码失败。
    case githubTrending
    /// 自选股与市场异动摘要
    case stockWatch
    /// 关注话题最新进展（用户自定义关键词）
    case keywordDigest
    /// HelloGitHub 本期精选：每期月刊的开源项目清单（可选订阅来源，不在默认主题里）
    case helloGitHub
    /// 自定义订阅：用户自己写主题与生成要求
    case custom

    /// 预设主题（「新增」里和自定义入口并列）
    static let presets: [BriefingTopicKind] = [.stockWatch, .keywordDigest]
    static let allCases: [BriefingTopicKind] = presets + [.helloGitHub, .custom]
    var isRetired: Bool { self == .githubTrending }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .githubTrending: return "已停用的订阅"
        case .stockWatch: return "自选股与市场异动摘要"
        case .keywordDigest: return "关注话题最新进展"
        case .helloGitHub: return "HelloGitHub 本期精选"
        case .custom: return "自定义订阅"
        }
    }

    var symbol: String {
        switch self {
        case .githubTrending: return "star.circle"
        case .stockWatch: return "chart.line.uptrend.xyaxis"
        case .keywordDigest: return "text.magnifyingglass"
        case .helloGitHub: return "book.closed"
        case .custom: return "square.and.pencil"
        }
    }

    /// 一句话说明这份简报会去拿什么数据，编辑页里给用户看
    var explainer: String {
        switch self {
        case .githubTrending:
            return "仅保留历史简报。"
        case .stockWatch:
            return "读本机自选股的行情与关联资讯，只写真实的涨跌与消息面，不预测。"
        case .keywordDigest:
            return "按你设的关键词联网检索近 24 小时的新动态，汇总成一份要点简报。"
        case .helloGitHub:
            return "拉 HelloGitHub 最新一期月刊，按分类均衡挑选开源项目，整理成中文推荐清单。"
        case .custom:
            return "按你写的主题和要求，联网检索资讯与 GitHub 项目；只用真实数据，抓不到会如实说明。"
        }
    }

    /// 这种主题需不需要用户填关键词
    var needsKeywords: Bool { self == .keywordDigest }

    /// 自定义订阅（用户自由输入主题与要求）
    var isCustom: Bool { self == .custom }
}

/// 自定义订阅可选的基础数据来源。预设里依赖的「自选股行情」不开放给自定义主题，
/// 自定义主题统一走通用的联网搜索 / 资讯 / GitHub 能力。
enum BriefingCustomBase: String, Codable, CaseIterable, Identifiable, Hashable {
    /// 联网搜索 + 资讯 + GitHub
    case general
    /// 只查联网搜索与资讯
    case news
    /// 只搜 GitHub 仓库
    case github

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用自定义（资讯 + GitHub）"
        case .news: return "资讯新闻"
        case .github: return "GitHub 项目"
        }
    }

    var shortTitle: String {
        switch self {
        case .general: return "通用"
        case .news: return "资讯"
        case .github: return "GitHub"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "globe"
        case .news: return "newspaper"
        case .github: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var explainer: String {
        switch self {
        case .general:
            return "先联网搜索并检索近期资讯，再补充 GitHub 上的相关仓库。"
        case .news:
            return "只查联网搜索与近期资讯，适合新闻、行业动态类主题。"
        case .github:
            return "只搜 GitHub 仓库，按星数排序取相关项目。"
        }
    }
}

/// 用户订阅的一份调研主题：可开关、可改时间、可新增、可删除。
struct BriefingTopic: Identifiable, Codable, Hashable {
    /// 自定义要求原文上限：够写清楚一段提示词，又不至于把落盘文件和模型请求撑爆
    static let maxPromptLength = 1000
    /// 工作日：周一至周五（1=周日 … 7=周六）
    static let workdays = [2, 3, 4, 5, 6]

    var id: UUID
    var kind: BriefingTopicKind
    /// 用户可改的显示名，默认取 `kind.title`
    var title: String
    var isEnabled: Bool
    /// 每天几点生成（24 小时制）
    var hour: Int
    var minute: Int
    /// 自定义关键词（仅 `keywordDigest` 使用）
    var keywords: [String]
    /// 用户自己写的主题 / 生成要求（仅 `custom` 使用）
    var prompt: String
    /// 1=周日 … 7=周六；nil 或空数组表示每天
    var weekdays: [Int]?
    /// 自定义订阅的基础数据来源（仅 `custom` 使用，其它主题保留默认值）
    var customBase: BriefingCustomBase
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: BriefingTopicKind,
        title: String? = nil,
        isEnabled: Bool = true,
        hour: Int? = nil,
        minute: Int = 0,
        keywords: [String] = [],
        prompt: String = "",
        weekdays: [Int]? = nil,
        customBase: BriefingCustomBase = .general,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.isEnabled = isEnabled && !kind.isRetired
        self.hour = min(max(hour ?? Self.defaultHour(for: kind), 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.keywords = Self.cleanedKeywords(keywords)
        let cleaned = kind.isCustom ? Self.cleanedPrompt(prompt) : ""
        self.prompt = cleaned
        self.weekdays = Self.cleanedWeekdays(weekdays)
        self.customBase = customBase
        self.createdAt = createdAt

        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanedTitle.isEmpty {
            self.title = cleanedTitle
        } else if kind.isCustom, !cleaned.isEmpty {
            self.title = Self.suggestedTitle(from: cleaned)
        } else {
            self.title = kind.title
        }
    }

    /// 内置默认主题：都是「每天固定时间能给到真东西」的主题
    static func defaults() -> [BriefingTopic] {
        [
            BriefingTopic(kind: .stockWatch, hour: 15, minute: 30),
            BriefingTopic(kind: .keywordDigest, hour: 21, minute: 0, keywords: ["AI 编程", "独立游戏"])
        ]
    }

    static func defaultHour(for kind: BriefingTopicKind) -> Int {
        switch kind {
        case .githubTrending: return 8
        case .stockWatch: return 15
        case .keywordDigest: return 21
        case .helloGitHub: return 9
        case .custom: return 8
        }
    }

    /// 「每天 08:30」「工作日 08:30」「每周一 08:30」「周一、周三、周五 08:30」
    var scheduleText: String {
        let time = String(format: "%02d:%02d", hour, minute)
        guard let weekdays, !weekdays.isEmpty else { return "每天 " + time }
        if weekdays == Self.workdays { return "工作日 " + time }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        if weekdays.count == 1, let day = weekdays.first, (1...7).contains(day) {
            return "每周" + names[day - 1] + " " + time
        }
        let labels = weekdays.compactMap { day -> String? in
            guard (1...7).contains(day) else { return nil }
            return "周" + names[day - 1]
        }
        return labels.joined(separator: "、") + " " + time
    }

    /// 列表卡片上的描述：自定义订阅直接展示用户写的要求
    var listDescription: String {
        guard kind.isCustom else { return kind.explainer }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? kind.explainer : trimmed
    }

    /// 卡片上的小标签，比如「自定义 · 通用」
    var kindBadge: String? {
        guard kind.isCustom else { return nil }
        return "自定义 · " + customBase.shortTitle
    }

    // MARK: - 清洗

    /// 关键字清洗：去空白、去重、限制条数
    static func cleanedKeywords(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 24 else { continue }
            guard seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
            if result.count >= 8 { break }
        }
        return result
    }

    /// 自定义要求清洗：去首尾空白、限制长度
    static func cleanedPrompt(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxPromptLength))
    }

    /// 星期清洗：只留 1...7、去重排序；空数组或整周都选视为每天（nil）
    static func cleanedWeekdays(_ raw: [Int]?) -> [Int]? {
        guard let raw else { return nil }
        let valid = Array(Set(raw.filter { (1...7).contains($0) })).sorted()
        if valid.isEmpty || valid.count == 7 { return nil }
        return valid
    }

    /// 没填标题时，从自定义要求的第一行取一个不超过 20 字的标题
    static func suggestedTitle(from prompt: String) -> String {
        let firstLine = prompt
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !firstLine.isEmpty else { return BriefingTopicKind.custom.title }
        return firstLine.count > 20 ? String(firstLine.prefix(20)) + "…" : firstLine
    }

    // MARK: - 容错解码

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, isEnabled, hour, minute, keywords, prompt, weekdays, customBase, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        let rawKind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        kind = BriefingTopicKind(rawValue: rawKind) ?? .githubTrending
        let storedTitle = ((try? container.decode(String.self, forKey: .title)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isEnabled = !kind.isRetired && ((try? container.decode(Bool.self, forKey: .isEnabled)) ?? true)
        hour = min(max((try? container.decode(Int.self, forKey: .hour)) ?? BriefingTopic.defaultHour(for: kind), 0), 23)
        minute = min(max((try? container.decode(Int.self, forKey: .minute)) ?? 0, 0), 59)
        keywords = Self.cleanedKeywords((try? container.decode([String].self, forKey: .keywords)) ?? [])
        let decodedPrompt = (try? container.decode(String.self, forKey: .prompt)) ?? ""
        prompt = kind.isCustom ? Self.cleanedPrompt(decodedPrompt) : ""
        let decodedWeekdays = try? container.decode([Int].self, forKey: .weekdays)
        weekdays = Self.cleanedWeekdays(decodedWeekdays)
        let rawBase = (try? container.decode(String.self, forKey: .customBase)) ?? ""
        customBase = BriefingCustomBase(rawValue: rawBase) ?? .general
        createdAt = (try? container.decode(Date.self, forKey: .createdAt)) ?? Date()
        if !storedTitle.isEmpty {
            title = storedTitle
        } else if kind.isCustom, !prompt.isEmpty {
            title = Self.suggestedTitle(from: prompt)
        } else {
            title = kind.title
        }
    }
}

/// 一份已经生成好的简报。字段全部走容错解码，旧文件缺字段也能读出来。
struct BriefingItem: Identifiable, Codable, Hashable {
    var id: UUID
    var topicId: UUID
    var topicTitle: String
    var generatedAt: Date
    /// `yyyy-MM-dd`：同主题同一天只留一份，也是「今天跑了没」的唯一判据
    var dayKey: String
    /// 列表里那一行克制的摘要
    var summaryLine: String
    /// 完整正文（Markdown），详情页用 `MarkdownBubbleContent` 渲染，一字不删
    var markdownBody: String

    /// 展示 / 导出 / 引用前统一清洗一次正文。
    /// 新生成的简报素材已在入库时洗过 HTML；这里兜底清洗旧版本已落盘的裸标签正文。
    var cleanedMarkdownBody: String {
        HTMLText.sanitizedMarkdown(markdownBody)
    }
    var sources: [ChatSourceLink]
    var isRead: Bool
    var savedToKnowledgeBase: Bool

    init(
        id: UUID = UUID(),
        topicId: UUID,
        topicTitle: String,
        generatedAt: Date = Date(),
        dayKey: String? = nil,
        summaryLine: String = "",
        markdownBody: String = "",
        sources: [ChatSourceLink] = [],
        isRead: Bool = false,
        savedToKnowledgeBase: Bool = false
    ) {
        self.id = id
        self.topicId = topicId
        self.topicTitle = topicTitle
        self.generatedAt = generatedAt
        self.dayKey = dayKey ?? BriefingRules.dayKey(generatedAt)
        self.summaryLine = summaryLine
        self.markdownBody = markdownBody
        self.sources = sources
        self.isRead = isRead
        self.savedToKnowledgeBase = savedToKnowledgeBase
    }

    /// 收进资料库时的标题：「简报 · 关注话题最新进展 · 12月13日」
    var knowledgeTitle: String {
        "简报 · " + topicTitle + " · " + Format.zhDay(generatedAt)
    }

    /// 列表右侧的 24 小时制时间
    var timeText: String { Format.zhTime(generatedAt) }

    /// 没写摘要时从正文第一句兜底，列表上不留空行
    var displaySummary: String {
        let trimmed = summaryLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return BriefingComposer.firstSentence(of: cleanedMarkdownBody, limit: 56)
    }

    // MARK: - 容错解码

    private enum CodingKeys: String, CodingKey {
        case id
        case topicId
        case topicTitle
        case generatedAt
        case dayKey
        case summaryLine
        case markdownBody
        case sources
        case isRead
        case savedToKnowledgeBase
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        topicId = (try? container.decode(UUID.self, forKey: .topicId)) ?? UUID()
        topicTitle = (try? container.decode(String.self, forKey: .topicTitle)) ?? ""
        generatedAt = (try? container.decode(Date.self, forKey: .generatedAt)) ?? Date()
        let rawDay = (try? container.decode(String.self, forKey: .dayKey)) ?? ""
        dayKey = rawDay.isEmpty ? BriefingRules.dayKey(generatedAt) : rawDay
        summaryLine = (try? container.decode(String.self, forKey: .summaryLine)) ?? ""
        markdownBody = (try? container.decode(String.self, forKey: .markdownBody)) ?? ""
        sources = (try? container.decode([ChatSourceLink].self, forKey: .sources)) ?? []
        isRead = (try? container.decode(Bool.self, forKey: .isRead)) ?? false
        savedToKnowledgeBase = (try? container.decode(Bool.self, forKey: .savedToKnowledgeBase)) ?? false
    }
}

/// 按日期分组后的一组简报（收件箱列表直接按它渲染）。
///
/// 用结构体而不是元组：Swift 的 key path 不能建在元组上，
/// `ForEach(groups, id: \.dayKey)` 这种写法只有结构体才成立。
struct BriefingDayGroup: Identifiable, Hashable {
    let dayKey: String
    let items: [BriefingItem]

    var id: String { dayKey }
}

/// 简报的纯规则：今天该不该跑、哪些要裁剪、按日期怎么分组。
/// 全部是纯函数，注入 `now` 与 `calendar` 就能单测。
enum BriefingRules {
    /// 最多留多少条
    static let maxItems = 120
    /// 最多留多少天
    static let retentionDays = 60

    /// `yyyy-MM-dd`，与时区无关的稳定 key。
    /// 用 `Calendar` 直接取年月日，不碰共享的 `DateFormatter`（那个在多线程下会被改时区）。
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 1970,
            components.month ?? 1,
            components.day ?? 1
        )
    }

    /// 从 `yyyy-MM-dd` 还原当天零点
    static func date(fromDayKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return calendar.date(from: components)
    }

    /// 今天的订阅时间点
    static func slot(hour: Int, minute: Int, on date: Date, calendar: Calendar = .current) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        components.second = 0
        return calendar.date(from: components)
    }

    /// 现在是不是 23:00–07:00 的静默期（复用全站唯一的 `QuietHours`）
    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        QuietHours.contains(date, calendar: calendar)
    }

    /// 今天是不是这个主题订阅的星期（nil/空表示每天）
    static func matchesWeekday(
        weekdays: [Int]?,
        on date: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard let weekdays, !weekdays.isEmpty else { return true }
        return weekdays.contains(calendar.component(.weekday, from: date))
    }

    static func matchesWeekday(
        _ topic: BriefingTopic,
        on date: Date,
        calendar: Calendar = .current
    ) -> Bool {
        matchesWeekday(weekdays: topic.weekdays, on: date, calendar: calendar)
    }

    /// 这个主题现在该不该跑：已启用 + 今天是指定星期 + 已到今天的订阅时间点 + 今天还没有这个主题的简报。
    /// 静默期一律不跑（回前台补跑也要避开深夜）。
    static func isDue(
        _ topic: BriefingTopic,
        now: Date = Date(),
        hasItemForToday: Bool,
        calendar: Calendar = .current
    ) -> Bool {
        guard !topic.kind.isRetired, topic.isEnabled, !hasItemForToday else { return false }
        guard matchesWeekday(topic, on: now, calendar: calendar) else { return false }
        guard !isQuiet(now, calendar: calendar) else { return false }
        guard let slot = slot(hour: topic.hour, minute: topic.minute, on: now, calendar: calendar) else {
            return false
        }
        return now >= slot
    }

    /// 裁剪：去掉 60 天以前的，再按时间倒序只留最新 120 条
    static func pruned(
        _ items: [BriefingItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [BriefingItem] {
        let cutoff = calendar.date(byAdding: .day, value: -retentionDays, to: calendar.startOfDay(for: now))
        let survivors = items
            .filter { item in
                guard let cutoff else { return true }
                return item.generatedAt >= cutoff
            }
            .sorted { $0.generatedAt > $1.generatedAt }
        return Array(survivors.prefix(maxItems))
    }

    /// 按日期分组：新的日期在前，同一天里新的简报在前
    static func grouped(_ items: [BriefingItem]) -> [BriefingDayGroup] {
        var order: [String] = []
        var buckets: [String: [BriefingItem]] = [:]
        for item in items.sorted(by: { $0.generatedAt > $1.generatedAt }) {
            if buckets[item.dayKey] == nil {
                order.append(item.dayKey)
                buckets[item.dayKey] = []
            }
            buckets[item.dayKey]?.append(item)
        }
        return order.map { key in
            BriefingDayGroup(dayKey: key, items: buckets[key] ?? [])
        }
    }

    /// 分组标题：「今天」「昨天」「12月11日」
    static func groupTitle(forDayKey key: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let todayKey = dayKey(now, calendar: calendar)
        if key == todayKey { return "今天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           dayKey(yesterday, calendar: calendar) == key {
            return "昨天"
        }
        guard let date = date(fromDayKey: key, calendar: calendar) else { return key }
        // 用注入的日历取月日；Format.zhDay 按设备当前时区格式化，UTC runner 上会差一天
        let components = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%d月%d日", components.month ?? 1, components.day ?? 1)
    }

    /// 下一次该跑的时间点：今天还剩没跑的主题就取最近的那个时间，否则取明天最早的一个
    static func nextRunDate(
        topics: [BriefingTopic],
        now: Date = Date(),
        generatedToday: Set<UUID>,
        calendar: Calendar = .current
    ) -> Date? {
        let enabled = topics.filter { $0.isEnabled && !$0.kind.isRetired }
        guard !enabled.isEmpty else { return nil }
        var candidates: [Date] = []
        for topic in enabled {
            for offset in 0...7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                      let slot = slot(hour: topic.hour, minute: topic.minute, on: day, calendar: calendar) else {
                    continue
                }
                guard matchesWeekday(topic, on: slot, calendar: calendar) else { continue }
                if offset == 0 {
                    guard slot > now, !generatedToday.contains(topic.id) else { continue }
                }
                candidates.append(slot)
                break
            }
        }
        return candidates.min()
    }
}
