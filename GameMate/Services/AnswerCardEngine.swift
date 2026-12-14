import Foundation

/// 今天页顶部答案卡的候选。纯数据 + 纯函数，方便单测。
struct AnswerCandidate: Identifiable, Equatable {
    enum Action: Equatable {
        /// 直接把这条待办标为完成（4 秒内可撤销）
        case completeTodo(UUID)
        /// 打开主动消息中心
        case openProactive
        /// 记一笔（今天 / 小胜）
        case captureDiary
    }

    /// 这条候选来自哪一层。四端（答案卡 / 仪式 / 小组件 / Siri）靠它对齐决策来源。
    enum Source: String, Equatable {
        case overdueTodo
        case todayTodo
        case proactive
        case diary
        case empty
    }

    let id: String
    let title: String
    let reason: String
    let actionTitle: String
    let action: Action
    let icon: String
    /// 待办候选的完成态；软事项（日记 / 空状态）恒为 false，由 OneThingManualDoneStore 补记。
    var done: Bool = false
    var source: Source = .empty
    var updatedAt: Date = .distantPast
}

struct AnswerCardInput {
    var todos: [TodoItem]
    var hasDiaryToday: Bool
    var proactive: [ProactiveMessage]
    var now: Date
}

/// 早间仪式「开始」之后落到今天页的接力态（对应评测 §2.1 的去重）。
/// 仪式卡展示的候选 ID 与点击时处理的是同一条，所以这里只按 ID 接力，
/// 不会因为排序变化去完成另一条待办。
struct AnswerCardHandoff: Equatable {
    var candidateID: String
    var title: String
    var startedAt: Date
    /// 接力态最多留 2 小时，跨过「做完再回来」的节奏就自然消失
    var lifetime: TimeInterval = 2 * 3600
}

/// 一屏一决策：从本地已有数据里挑出「现在最值得做」的一项。
/// 优先级：逾期待办 → 今天到期待办 → 4 小时内的主动消息 → 今天还没写日记 → 空状态。
enum AnswerCardEngine {
    /// 完全没有安排时的占位候选 ID（仪式卡这时才用 fallback）
    static let emptyCandidateID = OneThingEngine.emptyCandidateID
    /// 接力态候选的 id 前缀
    static let handoffPrefix = "ritual-started-"

    /// 仪式里点了「开始」的那一条：落到今天页不再原样重复同一句 reason，
    /// 换成「正在做：X」的紧凑跟进态；那条已经不在候选里（做完了/被撤下）就返回 nil。
    static func handoffCandidate(
        _ handoff: AnswerCardHandoff?,
        candidates: [AnswerCandidate],
        now: Date = Date()
    ) -> AnswerCandidate? {
        guard let handoff else { return nil }
        let elapsed = now.timeIntervalSince(handoff.startedAt)
        guard elapsed >= 0, elapsed <= handoff.lifetime else { return nil }
        guard let source = candidates.first(where: { $0.id == handoff.candidateID }) else { return nil }

        var actionTitle = source.actionTitle
        if case .completeTodo(_) = source.action { actionTitle = "做完了" }
        return AnswerCandidate(
            id: handoffPrefix + source.id,
            title: "正在做：\(source.title)",
            reason: "刚才在仪式里点了开始，做完回我一声就行。",
            actionTitle: actionTitle,
            action: source.action,
            icon: source.icon,
            done: source.done,
            source: source.source,
            updatedAt: now
        )
    }

    /// 今天页真正展示的顺序：接力态排最前，其余候选里去掉已经接力过的那一条。
    static func displayCandidates(
        _ handoff: AnswerCardHandoff?,
        candidates: [AnswerCandidate],
        now: Date = Date()
    ) -> [AnswerCandidate] {
        guard let handoff,
              let first = handoffCandidate(handoff, candidates: candidates, now: now) else {
            return candidates
        }
        return [first] + candidates.filter { $0.id != handoff.candidateID }
    }

    /// 今天真的没有可做的事：仪式卡改用 `RitualCard.fallback`（不再是死代码）。
    static func needsFallback(_ candidates: [AnswerCandidate]) -> Bool {
        candidates.isEmpty || (candidates.count == 1 && candidates[0].id == emptyCandidateID)
    }

    /// 薄适配层：候选的优先级、文案与 ID 全部由 `OneThingEngine` 决定，
    /// 这里只保留答案卡自己的接力态 / 轮换语义，四端不会各算各的。
    static func candidates(_ input: AnswerCardInput, calendar: Calendar = .current) -> [AnswerCandidate] {
        OneThingEngine.candidates(input, calendar: calendar)
    }

    /// 「换一件」：至少两个候选时切到下一条，绝不重复当前项。
    static func nextIndex(current: Int, count: Int) -> Int {
        OneThingEngine.nextIndex(current: current, count: count)
    }
}

// MARK: - 防连点

/// 主动作按钮的点击节流（对应评测 P1-11）。
/// 答案卡完成后候选会重排、同一位置立刻变成下一条的「完成」，
/// 双击就会「完成两件待办却只看到一条收据」——0.4 秒内的重复点击直接吞掉。
struct TapThrottle: Equatable {
    static let interval: TimeInterval = 0.4

    private(set) var lastAcceptedAt: Date?

    /// 这一次点击是否放行；放行时会顺带记下时刻。
    mutating func accept(at now: Date = Date()) -> Bool {
        if let lastAcceptedAt,
           now.timeIntervalSince(lastAcceptedAt) < Self.interval {
            return false
        }
        lastAcceptedAt = now
        return true
    }

    mutating func reset() {
        lastAcceptedAt = nil
    }
}
