import Foundation

/// 统一记忆事实：把长期偏好、近期惦记、行为规律、用户规则、对话摘要
/// 收成同一条可读写、可分层的记录。
struct MemoryFact: Codable, Identifiable, Hashable {
    /// 五层记忆。`order` 同时决定 `promptContext` 的拼接顺序。
    enum Layer: String, Codable, CaseIterable, Identifiable {
        case rule
        case profile
        case recent
        case pattern
        case summary

        var id: String { rawValue }

        var title: String {
            switch self {
            case .rule: return "我的规则"
            case .profile: return "长期偏好"
            case .recent: return "近期惦记"
            case .pattern: return "行为规律"
            case .summary: return "对话摘要"
            }
        }

        var symbol: String {
            switch self {
            case .rule: return "checklist"
            case .profile: return "bookmark"
            case .recent: return "clock.arrow.circlepath"
            case .pattern: return "chart.bar.xaxis"
            case .summary: return "text.quote"
            }
        }

        var order: Int {
            switch self {
            case .rule: return 0
            case .profile: return 1
            case .recent: return 2
            case .pattern: return 3
            case .summary: return 4
            }
        }

        /// 同 key 冲突时的优先级：规则 > 行为规律 > 长期偏好。
        var conflictPriority: Int {
            switch self {
            case .rule: return 3
            case .pattern: return 2
            case .profile: return 1
            case .recent, .summary: return 0
            }
        }
    }

    var id: UUID
    var layer: Layer
    var key: String
    var text: String
    var source: String
    var createdAt: Date
    var updatedAt: Date
    var confidence: Double
    var hidden: Bool
    var userEditable: Bool
    /// 视图排序沿用旧记忆页的「置顶优先」，不属于统一契约的必需字段。
    var pinned: Bool = false
    var expiresAt: Date? = nil

    var isExpired: Bool {
        guard !pinned, let expiresAt else { return false }
        return expiresAt < Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, layer, key, text, source, createdAt, updatedAt
        case confidence, hidden, userEditable, pinned, expiresAt
    }

    init(
        id: UUID = UUID(),
        layer: Layer,
        key: String,
        text: String,
        source: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        confidence: Double = 0.5,
        hidden: Bool = false,
        userEditable: Bool = true,
        pinned: Bool = false,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.layer = layer
        self.key = key
        self.text = text
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.confidence = confidence
        self.hidden = hidden
        self.userEditable = userEditable
        self.pinned = pinned
        self.expiresAt = expiresAt
    }

    /// 逐字段兜底：后续加字段时旧状态文件仍能读入。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        layer = try container.decodeIfPresent(Layer.self, forKey: .layer) ?? .profile
        key = try container.decodeIfPresent(String.self, forKey: .key) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        confidence = try container.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.5
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        userEditable = try container.decodeIfPresent(Bool.self, forKey: .userEditable) ?? true
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
    }
}

/// 记忆的唯一门面。
///
/// 五套来源仍然是各自的存储实现：
/// - `AssistantMemory`：长期偏好 / 近期惦记 / 行为规律；
/// - `UserRuleStore`：用户明确立下的规则；
/// - `OpenLoopStore`：未闭环话题；
/// - `ConversationRecap`：对话摘要文本（由调用方写入 `summary` 层）。
///
/// 这里做三件事：统一读取、按 key 去重、按层拼提示词。读取时实时聚合底层数据，
/// 所以备份恢复、撤销收据、每日一问等旧写入点不需要迁移也能被看到。
///
/// 知识库不属于上面五套记忆：它只通过 `searchKnowledge` 按需检索，
/// 不进入 `promptContext` 的常驻事实。
@MainActor
final class MemoryHub {
    static let shared = MemoryHub()

    /// 落盘文件名（相对 `Application Support/`）
    static let fileName = "memory_hub_v1.json"

    /// 摘要层保留条数，避免无上限增长。
    private static let summaryLimit = 10
    /// 近期层只纳入 7 天内还有更新的未闭环。
    static let recentWindow: TimeInterval = 7 * 24 * 3600

    private struct State: Codable {
        var version: Int = 1
        var migrated: Bool = false
        var hiddenDislikeIDs: [UUID] = []
        /// 记忆 / 规则本身没有 source 字段，写入来源单独记在这里。
        var sourceOverrides: [String: String] = [:]
        var summaries: [MemoryFact] = []

        init() {}

        private enum CodingKeys: String, CodingKey {
            case version, migrated, hiddenDislikeIDs, sourceOverrides, summaries
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            migrated = try container.decodeIfPresent(Bool.self, forKey: .migrated) ?? false
            hiddenDislikeIDs = try container.decodeIfPresent([UUID].self, forKey: .hiddenDislikeIDs) ?? []
            sourceOverrides = try container.decodeIfPresent([String: String].self, forKey: .sourceOverrides) ?? [:]
            summaries = try container.decodeIfPresent([MemoryFact].self, forKey: .summaries) ?? []
        }
    }

    private let fileURL: URL
    private let ruleStore: UserRuleStore
    private let openLoopStore: OpenLoopStore
    private let knowledgeStore: KnowledgeBaseStore
    private var cachedState: State?

    init(
        fileURL: URL? = nil,
        rules: UserRuleStore? = nil,
        openLoops: OpenLoopStore? = nil,
        knowledge: KnowledgeBaseStore = .shared
    ) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            self.fileURL = base.appendingPathComponent(Self.fileName)
        }
        self.ruleStore = rules ?? UserRuleStore.shared
        self.openLoopStore = openLoops ?? OpenLoopStore.shared
        self.knowledgeStore = knowledge
    }

    // MARK: - 读取

    /// 统一读取。默认只返回可见事实；冲突中被压低的低优先级事实需要
    /// `includeHidden: true` 才能看到。
    func facts(
        layers: Set<MemoryFact.Layer> = Set(MemoryFact.Layer.allCases),
        limit: Int? = nil,
        includeHidden: Bool = false,
        now: Date = Date()
    ) -> [MemoryFact] {
        let wanted = layers.isEmpty ? Set(MemoryFact.Layer.allCases) : layers
        var result = aggregate(now: now)
            .filter { wanted.contains($0.layer) && (includeHidden || !$0.hidden) }

        result.sort { lhs, rhs in
            if lhs.layer.order != rhs.layer.order { return lhs.layer.order < rhs.layer.order }
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.key < rhs.key
        }

        if let limit {
            result = Array(result.prefix(max(0, limit)))
        }
        return result
    }

    /// 记忆页使用的旧结构视图：三层记忆、已排除 `dislike:` 与冲突隐藏项。
    /// 保留 `AssistantMemoryFact` 是为了页面文案、编辑器和排序完全不变。
    func memoryFacts(now: Date = Date()) -> [AssistantMemoryFact] {
        let hidden = hiddenAssistantMemoryIDs(now: now)
        return AssistantMemory.load().filter { !hidden.contains($0.id) }
    }

    /// 用户规则列表（含停用项），供「我的规则」页读取。
    var rules: [UserRule] { ruleStore.rules }

    var enabledRuleCount: Int { ruleStore.enabledCount }

    /// 旧规则区块逐字不变；没有启用规则时为空串。
    var rulePromptFragment: String { ruleStore.promptFragment }

    /// 记忆页的三层区块，逐字对齐旧 `AssistantMemory.promptContext()`。
    func memoryPromptContext(now: Date = Date()) -> String {
        let hidden = hiddenAssistantMemoryIDs(now: now)
        let facts = AssistantMemory.load().filter { !$0.isExpired && !hidden.contains($0.id) }
        guard !facts.isEmpty else { return "" }

        var lines: [String] = []
        var remaining = AssistantMemory.promptLimit

        for layer in AssistantMemoryFact.Layer.allCases {
            let layerFacts = facts
                .filter { $0.layer == layer }
                .sorted { lhs, rhs in
                    if lhs.pinned != rhs.pinned { return lhs.pinned }
                    return lhs.lastTouched > rhs.lastTouched
                }
            guard !layerFacts.isEmpty else { continue }
            let picked = layerFacts.prefix(min(remaining, AssistantMemory.promptPerLayerLimit))
            remaining -= picked.count
            guard !picked.isEmpty else { continue }
            lines.append("【\(layer.title)】")
            lines.append(contentsOf: picked.map { "- \($0.text)" })
            if remaining <= 0 { break }
        }

        return lines.joined(separator: "\n")
    }

    /// 按话题召回，排序口径与旧实现完全一致。
    func relevantFacts(for query: String, limit: Int = 5, now: Date = Date()) -> [AssistantMemoryFact] {
        let hidden = hiddenAssistantMemoryIDs(now: now)
        let facts = AssistantMemory.load().filter { !hidden.contains($0.id) }
        return AssistantMemory.rank(facts: facts, query: query, limit: limit, now: now)
    }

    // MARK: - 知识库（按需检索）

    /// 资料库检索的唯一门面：直接委托 `KnowledgeBaseStore`，不复制、不重建索引。
    ///
    /// 知识库是**按需检索**：只有模型或用户主动查询时才读片段，
    /// 不进入 `promptContext` 的常驻事实，避免每轮对话都把片段塞进提示词。
    func searchKnowledge(
        query: String,
        limit: Int = 5,
        kinds: Set<KnowledgeSourceKind> = []
    ) async -> [KnowledgeHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let safeLimit = min(max(limit, 1), 50)
        // `store.search` 自己就在串行队列上异步执行，不再需要额外的 Task.detached。
        return (try? await knowledgeStore.search(trimmed, limit: safeLimit, kinds: kinds)) ?? []
    }

    /// 资料库总量。库打不开或还没建时返回空统计，不抛错、不崩。
    func knowledgeStatistics() async -> KnowledgeStatistics {
        (try? await knowledgeStore.statistics()) ?? KnowledgeStatistics()
    }

    /// 固定顺序：规则 → 长期偏好 → 近期惦记 → 行为规律 → 对话摘要。
    /// 注意：`AssistantViewModel` 为了保持提示词逐字不变，仍分别使用
    /// `rulePromptFragment` 与 `memoryPromptContext(now:)`，把两部分放在旧位置。
    func promptContext(now: Date = Date()) -> String {
        var blocks: [String] = []

        let ruleBlock = rulePromptFragment
        if !ruleBlock.isEmpty { blocks.append(ruleBlock) }

        let memoryBlock = memoryPromptContext(now: now)
        if !memoryBlock.isEmpty { blocks.append(memoryBlock) }

        let summaryBlock = summaryPromptContext()
        if !summaryBlock.isEmpty { blocks.append(summaryBlock) }

        return blocks.joined(separator: "\n\n")
    }

    // MARK: - 写入

    /// 写入一条事实。记忆 / 规则落到原存储；摘要留在 Hub 自己的状态里。
    /// 记忆层按 `key` 去重并保留最新文本；规则按正文去重。
    @discardableResult
    func remember(
        _ text: String,
        layer: MemoryFact.Layer,
        source: String,
        key: String? = nil,
        kind: AssistantMemoryFact.Kind? = nil,
        now: Date = Date()
    ) -> MemoryFact? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 记忆会被拼进 system prompt，压成单行（沿用旧 AssistantMemory.add 的做法）；
        // 规则和摘要保留内部换行，避免改变用户在「我的规则」里看到的正文。
        let cleaned: String
        switch layer {
        case .profile, .recent, .pattern:
            cleaned = normalizedText(text)
        case .rule, .summary:
            cleaned = trimmed
        }
        migrateIfNeeded()

        switch layer {
        case .profile, .recent, .pattern:
            guard let memoryLayer = layer.memoryLayer else { return nil }
            let resolvedKind = kind ?? defaultKind(for: layer)
            let before = Set(AssistantMemory.load().map(\.id))
            guard AssistantMemory.add(cleaned, kind: resolvedKind, key: key, layer: memoryLayer) else {
                return nil
            }
            let loaded = AssistantMemory.load()
            let wantedKey = normalizedKey(key ?? "")
            let match = loaded.first { !before.contains($0.id) }
                ?? (wantedKey.isEmpty ? nil : loaded.first { normalizedKey($0.key ?? "") == wantedKey })
                ?? loaded.first { $0.text.caseInsensitiveCompare(String(cleaned.prefix(120))) == .orderedSame }
            guard let match else { return nil }

            var state = loadState()
            state.sourceOverrides[match.id.uuidString] = source
            saveState(state)
            return makeFact(match, state: state)

        case .rule:
            // 规则的正文就是它的 key；旧 key 格式（记忆自己的 key）不受影响。
            guard let rule = ruleStore.add(cleaned, now: now) else { return nil }
            var state = loadState()
            state.sourceOverrides[rule.id.uuidString] = source
            saveState(state)
            return makeFact(rule, state: state)

        case .summary:
            var state = loadState()
            let resolvedKey = normalizedKey(key ?? "conversation-recap")
            if let index = state.summaries.firstIndex(where: { normalizedKey($0.key) == resolvedKey }) {
                if state.summaries[index].text == cleaned {
                    return state.summaries[index]
                }
                state.summaries[index].text = cleaned
                state.summaries[index].updatedAt = now
                state.summaries[index].source = source
                let fact = state.summaries[index]
                saveState(state)
                return fact
            }

            let fact = MemoryFact(
                layer: .summary,
                key: resolvedKey,
                text: cleaned,
                source: source,
                createdAt: now,
                updatedAt: now,
                confidence: 0.8,
                hidden: false,
                userEditable: false
            )
            state.summaries.append(fact)
            if state.summaries.count > Self.summaryLimit {
                state.summaries.removeFirst(state.summaries.count - Self.summaryLimit)
            }
            saveState(state)
            return fact
        }
    }

    /// 长对话前情提要不进入旧提示词，只作为可读取的 `summary` 层保存。
    @discardableResult
    func rememberSummary(_ text: String, key: String = "conversation-recap", now: Date = Date()) -> MemoryFact? {
        remember(text, layer: .summary, source: "conversation-recap", key: key, now: now)
    }

    // MARK: - 删除

    /// 删除一条。按 id 找到归属存储后删除，返回是否真的删到了。
    @discardableResult
    func forget(id: UUID, now: Date = Date()) -> Bool {
        migrateIfNeeded()
        guard let fact = aggregate(now: now).first(where: { $0.id == id }) else { return false }

        switch fact.layer {
        case .rule:
            guard ruleStore.rules.contains(where: { $0.id == id }) else { return false }
            ruleStore.remove(id: id)
        case .summary:
            var state = loadState()
            let before = state.summaries.count
            state.summaries.removeAll { $0.id == id }
            guard state.summaries.count != before else { return false }
            state.sourceOverrides.removeValue(forKey: id.uuidString)
            saveState(state)
        case .profile, .recent, .pattern:
            if openLoopStore.allLoops().contains(where: { $0.id == id }) {
                openLoopStore.dismiss(id: id, at: now)
            } else {
                guard AssistantMemory.load().contains(where: { $0.id == id }) else { return false }
                AssistantMemory.remove(id: id)
            }
        }

        var state = loadState()
        state.sourceOverrides.removeValue(forKey: id.uuidString)
        saveState(state)
        return true
    }

    /// 删除整层。返回删除条数。`recent` 只删记忆层，未闭环属于系统数据，不在这里清。
    @discardableResult
    func forgetAll(layer: MemoryFact.Layer) -> Int {
        migrateIfNeeded()

        switch layer {
        case .rule:
            let count = ruleStore.rules.count
            ruleStore.clear()
            return count
        case .summary:
            var state = loadState()
            let count = state.summaries.count
            state.summaries = []
            saveState(state)
            return count
        case .profile, .recent, .pattern:
            guard let memoryLayer = layer.memoryLayer else { return 0 }
            let targets = AssistantMemory.load().filter { $0.layer == memoryLayer }
            for fact in targets {
                AssistantMemory.remove(id: fact.id)
            }
            var state = loadState()
            for fact in targets {
                state.sourceOverrides.removeValue(forKey: fact.id.uuidString)
            }
            saveState(state)
            return targets.count
        }
    }

    // MARK: - 迁移

    /// 首次迁移：把旧记忆里的 `dislike:` 负向关键词标记为隐藏，并写入版本标记。
    /// 数据本身不复制——读取是实时聚合的，所以重复调用不会产生重复事实。
    /// 返回是否真的执行了迁移。
    @discardableResult
    func migrateIfNeeded() -> Bool {
        var state = loadState()
        guard !state.migrated else { return false }
        state.hiddenDislikeIDs = AssistantMemory.load()
            .filter(\.isLegacyDislike)
            .map(\.id)
        state.migrated = true
        saveState(state)
        return true
    }

    /// 测试 / 备份重置用：只清 Hub 自己的状态，不碰底层记忆。
    func reset() {
        cachedState = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// 备份恢复后用：文件已被替换，清掉内存缓存并重新读盘（不删除文件）。
    func reloadFromDisk() {
        cachedState = nil
        _ = loadState()
    }

    // MARK: - 规则透传

    func setRuleEnabled(_ enabled: Bool, id: UUID) {
        ruleStore.setEnabled(enabled, id: id)
    }

    func removeRules(atOffsets offsets: IndexSet) {
        let ids = offsets.compactMap { index -> UUID? in
            guard ruleStore.rules.indices.contains(index) else { return nil }
            return ruleStore.rules[index].id
        }
        for id in ids {
            forget(id: id)
        }
    }

    // MARK: - 记忆页透传（编辑 / 置顶 / 升级）

    @discardableResult
    func addMemory(
        _ text: String,
        kind: AssistantMemoryFact.Kind,
        layer: AssistantMemoryFact.Layer
    ) -> Bool {
        let hubLayer: MemoryFact.Layer
        switch layer {
        case .longTerm: hubLayer = .profile
        case .recentFocus: hubLayer = .recent
        case .patterns: hubLayer = .pattern
        }
        return remember(text, layer: hubLayer, source: "manual", kind: kind) != nil
    }

    @discardableResult
    func updateMemory(id: UUID, text: String) -> Bool {
        AssistantMemory.update(id: id, text: text)
    }

    @discardableResult
    func setPinned(id: UUID, pinned: Bool) -> Bool {
        AssistantMemory.setPinned(id: id, pinned: pinned)
    }

    @discardableResult
    func promoteToLongTerm(id: UUID) -> Bool {
        AssistantMemory.promoteToLongTerm(id: id)
    }

    // MARK: - 聚合

    private func aggregate(now: Date) -> [MemoryFact] {
        migrateIfNeeded()
        let state = loadState()
        var facts: [MemoryFact] = []

        for fact in AssistantMemory.load() where !fact.isExpired {
            facts.append(makeFact(fact, state: state))
        }

        for rule in ruleStore.rules {
            facts.append(makeFact(rule, state: state))
        }

        let cutoff = now.addingTimeInterval(-Self.recentWindow)
        for loop in openLoopStore.openLoops() where (loop.updatedAt ?? loop.createdAt) >= cutoff {
            facts.append(makeFact(loop))
        }

        facts.append(contentsOf: state.summaries)
        applyConflicts(&facts)
        return facts
    }

    private func hiddenAssistantMemoryIDs(now: Date) -> Set<UUID> {
        Set(
            aggregate(now: now)
                .filter { $0.hidden && ($0.layer == .profile || $0.layer == .recent || $0.layer == .pattern) }
                .map(\.id)
        )
    }

    private func summaryPromptContext() -> String {
        let summaries = loadState().summaries
            .filter { !$0.hidden && !$0.isExpired }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(3)
        guard !summaries.isEmpty else { return "" }
        let lines = ["【\(MemoryFact.Layer.summary.title)】"]
            + summaries.map { "- \($0.text)" }
        return lines.joined(separator: "\n")
    }

    /// rule > pattern > profile：同 key 时保留高优先级，其余标记 hidden。
    /// 已隐藏（例如停用规则、dislike）的事实不参与冲突，避免它们反过来压住可见事实。
    private func applyConflicts(_ facts: inout [MemoryFact]) {
        var groups: [String: [Int]] = [:]
        for (index, fact) in facts.enumerated() {
            let key = normalizedKey(fact.key)
            guard !key.isEmpty, !fact.hidden, fact.layer.conflictPriority > 0 else { continue }
            groups[key, default: []].append(index)
        }

        for indices in groups.values where indices.count > 1 {
            let winner = indices.max { lhs, rhs in
                let left = facts[lhs]
                let right = facts[rhs]
                if left.layer.conflictPriority != right.layer.conflictPriority {
                    return left.layer.conflictPriority < right.layer.conflictPriority
                }
                if left.updatedAt != right.updatedAt { return left.updatedAt < right.updatedAt }
                return left.id.uuidString < right.id.uuidString
            }
            guard let winner else { continue }
            for index in indices where index != winner {
                facts[index].hidden = true
            }
        }
    }

    private func makeFact(_ fact: AssistantMemoryFact, state: State) -> MemoryFact {
        MemoryFact(
            id: fact.id,
            layer: fact.layer.hubLayer,
            key: normalizedKey(fact.key ?? "assistant-memory:\(fact.id.uuidString)"),
            text: fact.text,
            source: state.sourceOverrides[fact.id.uuidString] ?? "assistant-memory",
            createdAt: fact.createdAt,
            updatedAt: fact.lastTouched,
            confidence: fact.pinned ? 1.0 : 0.8,
            hidden: fact.isLegacyDislike || state.hiddenDislikeIDs.contains(fact.id),
            userEditable: true,
            pinned: fact.pinned,
            expiresAt: fact.expiresAt
        )
    }

    private func makeFact(_ rule: UserRule, state: State) -> MemoryFact {
        MemoryFact(
            id: rule.id,
            layer: .rule,
            key: normalizedKey(rule.displayText),
            text: rule.displayText,
            source: state.sourceOverrides[rule.id.uuidString] ?? "user-rule",
            createdAt: rule.createdAt,
            updatedAt: rule.createdAt,
            confidence: 1.0,
            hidden: !rule.enabled,
            userEditable: true
        )
    }

    private func makeFact(_ loop: OpenLoop) -> MemoryFact {
        let key = loop.topicKey.isEmpty
            ? "open-loop:\(loop.id.uuidString)"
            : "open-loop:\(normalizedKey(loop.topicKey))"
        return MemoryFact(
            id: loop.id,
            layer: .recent,
            key: key,
            text: loop.content,
            source: "open-loop",
            createdAt: loop.createdAt,
            updatedAt: loop.updatedAt ?? loop.createdAt,
            confidence: 0.7,
            hidden: false,
            userEditable: false
        )
    }

    private func defaultKind(for layer: MemoryFact.Layer) -> AssistantMemoryFact.Kind {
        switch layer {
        case .profile: return .preference
        case .recent, .pattern: return .event
        case .rule, .summary: return .event
        }
    }

    private func normalizedText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedKey(_ key: String) -> String {
        key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - 状态落盘

    private func loadState() -> State {
        if let cachedState { return cachedState }
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(State.self, from: data) else {
            let state = State()
            cachedState = state
            return state
        }
        cachedState = state
        return state
    }

    private func saveState(_ state: State) {
        cachedState = state
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("记忆门面保存失败：\(error.localizedDescription)")
        }
    }
}

private extension AssistantMemoryFact.Layer {
    var hubLayer: MemoryFact.Layer {
        switch self {
        case .longTerm: return .profile
        case .recentFocus: return .recent
        case .patterns: return .pattern
        }
    }
}

private extension MemoryFact.Layer {
    var memoryLayer: AssistantMemoryFact.Layer? {
        switch self {
        case .profile: return .longTerm
        case .recent: return .recentFocus
        case .pattern: return .patterns
        case .rule, .summary: return nil
        }
    }
}