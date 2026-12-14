import Foundation

/// 主动触达的来源。优先级数字越小越先占位：
/// 到期待办 > 旧三时段提醒 > 未闭环 > 简报 / 早晚仪式。
enum ProactiveSource: String, Codable, CaseIterable, Hashable {
    case todoDue
    /// 三时段提醒已下线；保留 case 只为旧账本解码，不再产生新请求。
    case threeSlotReminder
    case openLoop
    case brief
    case morningRitual
    case eveningRitual

    var priority: Int {
        switch self {
        case .todoDue: return 0
        case .threeSlotReminder: return 1
        case .openLoop: return 2
        case .brief, .morningRitual, .eveningRitual: return 3
        }
    }

    var title: String {
        switch self {
        case .todoDue: return "待办到期"
        case .threeSlotReminder: return "三时段提醒"
        case .openLoop: return "未闭环回访"
        case .brief: return "简报"
        case .morningRitual: return "早仪式"
        case .eveningRitual: return "晚仪式"
        }
    }
}

/// 一条待排程 / 待投递的主动触达。`key` 是内容去重键（通知 identifier 或业务 key）。
struct ProactiveRequest: Codable, Equatable, Hashable {
    var source: ProactiveSource
    var key: String
    var date: Date
}

/// 闸门回答：能不能发；以及为了给更高优先级让位，应该撤掉哪些已排程内容。
struct ProactiveAdmission: Equatable {
    var accepted: Bool
    var evictedKeys: [String] = []

    static let rejected = ProactiveAdmission(accepted: false)
}

/// 主动触达的时段：每段最多 1 条，23:00–07:00 静默。
enum TouchSlot: String, CaseIterable, Hashable {
    case morning
    case afternoon
    case evening
    case quiet

    static func slot(for date: Date, calendar: Calendar = .current) -> TouchSlot {
        // 静默边界统一由 QuietHours 提供（默认 23:00–07:00），这里不再自己写死。
        if QuietHours.contains(date, calendar: calendar) { return .quiet }
        let hour = calendar.component(.hour, from: date)
        if hour < 12 { return .morning }
        if hour < 18 { return .afternoon }
        if hour < QuietHours.startHour { return .evening }
        return .quiet
    }
}

/// 所有主动触达的唯一出站闸门与账本。
///
/// 规则：
/// - 全天最多 3 条；每个时段最多 1 条，来源按优先级占位；
/// - 23:00–07:00 静默，不排程、不投递；
/// - 按内容 key 去重：同一个待办 / 未闭环 / 简报同一天只发一次；
/// - 同一时段冲突时按优先级取一，同优先级按时间；
/// - 连续 3 次投递后用户没回应 → 降频到每天 1 条，持续 7 天；设置页可手动恢复。
///
/// 这里只做决策与记账，不直接发通知；各发送方仍使用原来的内容构建器与
/// 通知 identifier，保证通知文案和动作不变。
final class ProactiveBus {
    static let shared = ProactiveBus()

    static let dailyLimit = 3
    static let reducedDailyLimit = 1
    /// 连续无视后降频持续的时长。
    static let reductionDuration: TimeInterval = 7 * 24 * 3600
    static let ignoredThreshold = 3
    /// App 内主动消息发出后超过这个时长仍无回应，就记一次「被无视」。
    static let defaultIgnoreThreshold: TimeInterval = 6 * 3600
    static let defaultStorageKey = "gm.proactiveBus.v1"
    /// 旧的第二套账本；只在新版本首次加载时只读迁移降频状态，之后不再写入。
    static let legacyStorageKey = "gm.dailyTouchBudget.v1"
    static let retentionDays = 8

    struct Entry: Codable, Equatable {
        var source: ProactiveSource
        var key: String
        var date: Date
        var delivered: Bool
    }

    struct State: Codable, Equatable {
        var entries: [Entry] = []
        var consecutiveIgnored: Int = 0
        var reducedUntil: Date?
        var awaitingReplySince: Date?
        var lastSentAt: Date?
        var lastSentSource: ProactiveSource?
        /// 旧 DailyTouchBudget 的降频状态是否已经只读迁移过。
        var migratedLegacyBudget: Bool = false

        init() {}

        private enum CodingKeys: String, CodingKey {
            case entries
            case consecutiveIgnored
            case reducedUntil
            case awaitingReplySince
            case lastSentAt
            case lastSentSource
            case migratedLegacyBudget
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // 旧版本只有 entries，其余字段缺失时按默认值解码，避免升级即丢账本。
            entries = try container.decodeIfPresent([Entry].self, forKey: .entries) ?? []
            consecutiveIgnored = try container.decodeIfPresent(Int.self, forKey: .consecutiveIgnored) ?? 0
            reducedUntil = try container.decodeIfPresent(Date.self, forKey: .reducedUntil)
            awaitingReplySince = try container.decodeIfPresent(Date.self, forKey: .awaitingReplySince)
            lastSentAt = try container.decodeIfPresent(Date.self, forKey: .lastSentAt)
            lastSentSource = try container.decodeIfPresent(ProactiveSource.self, forKey: .lastSentSource)
            migratedLegacyBudget = try container.decodeIfPresent(Bool.self, forKey: .migratedLegacyBudget) ?? false
        }
    }

    /// 只读迁移用的旧状态子集。
    private struct LegacyBudgetState: Decodable {
        var reducedUntil: Date?
        var consecutiveIgnored: Int?
        var awaitingReplySince: Date?
        var lastSentAt: Date?
        var lastSentKind: String?
    }

    private let defaults: UserDefaults
    private let storageKey: String
    /// 发送方分散在主线程与待办同步任务里，读写账本时串行化，避免丢更新。
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, storageKey: String = ProactiveBus.defaultStorageKey) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    // MARK: - 纯规则（单测直接喂一天的请求）

    /// 一天内所有来源同时触发时的决策：静默过滤、key 去重、每个时段按优先级取一、
    /// 全天最多 `limit` 条（降频期传 1）。
    static func plan(
        _ requests: [ProactiveRequest],
        calendar: Calendar = .current,
        limit: Int = ProactiveBus.dailyLimit
    ) -> [ProactiveRequest] {
        var selected: [TouchSlot: ProactiveRequest] = [:]
        var usedKeys: Set<String> = []

        for request in requests {
            guard !QuietHours.contains(request.date, calendar: calendar) else { continue }
            guard !usedKeys.contains(request.key) else { continue }
            let slot = TouchSlot.slot(for: request.date, calendar: calendar)
            guard slot != .quiet else { continue }

            if let existing = selected[slot] {
                let wins = request.source.priority < existing.source.priority
                    || (request.source.priority == existing.source.priority
                        && (request.date < existing.date
                            || (request.date == existing.date && request.key < existing.key)))
                if wins { selected[slot] = request }
            } else {
                selected[slot] = request
            }
            usedKeys.insert(request.key)
        }

        return selected.values
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                if lhs.source.priority != rhs.source.priority {
                    return lhs.source.priority < rhs.source.priority
                }
                return lhs.key < rhs.key
            }
            .prefix(limit)
            .map { $0 }
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        QuietHours.contains(date, calendar: calendar)
    }

    // MARK: - 运行时闸门

    /// 发送 / 排程前先问这里。返回的 `evictedKeys` 需要调用方从系统通知里撤掉。
    func admit(
        _ request: ProactiveRequest,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ProactiveAdmission {
        guard !QuietHours.contains(request.date, calendar: calendar) else {
            return .rejected
        }

        lock.lock()
        defer { lock.unlock() }

        var state = load()
        prune(&state, now: now, calendar: calendar)

        guard !state.entries.contains(where: { $0.key == request.key }) else {
            return .rejected
        }

        let day = dayKey(request.date, calendar: calendar)
        let sameDay = state.entries.filter { dayKey($0.date, calendar: calendar) == day }

        let slot = TouchSlot.slot(for: request.date, calendar: calendar)
        // 已经投递出去的触达无法撤回，同一时段不再补第二条。
        guard !sameDay.contains(where: {
            $0.delivered && TouchSlot.slot(for: $0.date, calendar: calendar) == slot
        }) else {
            return .rejected
        }

        let requests = sameDay.map {
            ProactiveRequest(source: $0.source, key: $0.key, date: $0.date)
        } + [request]
        let planned = Self.plan(
            requests,
            calendar: calendar,
            limit: effectiveDailyLimit(in: state, at: request.date)
        )
        guard planned.contains(where: { $0.key == request.key }) else {
            return .rejected
        }

        let plannedKeys = Set(planned.map(\.key))
        let evicted = sameDay
            .filter { !$0.delivered && !plannedKeys.contains($0.key) }
            .map(\.key)
        return ProactiveAdmission(accepted: true, evictedKeys: evicted)
    }

    func recordScheduled(
        _ request: ProactiveRequest,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        upsert(request, delivered: false, awaitingReply: false, now: now, calendar: calendar)
    }

    /// 通知真正投递（本地通知没有送达回调，由对账层补记）。
    /// 不开始等待回应：通知层的「连续无视」由各时段自己的暂停规则负责。
    func recordDelivered(
        _ request: ProactiveRequest,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        upsert(request, delivered: true, awaitingReply: false, now: now, calendar: calendar)
    }

    /// App 内主动消息真正发出：占预算，并开始等待用户回应。
    /// 超过 `defaultIgnoreThreshold` 没回应就由 `reconcileUnanswered` 记一次无视。
    func recordSent(
        _ request: ProactiveRequest,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        upsert(request, delivered: true, awaitingReply: true, now: now, calendar: calendar)
    }

    /// 重新排程前清掉某一来源还没到点的旧记录；已投递的保留，继续占预算。
    func clearScheduled(
        source: ProactiveSource,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        prune(&state, now: now, calendar: calendar)
        let count = state.entries.count
        state.entries.removeAll { $0.source == source && !$0.delivered && $0.date > now }
        if state.entries.count != count { save(state) }
    }

    /// 撤掉被更高优先级顶替的排程记录。
    /// Bus 是唯一账本，所以移除条目后同一 key 的预算 / 时段占位也一并释放。
    func evict(keys: [String]) {
        guard !keys.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var state = load()
        let count = state.entries.count
        let targets = Set(keys)
        state.entries.removeAll { targets.contains($0.key) && !$0.delivered }
        if state.entries.count != count { save(state) }
    }

    // MARK: - 连续无视降频

    var reducedUntil: Date? {
        lock.lock()
        defer { lock.unlock() }
        return load().reducedUntil
    }

    var awaitingReplySince: Date? {
        lock.lock()
        defer { lock.unlock() }
        return load().awaitingReplySince
    }

    /// 上一条 App 内主动消息的来源，用于判断被无视的是不是 open loop。
    var lastSentSource: ProactiveSource? {
        lock.lock()
        defer { lock.unlock() }
        return load().lastSentSource
    }

    func isReduced(at date: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = load().reducedUntil else { return false }
        return until > date
    }

    /// 某天的有效上限：降频期 1 条，平时 3 条。
    func limit(at date: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let until = load().reducedUntil, until > date else { return Self.dailyLimit }
        return Self.reducedDailyLimit
    }

    func recordIgnored(at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        state.awaitingReplySince = nil
        state.lastSentSource = nil
        state.consecutiveIgnored += 1
        if state.consecutiveIgnored >= Self.ignoredThreshold {
            state.reducedUntil = date.addingTimeInterval(Self.reductionDuration)
            state.consecutiveIgnored = 0
        }
        save(state)
    }

    func recordOpened(at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        state.awaitingReplySince = nil
        state.consecutiveIgnored = 0
        save(state)
    }

    /// 设置页手动「恢复」：立刻解除降频，并清掉造成它的连续无视 / 等待回复。
    func resumeReduction(at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        guard state.reducedUntil != nil
            || state.consecutiveIgnored > 0
            || state.awaitingReplySince != nil else { return }
        state.reducedUntil = nil
        state.consecutiveIgnored = 0
        state.awaitingReplySince = nil
        save(state)
    }

    /// 上一次 App 内主动消息发出后一直没被回复：超过阈值就记一次「被无视」。
    /// 返回被无视的那条消息来源，方便回访层同步归档 open loop。
    @discardableResult
    func reconcileUnanswered(
        now: Date = Date(),
        threshold: TimeInterval = ProactiveBus.defaultIgnoreThreshold
    ) -> ProactiveSource? {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        guard let sentAt = state.awaitingReplySince,
              now.timeIntervalSince(sentAt) >= threshold,
              let source = state.lastSentSource else {
            return nil
        }

        state.awaitingReplySince = nil
        state.lastSentSource = nil
        state.consecutiveIgnored += 1
        if state.consecutiveIgnored >= Self.ignoredThreshold {
            state.reducedUntil = now.addingTimeInterval(Self.reductionDuration)
            state.consecutiveIgnored = 0
        }
        save(state)
        return source
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: Self.legacyStorageKey)
    }

    // MARK: - 内部

    private func upsert(
        _ request: ProactiveRequest,
        delivered: Bool,
        awaitingReply: Bool,
        now: Date,
        calendar: Calendar
    ) {
        lock.lock()
        defer { lock.unlock() }

        var state = load()
        prune(&state, now: now, calendar: calendar)
        if let index = state.entries.firstIndex(where: { $0.key == request.key }) {
            state.entries[index].source = request.source
            state.entries[index].date = request.date
            state.entries[index].delivered = state.entries[index].delivered || delivered
        } else {
            state.entries.append(Entry(
                source: request.source,
                key: request.key,
                date: request.date,
                delivered: delivered
            ))
        }
        if awaitingReply {
            state.lastSentAt = now
            state.lastSentSource = request.source
            state.awaitingReplySince = now
        }
        save(state)
    }

    private func effectiveDailyLimit(in state: State, at date: Date) -> Int {
        if let until = state.reducedUntil, until > date {
            return Self.reducedDailyLimit
        }
        return Self.dailyLimit
    }

    private func prune(_ state: inout State, now: Date, calendar: Calendar) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays, to: now) else {
            return
        }
        state.entries.removeAll { $0.date < cutoff }
    }

    private func dayKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private func load() -> State {
        var state: State
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(State.self, from: data) {
            state = decoded
        } else {
            state = State()
        }

        // 升级时把旧 DailyTouchBudget 的降频 / 等待回复状态只读导入一次；
        // 旧的 scheduledByDay 占位不迁移，各发送方下次 sync 会按新账本重建。
        if !state.migratedLegacyBudget, storageKey == Self.defaultStorageKey {
            state.migratedLegacyBudget = true
            if let data = defaults.data(forKey: Self.legacyStorageKey),
               let legacy = try? JSONDecoder().decode(LegacyBudgetState.self, from: data) {
                migrate(legacy, into: &state)
            }
            save(state)
        }
        return state
    }

    private func migrate(_ legacy: LegacyBudgetState, into state: inout State) {
        if state.reducedUntil == nil, let until = legacy.reducedUntil, until > Date() {
            state.reducedUntil = until
        }
        if state.consecutiveIgnored == 0 {
            state.consecutiveIgnored = legacy.consecutiveIgnored ?? 0
        }
        if state.awaitingReplySince == nil {
            state.awaitingReplySince = legacy.awaitingReplySince
        }
        if state.lastSentAt == nil {
            state.lastSentAt = legacy.lastSentAt
        }
        if state.lastSentSource == nil {
            state.lastSentSource = Self.source(forLegacyKind: legacy.lastSentKind)
        }
    }

    private static func source(forLegacyKind rawKind: String?) -> ProactiveSource? {
        switch rawKind ?? "" {
        case "openLoop": return .openLoop
        case "threeSlotReminder": return .threeSlotReminder
        case "morningBrief": return .morningRitual
        case "eveningBrief": return .eveningRitual
        case "greeting", "other": return .brief
        default: return nil
        }
    }

    private func save(_ state: State) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: storageKey)
    }
}