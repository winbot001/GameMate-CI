import Foundation
import Observation

/// 简报收件箱的持久化。
///
/// 落盘 `Application Support/briefing_inbox.json`，一个对象装两份数据：
/// `topics`（用户订阅的调研主题）与 `items`（已经生成好的简报）。
/// 每个字段都用 `decodeIfPresent` 的等价写法兜底，旧版本文件缺字段也能读出来；
/// 每次写入都顺手裁剪到「最近 60 天 / 最多 120 条」，不会无限膨胀。
@MainActor
@Observable
final class BriefingInboxStore {
    static let shared = BriefingInboxStore()

    /// 落盘文件名（相对 `Application Support/`）
    static let fileName = "briefing_inbox.json"

    /// 新的在前
    private(set) var items: [BriefingItem] = []
    /// 订阅主题：默认三个实用主题，用户可开关 / 编辑 / 新增 / 删除
    private(set) var topics: [BriefingTopic] = BriefingTopic.defaults()

    private let fileURL: URL
    private let calendar: Calendar

    /// 单测可以注入临时文件与固定日历，绝不碰真实收件箱
    init(fileURL: URL? = nil, calendar: Calendar = .current) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent(Self.fileName)
        self.calendar = calendar
        load()
    }

    // MARK: - 读

    var unreadCount: Int { items.filter { !$0.isRead }.count }

    var isEmpty: Bool { items.isEmpty }

    func item(id: UUID) -> BriefingItem? {
        items.first { $0.id == id }
    }

    func items(forDayKey key: String) -> [BriefingItem] {
        items
            .filter { $0.dayKey == key }
            .sorted { $0.generatedAt > $1.generatedAt }
    }

    /// 按日期分组，新的在前
    var groupedByDay: [BriefingDayGroup] {
        BriefingRules.grouped(items)
    }

    /// 今天这一组（今天页入口卡只关心这个）
    func todayItems(now: Date = Date()) -> [BriefingItem] {
        items(forDayKey: BriefingRules.dayKey(now, calendar: calendar))
    }

    func hasItem(topicId: UUID, dayKey: String) -> Bool {
        items.contains { $0.topicId == topicId && $0.dayKey == dayKey }
    }

    /// 某一天已经生成过简报的主题集合（「今天跑了没」的判据）
    func generatedTopicIDs(dayKey: String) -> Set<UUID> {
        Set(items.filter { $0.dayKey == dayKey }.map(\.topicId))
    }

    func topic(id: UUID) -> BriefingTopic? {
        topics.first { $0.id == id }
    }

    var enabledTopics: [BriefingTopic] { topics.filter(\.isEnabled) }

    // MARK: - 写：简报

    /// 收一份简报。**同主题同一天只留一份**：已经生成过就返回 nil，
    /// 让调用方知道「今天这次是幂等跳过」，而不是又插一条重复的。
    @discardableResult
    func add(_ item: BriefingItem, now: Date = Date()) -> BriefingItem? {
        guard !hasItem(topicId: item.topicId, dayKey: item.dayKey) else { return nil }
        var next = item
        if next.summaryLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            next.summaryLine = next.displaySummary
        }
        items.insert(next, at: 0)
        prune(now: now)
        save()
        return next
    }

    func markRead(id: UUID, read: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[index].isRead != read else { return }
        items[index].isRead = read
        save()
    }

    func markAllRead() {
        guard items.contains(where: { !$0.isRead }) else { return }
        for index in items.indices { items[index].isRead = true }
        save()
    }

    func markSavedToKnowledgeBase(id: UUID, saved: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[index].savedToKnowledgeBase != saved else { return }
        items[index].savedToKnowledgeBase = saved
        save()
    }

    func remove(id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        guard !items.isEmpty else { return }
        items = []
        save()
    }

    // MARK: - 写：主题

    /// 新增或更新一个主题（按 id 匹配）
    func upsert(_ topic: BriefingTopic) {
        if let index = topics.firstIndex(where: { $0.id == topic.id }) {
            topics[index] = topic
        } else {
            topics.append(topic)
        }
        save()
    }

    /// 从零新建一个主题（用 `kind` 的默认时间）
    @discardableResult
    func addTopic(kind: BriefingTopicKind, keywords: [String] = []) -> BriefingTopic {
        let topic = BriefingTopic(kind: kind, keywords: keywords)
        topics.append(topic)
        save()
        return topic
    }

    func setEnabled(_ enabled: Bool, forTopicID id: UUID) {
        guard let index = topics.firstIndex(where: { $0.id == id }) else { return }
        guard topics[index].isEnabled != enabled else { return }
        topics[index].isEnabled = enabled
        save()
    }

    func removeTopic(id: UUID) {
        let before = topics.count
        topics.removeAll { $0.id == id }
        guard topics.count != before else { return }
        save()
    }

    /// 恢复成三个内置默认主题（主题管理页的「恢复默认」）
    func resetTopics() {
        topics = BriefingTopic.defaults()
        save()
    }

    // MARK: - 裁剪

    /// 保留最近 60 天 / 最多 120 条
    func prune(now: Date = Date()) {
        items = BriefingRules.pruned(items, now: now, calendar: calendar)
    }

    func reload() {
        load()
    }

    // MARK: - 落盘

    /// 文件信封：一个对象装主题与简报，之后加字段不会破坏旧文件
    private struct Snapshot: Codable {
        var topics: [BriefingTopic]
        var items: [BriefingItem]

        private enum CodingKeys: String, CodingKey { case topics, items }

        init(topics: [BriefingTopic], items: [BriefingItem]) {
            self.topics = topics
            self.items = items
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            topics = (try? container.decode([BriefingTopic].self, forKey: .topics))
                ?? BriefingTopic.defaults()
            items = (try? container.decode([BriefingItem].self, forKey: .items)) ?? []
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }

        if let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            topics = snapshot.topics.isEmpty ? BriefingTopic.defaults() : snapshot.topics
            // 读取时不按「当前时间」裁剪：历史简报要能原样 round-trip；60 天裁剪在写入时做
            items = capped(snapshot.items)
            return
        }

        // 老格式 / 坏信封兜底：整个文件就是一份简报数组
        if let legacy = try? JSONDecoder().decode([BriefingItem].self, from: data) {
            items = capped(legacy)
            return
        }

        AppLog.error("简报收件箱读取失败，已忽略旧文件")
    }

    private func save() {
        let snapshot = Snapshot(topics: topics, items: items)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("简报收件箱保存失败：\(error.localizedDescription)")
        }
    }

    /// 只做排序与 120 条上限，不按当前时间淘汰（加载历史数据时不能依赖 runner 的时钟）
    private func capped(_ items: [BriefingItem]) -> [BriefingItem] {
        Array(items.sorted { $0.generatedAt > $1.generatedAt }.prefix(BriefingRules.maxItems))
    }
}