import Foundation
import Observation
import UIKit
import UserNotifications

// MARK: - 数据源

/// 简报的数据来源。抽成协议只有一个目的：单测注入固定素材，
/// 不需要联网、不需要模型 Key，也能验证「今天跑不跑、跑几次、写成什么样」。
@MainActor
protocol BriefingDataProviding {
    /// 当日 GitHub 涨星前 N 名（含 README 开头）
    func githubTrending(limit: Int) async -> [BriefingFact]
    /// 本机自选股的行情快照
    func watchlist(codes: [String]) async -> [BriefingFact]
    /// 按关键词检索近期动态
    func keywordDigest(keywords: [String]) async -> [BriefingFact]
}

/// 真实数据源：全部走 App 里已有的 GitHubService / StockService / NewsService，
/// 一份素材都不编，抓不到就返回空数组，让上层如实降级。
@MainActor
struct LiveBriefingDataProvider: BriefingDataProviding {
    func githubTrending(limit: Int) async -> [BriefingFact] {
        let safeLimit = min(max(limit, 1), 5)
        guard let result = try? await GitHubService.fetchDailyTop10(limit: safeLimit) else { return [] }

        var facts: [BriefingFact] = []
        for repo in result.repos.prefix(safeLimit) {
            var tags: [String] = []
            if let today = repo.todayStars, !today.isEmpty {
                tags.append("今天 " + today)
            }
            tags.append("共 " + repo.stars + " 星")
            if let language = repo.language, !language.isEmpty {
                tags.append(language)
            }

            var detail = repo.description.trimmingCharacters(in: .whitespacesAndNewlines)
            // 读 README 开头：只读一次，失败就算了，不拦住整份简报
            if let brief = await GitHubService.repoDetail(matching: repo.fullName),
               let readme = brief.readme {
                let excerpt = readme.trimmingCharacters(in: .whitespacesAndNewlines)
                if !excerpt.isEmpty {
                    detail = detail.isEmpty
                        ? String(excerpt.prefix(600))
                        : detail + "\n\n" + String(excerpt.prefix(600))
                }
            }

            facts.append(BriefingFact(
                id: repo.fullName,
                title: repo.fullName,
                detail: detail,
                url: repo.url?.absoluteString,
                tags: tags
            ))
        }
        return facts
    }

    func watchlist(codes: [String]) async -> [BriefingFact] {
        guard !codes.isEmpty, let quotes = try? await StockService.quotes(for: codes) else { return [] }
        return quotes.map { quote in
            var tags: [String] = [quote.priceText, quote.percentText]
            if let position = StockStore.shared.position(for: quote.code) {
                let profit = (quote.price - position.cost) * position.shares
                tags.append(String(format: "持仓盈亏 %+.2f", profit))
            }
            var detail = "昨收 \(String(format: "%.2f", quote.previousClose))，今开 "
                + String(format: "%.2f", quote.open)
                + "，最高 \(String(format: "%.2f", quote.high))，最低 \(String(format: "%.2f", quote.low))。"
            if quote.volume > 0 {
                detail += "成交量 \(String(format: "%.0f", quote.volume)) 手。"
            }
            return BriefingFact(
                id: quote.code,
                title: quote.name + " " + quote.percentText,
                detail: detail,
                url: nil,
                tags: tags
            )
        }
    }

    func keywordDigest(keywords: [String]) async -> [BriefingFact] {
        guard !keywords.isEmpty else { return [] }
        var facts: [BriefingFact] = []
        for keyword in keywords.prefix(3) {
            guard let items = try? await NewsService.fetchTopicNews(query: keyword) else { continue }
            for item in items.prefix(3) {
                facts.append(BriefingFact(
                    id: item.id,
                    title: item.title,
                    detail: item.summary,
                    url: item.link?.absoluteString,
                    publishedAt: item.publishedAt,
                    tags: [keyword, item.source]
                ))
            }
        }
        return facts
    }
}

// MARK: - 润色

/// 把素材整理成正文。返回 nil = 这一轮不做模型润色（没配 Key / 调用失败 / 超时），
/// 上层会用 `BriefingComposer.localMarkdown` 本地拼一份，**绝不报错、绝不空手**。
@MainActor
protocol BriefingSummarizing {
    func summarize(topic: BriefingTopic, facts: [BriefingFact]) async -> String?
}

/// 真实实现：用当前配置的模型把素材整理成中文 Markdown。
@MainActor
struct LiveBriefingSummarizer: BriefingSummarizing {
    func summarize(topic: BriefingTopic, facts: [BriefingFact]) async -> String? {
        let config = AIChatConfig.current
        guard let apiKey = config.apiKey, !facts.isEmpty else { return nil }

        let messages: [[String: Any]] = [
            ["role": "user", "content": BriefingComposer.modelPrompt(topic: topic, facts: facts)]
        ]
        guard let reply = try? await DeepSeekService.completeStreamed(
            apiKey: apiKey,
            messages: messages,
            tools: [],
            config: config,
            timeout: 60,
            onDelta: { _ in }
        ) else {
            return nil
        }
        let text = BriefingComposer.cleanedModelBody(reply.text ?? "")
        return text.isEmpty ? nil : text
    }
}

// MARK: - 执行器

/// 定时简报的执行器。
///
/// 它同时服务三条触发路径，语义完全一致：
/// 1. `BGAppRefreshTask` 到点被系统唤起；
/// 2. App 回到前台时的**静默补跑**（iOS 不保证后台刷新准点，这条才是主力）；
/// 3. 用户在收件箱里手动「现在生成」。
///
/// 三条硬约束：
/// - **同主题同一天幂等**：已经生成过就跳过，一天只有一份；
/// - **并发锁**：同一个 `主题 + 日期` 正在跑时不会再跑第二遍；
/// - **静默期不跑**：23:00–07:00 一律跳过，等白天再补。
@MainActor
@Observable
final class BriefingRunner {
    static let shared = BriefingRunner()

    /// 抓不到素材时的重试冷却：避免每次回前台都去敲一遍网络
    static let retryCooldown: TimeInterval = 10 * 60

    private let inbox: BriefingInboxStore
    private let provider: BriefingDataProviding
    private let summarizer: BriefingSummarizing
    private let calendar: Calendar
    /// 「主题#日期」的正在跑标记：并发锁
    private var inFlight: Set<String> = []
    private var retryAfter: Date?

    private(set) var isRunning = false
    private(set) var lastError: String?
    private(set) var lastRunAt: Date?
    /// 最近一次补跑实际生成了几份（界面/日志用）
    private(set) var lastCatchUpCount = 0

    init(
        inbox: BriefingInboxStore = .shared,
        provider: BriefingDataProviding? = nil,
        summarizer: BriefingSummarizing? = nil,
        calendar: Calendar = .current
    ) {
        self.inbox = inbox
        // 默认参数表达式在非隔离上下文求值；Live 实现是 @MainActor，放到 MainActor 的 init 体内构造。
        self.provider = provider ?? LiveBriefingDataProvider()
        self.summarizer = summarizer ?? LiveBriefingSummarizer()
        self.calendar = calendar
    }

    /// 静默期 / 正在跑 / 冷却中一律不跑
    var canRunNow: Bool {
        !isRunning && !(retryAfter.map { Date() < $0 } ?? false)
    }

    // MARK: - 补跑

    /// 回前台 / 后台唤醒统一入口：把今天到点还没生成的主题跑一遍。
    /// 静默期返回空数组（不报错），没有到点主题也返回空数组。
    @discardableResult
    func runCatchUp(now: Date = Date()) async -> [BriefingItem] {
        guard !BriefingRules.isQuiet(now, calendar: calendar) else { return [] }
        guard !isRunning else { return [] }
        if let retryAfter, now < retryAfter { return [] }

        let dayKey = BriefingRules.dayKey(now, calendar: calendar)
        let generated = inbox.generatedTopicIDs(dayKey: dayKey)
        let due = inbox.topics.filter { topic in
            BriefingRules.isDue(
                topic,
                now: now,
                hasItemForToday: generated.contains(topic.id),
                calendar: calendar
            )
        }
        guard !due.isEmpty else {
            lastCatchUpCount = 0
            return []
        }

        isRunning = true
        defer { isRunning = false }

        var produced: [BriefingItem] = []
        for topic in due {
            let lockKey = topic.id.uuidString + "#" + dayKey
            guard !inFlight.contains(lockKey) else { continue }
            inFlight.insert(lockKey)
            let item = await run(topic: topic, now: now)
            inFlight.remove(lockKey)
            if let item { produced.append(item) }
        }

        lastCatchUpCount = produced.count
        if !produced.isEmpty {
            lastRunAt = now
            await BriefingNotifier.deliver(produced, now: now)
        }
        return produced
    }

    /// 跑单个主题。已经生成过 / 未启用 / 抓不到素材都返回 nil。
    @discardableResult
    func run(topic: BriefingTopic, now: Date = Date()) async -> BriefingItem? {
        guard topic.isEnabled else { return nil }
        let dayKey = BriefingRules.dayKey(now, calendar: calendar)
        guard !inbox.hasItem(topicId: topic.id, dayKey: dayKey) else { return nil }
        guard !BriefingRules.isQuiet(now, calendar: calendar) else { return nil }

        let facts = await fetchFacts(for: topic)
        guard !facts.isEmpty else {
            lastError = "这一轮没抓到可用的新内容，过一会儿再试"
            retryAfter = now.addingTimeInterval(Self.retryCooldown)
            return nil
        }

        let polished = await summarizer.summarize(topic: topic, facts: facts)
        let body = (polished?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? BriefingComposer.localMarkdown(topic: topic, facts: facts, generatedAt: now)

        let item = BriefingItem(
            topicId: topic.id,
            topicTitle: topic.title,
            generatedAt: now,
            dayKey: dayKey,
            summaryLine: BriefingComposer.summaryLine(topic: topic, facts: facts),
            markdownBody: body,
            sources: BriefingComposer.sources(from: facts)
        )

        guard let saved = inbox.add(item, now: now) else { return nil }
        lastError = nil
        retryAfter = nil
        return saved
    }

    /// 用户手动「现在生成」：忽略时间点，但仍然守静默期与幂等
    @discardableResult
    func runManually(topic: BriefingTopic, now: Date = Date()) async -> BriefingItem? {
        guard !isRunning else { return nil }
        guard !BriefingRules.isQuiet(now, calendar: calendar) else {
            lastError = "现在是夜间静默时段，07:00 之后再来"
            return nil
        }
        let lockKey = topic.id.uuidString + "#" + BriefingRules.dayKey(now, calendar: calendar)
        guard !inFlight.contains(lockKey) else { return nil }
        inFlight.insert(lockKey)
        isRunning = true
        defer {
            isRunning = false
            inFlight.remove(lockKey)
        }

        if let existing = singleItem(topicId: topic.id, dayKey: BriefingRules.dayKey(now, calendar: calendar)) {
            return existing
        }
        let item = await run(topic: topic, now: now)
        if item != nil { lastRunAt = now }
        return item
    }

    /// 现在到点但还没生成的主题（UI 上「有 N 个主题待生成」）
    func pendingTopicCount(now: Date = Date()) -> Int {
        let dayKey = BriefingRules.dayKey(now, calendar: calendar)
        let generated = inbox.generatedTopicIDs(dayKey: dayKey)
        return inbox.topics.filter { topic in
            guard topic.isEnabled, !generated.contains(topic.id) else { return false }
            guard byTimeOnly(topic, now: now) else { return false }
            return !BriefingRules.isQuiet(now, calendar: calendar)
        }.count
    }

    // MARK: - 内部

    private func singleItem(topicId: UUID, dayKey: String) -> BriefingItem? {
        inbox.items.first { $0.topicId == topicId && $0.dayKey == dayKey }
    }

    /// 只看「到没到今天的订阅时间点」，不看静默期与幂等（手动生成与角标共用）
    private func byTimeOnly(_ topic: BriefingTopic, now: Date) -> Bool {
        guard let slot = BriefingRules.slot(
            hour: topic.hour,
            minute: topic.minute,
            on: now,
            calendar: calendar
        ) else {
            return false
        }
        return now >= slot
    }

    private func fetchFacts(for topic: BriefingTopic) async -> [BriefingFact] {
        switch topic.kind {
        case .githubTrending:
            return await provider.githubTrending(limit: 3)
        case .stockWatch:
            return await provider.watchlist(codes: StockStore.shared.codes)
        case .keywordDigest:
            return await provider.keywordDigest(keywords: topic.keywords)
        }
    }
}

// MARK: - 通知

/// 简报生成后的那一条克制通知：走统一 `ProactiveBus`（23:00–07:00 静默、
/// 全天 ≤3 条、同一内容去重），点击用 `gamemate://inbox` 直达收件箱。
@MainActor
enum BriefingNotifier {
    /// 通知 identifier 前缀：`NotificationPresenter` 据此把用户送进收件箱
    static let identifierPrefix = "briefing-"

    /// 一批简报只发一条通知，不逐条刷屏。
    ///
    /// 准入与记账全部交给 `ProactiveBus`，这是唯一的主动触达账本，
    /// 不再同时走 `NotificationGate` 或第二套预算。
    /// 通知不是 App 内主动消息：不设置等待回应，因此不参与「连续无视降频」。
    static func deliver(
        _ items: [BriefingItem],
        now: Date = Date(),
        bus: ProactiveBus = .shared,
        calendar: Calendar = .current
    ) async {
        guard !items.isEmpty else { return }
        // 用户正在用 App：今天页的入口卡已经能看到，不再弹横幅打断
        guard UIApplication.shared.applicationState != .active else { return }

        let proactive = deliveryRequest(for: items, now: now, calendar: calendar)
        guard bus.admit(proactive, now: now, calendar: calendar).accepted else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0) }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "鲸 · 简报"
        if items.count == 1, let first = items.first {
            content.body = first.topicTitle + "：" + first.displaySummary
        } else {
            content.body = "有 \(items.count) 份新简报：" + items.map(\.topicTitle).joined(separator: "、")
        }
        content.sound = .default
        content.userInfo = ["url": GameMateDeepLink.inboxURL.absoluteString]

        let request = UNNotificationRequest(
            identifier: identifierPrefix + UUID().uuidString,
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            // 真的投递成功才记账，失败不占额度
            bus.recordDelivered(proactive, now: now, calendar: calendar)
        } catch {
            AppLog.error("简报通知没排上：\(error.localizedDescription)")
        }
    }

    /// 简报通知的统一去重键：同一天同一批内容只发一次。
    /// 内容按简报 id 排序后拼接，重试或重排不会换成另一个 key。
    static func deliveryRequest(
        for items: [BriefingItem],
        now: Date,
        calendar: Calendar = .current
    ) -> ProactiveRequest {
        let dayKey = BriefingRules.dayKey(now, calendar: calendar)
        let contentKey = items.map(\.id.uuidString).sorted().joined(separator: ",")
        return ProactiveRequest(source: .brief, key: "brief-\(dayKey)-\(contentKey)", date: now)
    }
}