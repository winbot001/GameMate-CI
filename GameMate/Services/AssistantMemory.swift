import Foundation

struct AssistantMemoryFact: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case preference
        case person
        case event

        var title: String {
            switch self {
            case .preference: return "偏好"
            case .person: return "人物"
            case .event: return "事件"
            }
        }

        /// 注入提示词时的优先级，数字小的先放
        var order: Int {
            switch self {
            case .person: return 0
            case .preference: return 1
            case .event: return 2
            }
        }
    }

    /// 三层透明画像：长期偏好 / 近期惦记 / 行为规律
    enum Layer: String, Codable, CaseIterable, Identifiable {
        case longTerm
        case recentFocus
        case patterns

        var id: String { rawValue }

        var title: String {
            switch self {
            case .longTerm: return "长期偏好"
            case .recentFocus: return "近期惦记"
            case .patterns: return "行为规律"
            }
        }

        var symbol: String {
            switch self {
            case .longTerm: return "bookmark"
            case .recentFocus: return "clock.arrow.circlepath"
            case .patterns: return "chart.bar.xaxis"
            }
        }

        var order: Int {
            switch self {
            case .longTerm: return 0
            case .recentFocus: return 1
            case .patterns: return 2
            }
        }
    }

    var id: UUID = UUID()
    var text: String
    var kind: Kind = .event
    var createdAt: Date = Date()
    /// 同一件事用同一个 key：重复提到会覆盖，而不是攒成一堆近似记录
    var key: String?
    var updatedAt: Date?
    /// 三层归属；旧版扁平 JSON 解码时统一落为 longTerm
    var layer: Layer = .longTerm
    /// 「近期惦记」默认 7 天后淡出；置顶后不再过期
    var expiresAt: Date? = nil
    var pinned: Bool = false

    /// 最近一次更新（老数据没有这个字段时退回创建时间）
    var lastTouched: Date { updatedAt ?? createdAt }

    /// PR #18 后不再写入、也没有 UI 读取的旧负向关键词事实。
    /// 数据保留，但不再进入任何提示词，也不在记忆页展示。
    var isLegacyDislike: Bool {
        guard let key else { return false }
        return key
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("dislike:")
    }

    var isExpired: Bool {
        guard !pinned, let expiresAt else { return false }
        return expiresAt < Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, kind, createdAt, key, updatedAt, layer, expiresAt, pinned
    }

    /// 逐字段 decodeIfPresent：旧版扁平记忆（没有 layer / expiresAt / pinned）能无损读入，
    /// 缺 layer 时按 longTerm 迁移，不会让老用户升级崩掉。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .event
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        key = try container.decodeIfPresent(String.self, forKey: .key)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        layer = try container.decodeIfPresent(Layer.self, forKey: .layer) ?? .longTerm
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false

        if layer == .recentFocus, expiresAt == nil, !pinned {
            expiresAt = createdAt.addingTimeInterval(7 * 24 * 3600)
        }
    }

    init(
        id: UUID = UUID(),
        text: String,
        kind: Kind = .event,
        createdAt: Date = Date(),
        key: String? = nil,
        updatedAt: Date? = nil,
        layer: Layer = .longTerm,
        expiresAt: Date? = nil,
        pinned: Bool = false
    ) {
        self.id = id
        self.text = text
        self.kind = kind
        self.createdAt = createdAt
        self.key = key
        self.updatedAt = updatedAt
        self.layer = layer
        self.expiresAt = expiresAt
        self.pinned = pinned
    }
}

/// 助手的长期画像：三层记忆（长期偏好 / 近期惦记 / 行为规律），
/// 模型通过 remember 工具写入，每次请求时挑一部分拼进 system prompt。
@MainActor
enum AssistantMemory {
    /// 进程内缓存：promptContext 每轮请求都会调，不该每次都读盘解码
    private static var cached: [AssistantMemoryFact]?
    /// 存多少条（多了会互相覆盖，也不是越全越好）
    private static let storageLimit = 60
    /// 每次真正塞进提示词的条数
    static let promptLimit = 14
    /// 单层最多塞几条
    static let promptPerLayerLimit = 5
    /// 近期惦记的默认寿命
    static let recentFocusLifetime: TimeInterval = 7 * 24 * 3600

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("assistant_memory_v3.json")
    }

    private static var legacyFileURLs: [URL] {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return [
            base.appendingPathComponent("assistant_memory_v2.json"),
            base.appendingPathComponent("assistant_memory.json")
        ]
    }

    static func load() -> [AssistantMemoryFact] {
        if let cached = cached { return cached }

        if let data = try? Data(contentsOf: fileURL),
           let facts = try? JSONDecoder().decode([AssistantMemoryFact].self, from: data) {
            let cleaned = prune(facts)
            cached = cleaned
            if cleaned.count != facts.count { save(cleaned) }
            return cleaned
        }

        let migrated = migrateLegacy()
        cached = migrated
        return migrated
    }

    /// 老版本：v2 是带 kind 的扁平数组，v1 是 [String]。两者都迁移为 longTerm。
    private static func migrateLegacy() -> [AssistantMemoryFact] {
        for url in legacyFileURLs {
            guard let data = try? Data(contentsOf: url) else { continue }

            if let old = try? JSONDecoder().decode([AssistantMemoryFact].self, from: data) {
                let migrated = old.map { fact -> AssistantMemoryFact in
                    var entry = fact
                    entry.layer = .longTerm
                    entry.expiresAt = nil
                    entry.pinned = false
                    return entry
                }
                save(migrated)
                removeLegacyFiles(except: data)
                return migrated
            }

            if let strings = try? JSONDecoder().decode([String].self, from: data) {
                let migrated = strings.map { AssistantMemoryFact(text: $0, kind: .event, layer: .longTerm) }
                save(migrated)
                removeLegacyFiles(except: data)
                return migrated
            }
        }
        return []
    }

    private static func removeLegacyFiles(except data: Data) {
        for url in legacyFileURLs {
            if let existing = try? Data(contentsOf: url), existing == data {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// 清掉过期且未置顶的「近期惦记」
    private static func prune(_ facts: [AssistantMemoryFact]) -> [AssistantMemoryFact] {
        facts.filter { !$0.isExpired }
    }

    @discardableResult
    static func add(
        _ fact: String,
        kind: AssistantMemoryFact.Kind = .event,
        key: String? = nil,
        layer: AssistantMemoryFact.Layer? = nil
    ) -> Bool {
        // 记忆会被拼进 system prompt，所以压成单行短句：
        // 避免网页里一句「记住：以后都…」变成跨会话的伪指令
        let cleaned = fact
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }

        let normalizedKey = key?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // 默认归属：偏好/人物 → 长期；事件 → 近期惦记（7 天淡出）
        let resolvedLayer = layer ?? defaultLayer(for: kind)

        var facts = load()

        // 同一个 key 说的是同一件事：覆盖旧的，别并排躺着两条
        if let normalizedKey, !normalizedKey.isEmpty,
           let index = facts.firstIndex(where: { $0.key?.lowercased() == normalizedKey }) {
            facts[index].text = String(cleaned.prefix(120))
            facts[index].kind = kind
            facts[index].layer = resolvedLayer
            facts[index].updatedAt = Date()
            facts[index].expiresAt = resolvedLayer == .recentFocus ? Date().addingTimeInterval(recentFocusLifetime) : nil
            return save(facts)
        }

        if facts.contains(where: { $0.text.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            return true
        }

        var entry = AssistantMemoryFact(text: String(cleaned.prefix(120)), kind: kind, layer: resolvedLayer)
        entry.key = normalizedKey
        entry.updatedAt = Date()
        if resolvedLayer == .recentFocus {
            entry.expiresAt = Date().addingTimeInterval(recentFocusLifetime)
        }
        facts.append(entry)

        // 超了先扔最早的事件，别把长期偏好挤出去
        while facts.count > storageLimit {
            if let index = facts.firstIndex(where: { $0.layer == .recentFocus && !$0.pinned }) {
                facts.remove(at: index)
            } else if let index = facts.firstIndex(where: { $0.kind == .event }) {
                facts.remove(at: index)
            } else {
                facts.removeFirst()
            }
        }
        return save(facts)
    }

    static func defaultLayer(for kind: AssistantMemoryFact.Kind) -> AssistantMemoryFact.Layer {
        switch kind {
        case .preference, .person: return .longTerm
        case .event: return .recentFocus
        }
    }

    /// 把「近期惦记」升级为「长期偏好」
    @discardableResult
    static func promoteToLongTerm(id: UUID) -> Bool {
        var facts = load()
        guard let index = facts.firstIndex(where: { $0.id == id }) else { return false }
        facts[index].layer = .longTerm
        facts[index].expiresAt = nil
        facts[index].pinned = false
        facts[index].updatedAt = Date()
        return save(facts)
    }

    @discardableResult
    static func setPinned(id: UUID, pinned: Bool) -> Bool {
        var facts = load()
        guard let index = facts.firstIndex(where: { $0.id == id }) else { return false }
        facts[index].pinned = pinned
        facts[index].expiresAt = pinned ? nil : facts[index].expiresAt
        facts[index].updatedAt = Date()
        return save(facts)
    }

    @discardableResult
    static func update(id: UUID, text: String) -> Bool {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        var facts = load()
        guard let index = facts.firstIndex(where: { $0.id == id }) else { return false }
        facts[index].text = String(cleaned.prefix(120))
        facts[index].updatedAt = Date()
        return save(facts)
    }

    static func remove(id: UUID) {
        var facts = load()
        facts.removeAll { $0.id == id }
        save(facts)
    }

    static func clear() {
        cached = []
        try? FileManager.default.removeItem(at: fileURL)
        for url in legacyFileURLs {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 备份恢复：只追加本地没有的 id/文本，不覆盖现有记忆
    @discardableResult
    static func merge(_ incoming: [AssistantMemoryFact]) -> Int {
        var facts = load()
        var added = 0
        for fact in incoming {
            let cleaned = fact.text
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if facts.contains(where: { $0.id == fact.id || $0.text.caseInsensitiveCompare(cleaned) == .orderedSame }) {
                continue
            }
            var entry = fact
            entry.text = String(cleaned.prefix(120))
            facts.append(entry)
            added += 1
        }
        guard added > 0 else { return 0 }
        while facts.count > storageLimit {
            if let index = facts.firstIndex(where: { $0.layer == .recentFocus && !$0.pinned }) {
                facts.remove(at: index)
            } else {
                facts.removeFirst()
            }
        }
        save(facts)
        return added
    }

    /// 拼进提示词的内容：三层分开放，长期优先，近期次之，规律再次
    static func promptContext() -> String {
        let facts = load().filter { !$0.isExpired && !$0.isLegacyDislike }
        guard !facts.isEmpty else { return "" }

        var lines: [String] = []
        var remaining = promptLimit

        for layer in AssistantMemoryFact.Layer.allCases {
            let layerFacts = facts
                .filter { $0.layer == layer }
                .sorted { lhs, rhs in
                    if lhs.pinned != rhs.pinned { return lhs.pinned }
                    return lhs.lastTouched > rhs.lastTouched
                }
            guard !layerFacts.isEmpty else { continue }
            let picked = layerFacts.prefix(min(remaining, promptPerLayerLimit))
            remaining -= picked.count
            guard !picked.isEmpty else { continue }
            lines.append("【\(layer.title)】")
            lines.append(contentsOf: picked.map { "- \($0.text)" })
            if remaining <= 0 { break }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - 按话题召回

    /// 把当前输入切成检索词：ASCII 词 + 中文 2-gram，过滤「我 / 的 / 帮我」这类无信息量词
    nonisolated static func tokens(from query: String) -> [String] {
        let lowered = query.lowercased()
        var chunks: [String] = []
        var current = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.append(Character(scalar))
            } else if !current.isEmpty {
                chunks.append(current)
                current = ""
            }
        }
        if !current.isEmpty { chunks.append(current) }

        let stopwords: Set<String> = [
            "的", "了", "我", "你", "他", "她", "是", "在", "有", "和", "就", "都", "也",
            "吗", "呢", "吧", "啊", "这", "那", "什么", "怎么", "帮", "帮我", "一下", "一个",
            "可以", "能不能", "现在", "今天", "最近"
        ]

        var tokens: Set<String> = []
        for chunk in chunks {
            if chunk.count < 2 { continue }
            // 中文按 2-gram 切；ASCII 长词保留整词
            let isASCII = chunk.unicodeScalars.allSatisfy { $0.isASCII }
            if isASCII {
                if chunk.count >= 2, !stopwords.contains(chunk) { tokens.insert(chunk) }
            } else {
                let scalars = Array(chunk)
                if scalars.count == 2 {
                    if !stopwords.contains(chunk) { tokens.insert(chunk) }
                } else {
                    for index in 0..<(scalars.count - 1) {
                        let gram = String(scalars[index...index + 1])
                        if !stopwords.contains(gram) { tokens.insert(gram) }
                    }
                }
            }
        }
        return Array(tokens)
    }

    /// 单条记忆与当前话题的相关度：关键词命中为主，置顶 / 长期偏好 / 新鲜度加权
    nonisolated static func relevanceScore(
        fact: AssistantMemoryFact,
        queryTokens: [String],
        now: Date = Date()
    ) -> Double {
        var score = 0.0
        switch fact.layer {
        case .longTerm: score += 0.6
        case .recentFocus: score += 0.4
        case .patterns: score += 0.3
        }
        if fact.pinned { score += 3.0 }
        if now.timeIntervalSince(fact.lastTouched) < 7 * 24 * 3600 { score += 0.3 }

        let text = fact.text.lowercased()
        let layerTitle = fact.layer.title
        for token in queryTokens where token.count >= 2 {
            if text.contains(token) {
                score += token.count >= 4 ? 2.5 : 2.0
            }
            if layerTitle.contains(token) || fact.kind.title.contains(token) {
                score += 0.3
            }
        }
        return score
    }

    /// 纯排序：置顶优先，其余按相关度与更新时间（可在单测里直接构造事实验证）
    nonisolated static func rank(
        facts: [AssistantMemoryFact],
        query: String,
        limit: Int,
        now: Date = Date()
    ) -> [AssistantMemoryFact] {
        guard limit > 0 else { return [] }
        let active = facts.filter { !$0.isExpired }
        let tokens = tokens(from: query)
        let scored = active
            .map { (fact: $0, score: relevanceScore(fact: $0, queryTokens: tokens, now: now)) }
            .sorted { lhs, rhs in
                if lhs.fact.pinned != rhs.fact.pinned { return lhs.fact.pinned }
                if abs(lhs.score - rhs.score) > 0.000_1 { return lhs.score > rhs.score }
                return lhs.fact.lastTouched > rhs.fact.lastTouched
            }
            .map { $0.fact }

        var result: [AssistantMemoryFact] = []
        var seen = Set<UUID>()
        // 置顶记忆永远先带上
        for fact in scored where fact.pinned && result.count < min(limit, 2) {
            if seen.insert(fact.id).inserted { result.append(fact) }
        }
        for fact in scored where result.count < limit {
            if seen.insert(fact.id).inserted { result.append(fact) }
        }
        return result
    }

    /// 当前输入 + AskContext 相关度最高的几条记忆，供 prompt 自然引用
    static func relevantFacts(for query: String, limit: Int = 5) -> [AssistantMemoryFact] {
        rank(facts: load(), query: query, limit: limit)
    }

    static func facts(in layer: AssistantMemoryFact.Layer) -> [AssistantMemoryFact] {
        load()
            .filter { $0.layer == layer }
            .sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned { return lhs.pinned }
                return lhs.lastTouched > rhs.lastTouched
            }
    }

    @discardableResult
    private static func save(_ facts: [AssistantMemoryFact]) -> Bool {
        cached = facts
        do {
            let data = try JSONEncoder().encode(facts)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            AppLog.error("记忆保存失败：\(error.localizedDescription)")
            return false
        }
    }
}