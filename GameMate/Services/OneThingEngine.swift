import Foundation

/// 「今天一件事」的唯一决策源。
///
/// 今天页答案卡、早晚仪式、小组件快照与 Siri 摘要都从这里取候选，
/// 保证四个出口拿到同一个 `id`、同一句话。
///
/// 优先级刻意沿用原答案卡：逾期待办 → 今天到期待办（优先级 / 截止时间）
/// → 4 小时内的主动消息 / 简报 → 今天还没写日记 → 诚实空状态。
enum OneThingEngine {
    /// 完全没有安排时的占位候选 ID（仪式卡这时才用 fallback）。
    static let emptyCandidateID = "empty"

    static func candidates(
        _ input: AnswerCardInput,
        calendar: Calendar = .current
    ) -> [AnswerCandidate] {
        var result: [AnswerCandidate] = []

        let dueItems = input.todos.compactMap { item -> (TodoItem, Date)? in
            guard !item.isDone, let due = item.dueDate else { return nil }
            return (item, due)
        }

        let overdue = dueItems
            .filter { $0.1 < input.now }
            .sorted { $0.1 < $1.1 }

        let today = dueItems
            .filter { $0.1 >= input.now && calendar.isDate($0.1, inSameDayAs: input.now) }
            .sorted { lhs, rhs in
                if lhs.0.priority.rawValue != rhs.0.priority.rawValue {
                    return lhs.0.priority.rawValue > rhs.0.priority.rawValue
                }
                return lhs.1 < rhs.1
            }

        for (item, due) in overdue {
            result.append(AnswerCandidate(
                id: "todo-\(item.id.uuidString)",
                title: item.title,
                reason: "已过截止时间（\(overdueDateText(due, now: input.now, calendar: calendar))），今天先把它收尾。",
                actionTitle: "完成",
                action: .completeTodo(item.id),
                icon: "exclamationmark.circle",
                done: false,
                source: .overdueTodo,
                updatedAt: input.now
            ))
        }

        for (item, due) in today {
            result.append(AnswerCandidate(
                id: "todo-\(item.id.uuidString)",
                title: item.title,
                reason: dueReason(due: due, now: input.now, calendar: calendar),
                actionTitle: "完成",
                action: .completeTodo(item.id),
                icon: "checklist",
                done: false,
                source: .todayTodo,
                updatedAt: input.now
            ))
        }

        if let message = input.proactive.first(where: { $0.nextRun.timeIntervalSince(input.now) <= 4 * 3600 }) {
            result.append(AnswerCandidate(
                id: "proactive-\(message.id)",
                title: message.title,
                reason: "\(timeText(message.nextRun, calendar: calendar)) · \(message.detail)",
                actionTitle: "看看",
                action: .openProactive,
                icon: message.kind.icon,
                done: false,
                source: .proactive,
                updatedAt: input.now
            ))
        }

        if !input.hasDiaryToday {
            result.append(AnswerCandidate(
                id: "diary-today",
                title: "给今天留一句",
                reason: "今天还没写日记，一句话也算。",
                actionTitle: "记一笔",
                action: .captureDiary,
                icon: "square.and.pencil",
                done: false,
                source: .diary,
                updatedAt: input.now
            ))
        }

        if result.isEmpty {
            result.append(AnswerCandidate(
                id: emptyCandidateID,
                title: "今天还没有安排",
                reason: "先记一笔，或者让鲸帮你排今天。",
                actionTitle: "记一笔",
                action: .captureDiary,
                icon: "sun.max",
                done: false,
                source: .empty,
                updatedAt: input.now
            ))
        }

        return result
    }

    /// 「换一件」：至少两个候选时切到下一条，绝不重复当前项。
    static func nextIndex(current: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let safe = ((current % count) + count) % count
        return (safe + 1) % count
    }

    private static func dueReason(due: Date, now: Date, calendar: Calendar) -> String {
        let minutes = Int((due.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 120 {
            return "还有 \(max(1, minutes)) 分钟到期。"
        }
        return "今天 \(timeText(due, calendar: calendar)) 到期。"
    }

    private static func overdueDateText(_ date: Date, now: Date, calendar: Calendar) -> String {
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(timeText(date, calendar: calendar))"
        }
        if calendar.isDate(date, inSameDayAs: now) {
            return timeText(date, calendar: calendar)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private static func timeText(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}