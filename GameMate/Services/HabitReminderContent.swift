import Foundation

/// 生成三时段通知时能拿到的本地数据快照。
/// 只放已经存在的本地信号，缺数据时明确降级，不编造事项。
struct HabitReminderSnapshot: Equatable {
    var overdueCount: Int = 0
    var dueTodayCount: Int = 0
    var activeTodoCount: Int = 0
    var firstTodayTodoTitle: String?
    var nextProactiveTitle: String?
    var steps: Int = 0
    var completedToday: Int = 0
    var musicTitle: String?
    var topModuleName: String?
    var topModuleMinutes: Int?
    var hasDiaryToday: Bool = false
    var conversationLine: String?
}

struct HabitReminderContent: Equatable {
    enum Source: String, Equatable {
        /// 有真实本地数据
        case data
        /// 没有可用数据时的一句诚实提示
        case fallback
        /// 午间状态提问，不需要额外数据
        case question
    }

    var title: String
    var body: String
    /// 夜间微日记草稿；归档动作直接用它，保证通知里看到的和收进足迹的一致
    var draft: String?
    var source: Source
}

/// 纯函数：所有文案只依赖快照，方便单测。
enum HabitReminderContentBuilder {
    static func content(
        for slot: HabitReminderSlot,
        snapshot: HabitReminderSnapshot,
        futureDay: Bool = false
    ) -> HabitReminderContent? {
        // 预排未来几天时，那天的步数/日记还不存在：给不含当天数字的占位文案，
        // 绝不用今天的真实数据冒充明天的。
        if futureDay {
            return placeholder(for: slot)
        }
        switch slot {
        case .morning:
            return morning(snapshot)
        case .midday:
            return midday()
        case .night:
            return night(snapshot)
        }
    }

    /// 未来日期的占位内容：只保留不会过期的事实（提问 / 引导），不含任何当天数字。
    static func placeholder(for slot: HabitReminderSlot) -> HabitReminderContent? {
        switch slot {
        case .morning:
            return HabitReminderContent(
                title: "早安简报",
                body: "早上好，点开看看今天要做什么。",
                draft: nil,
                source: .fallback
            )
        case .midday:
            return midday()
        case .night:
            return HabitReminderContent(
                title: "夜间收录",
                body: "今天过得怎么样？想记一句就点开。",
                draft: nil,
                source: .fallback
            )
        }
    }

    // MARK: - 07:30 早安简报

    static func morning(_ snapshot: HabitReminderSnapshot) -> HabitReminderContent {
        let title = "早安简报"

        if snapshot.overdueCount > 0 {
            return HabitReminderContent(
                title: title,
                body: "有 \(snapshot.overdueCount) 件事逾期了，先处理它。",
                draft: nil,
                source: .data
            )
        }
        if let first = normalized(snapshot.firstTodayTodoTitle) {
            return HabitReminderContent(
                title: title,
                body: ChineseTypography.finish(
                    "今天最关键的是「\(ChineseTypography.truncate(first, limit: 18))」。"
                ),
                draft: nil,
                source: .data
            )
        }
        if snapshot.dueTodayCount > 0 {
            return HabitReminderContent(
                title: title,
                body: "今天有 \(snapshot.dueTodayCount) 件事到期。",
                draft: nil,
                source: .data
            )
        }
        if let next = normalized(snapshot.nextProactiveTitle) {
            return HabitReminderContent(
                title: title,
                body: ChineseTypography.finish(
                    "下一件：\(ChineseTypography.truncate(next, limit: 18))。"
                ),
                draft: nil,
                source: .data
            )
        }
        if snapshot.activeTodoCount > 0 {
            return HabitReminderContent(
                title: title,
                body: "手上还有 \(snapshot.activeTodoCount) 件待办，挑一件先做？",
                draft: nil,
                source: .data
            )
        }

        // 没有安排时不假装有：给一句诚实的提示，点开今天页再记。
        return HabitReminderContent(
            title: title,
            body: "今天还没有安排，点开记一件想做的。",
            draft: nil,
            source: .fallback
        )
    }

    // MARK: - 12:30 午间状态

    static func midday() -> HabitReminderContent {
        HabitReminderContent(
            title: "午间状态",
            body: "现在感觉怎么样？累 / 还行 / 有精神。",
            draft: nil,
            source: .question
        )
    }

    // MARK: - 21:30 夜间收录

    static func night(_ snapshot: HabitReminderSnapshot) -> HabitReminderContent? {
        // 已经写过今天的日记就不再递草稿，避免同一天两次写同一件事。
        guard !snapshot.hasDiaryToday else { return nil }
        guard hasNightSignals(snapshot) else { return nil }

        let draft = nightDraft(snapshot)
        return HabitReminderContent(
            title: "夜间收录",
            body: draft,
            draft: draft,
            source: .data
        )
    }

    /// 今天有没有足够的足迹/对话可以生成草稿。
    static func hasNightSignals(_ snapshot: HabitReminderSnapshot) -> Bool {
        snapshot.steps > 0
            || snapshot.completedToday > 0
            || normalized(snapshot.musicTitle) != nil
            || normalized(snapshot.topModuleName) != nil
            || normalized(snapshot.conversationLine) != nil
    }

    /// 与「今天」页夜间草稿共用同一段文案，避免通知里和页面里说法不一样。
    static func nightDraft(_ snapshot: HabitReminderSnapshot) -> String {
        var first: String
        if snapshot.steps >= 200 {
            first = "今天走了 \(snapshot.steps) 步"
        } else if snapshot.steps > 0 {
            first = "今天只走了 \(snapshot.steps) 步，基本都在坐着"
        } else {
            first = "今天大多待在室内"
        }

        if snapshot.completedToday > 0 {
            first += "，把 \(snapshot.completedToday) 件事做掉了。"
        } else {
            first += "，没硬逼自己做事。"
        }

        let second: String
        if let music = normalized(snapshot.musicTitle) {
            second = "晚上听了会儿\(music)，脑子慢下来了。"
        } else if let module = normalized(snapshot.topModuleName) {
            if let minutes = snapshot.topModuleMinutes, minutes > 0 {
                second = "在\(module)里待了 \(minutes) 分钟，算是今天的重点。"
            } else {
                second = "今天主要在\(module)里，算是今天的重点。"
            }
        } else if let line = normalized(snapshot.conversationLine) {
            second = "今天和鲸聊到「\(line)」，算是今天的重点。"
        } else {
            second = "今天没什么特别的，也算过得踏实。"
        }

        return ChineseTypography.finish(first + second)
    }

    private static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}