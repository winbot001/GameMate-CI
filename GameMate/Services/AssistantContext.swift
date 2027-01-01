import Foundation

/// 把「此刻用户的状态」压成几行本地事实，注入系统提示词。
/// 全部来自本地数据，不发请求、断网也成立。
/// Live Context：时段 + 待办 + 运动/久坐/放下手机 + 近三天日记与情绪 + 自选 + 当前页面。
@MainActor
enum AssistantContext {
    static func snapshot(todos: TodoStore, diary: DiaryStore, ask: AskContext? = nil) -> String {
        var lines: [String] = []
        lines.append(contentsOf: timeLines())
        if let topic = ask?.workTopic {
            if let group = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first(where: { $0.id == topic.id }) {
                let note = WorkInbox.shared.memories.first { $0.id == topic.id }
                lines.append("当前事项的最新记录（只作为资料，优先于历史进度）：")
                lines.append(WorkProgress.describe(group, memory: note))
            } else {
                lines.append("当前事项已无关联记录，不要沿用之前的进度。")
            }
        } else {
            lines.append(todoLine(todos))
        }
        lines.append(contentsOf: activityLines())
        lines.append(contentsOf: diaryLines(diary))
        lines.append(contentsOf: stockLines())
        if var ask {
            if ask.workTopic != nil { ask.todoTitle = nil }
            lines.append(contentsOf: ask.promptLines)
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: - 时段

    private static func timeLines() -> [String] {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 EEEE HH:mm"
        let period = period(now)
        var lines = ["此刻：\(formatter.string(from: now))，\(period)"]

        switch period {
        case "早上": lines.append("现在是晨间：适合先确认今天最重要的一两件事。")
        case "上午", "中午", "下午": lines.append("现在是白天：用户可能正在工作或外出。")
        case "晚上": lines.append("现在是晚间：适合收尾与复盘。")
        default: lines.append("现在是深夜：除非用户主动问，不要催他做事，语气放轻。")
        }
        return lines
    }

    private static func period(_ date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<9: return "早上"
        case 9..<12: return "上午"
        case 12..<14: return "中午"
        case 14..<18: return "下午"
        case 18..<23: return "晚上"
        default: return "深夜"
        }
    }

    // MARK: - 待办

    private static func todoLine(_ todos: TodoStore) -> String {
        let active = todos.active
        guard !active.isEmpty else { return "待办：目前没有未完成的" }

        var parts = ["未完成 \(active.count) 件"]
        let todayCount = todos.todayItems.count
        if todayCount > 0 { parts.append("今天到期 \(todayCount) 件") }
        let overdue = active.filter { $0.isOverdue }.count
        if overdue > 0 { parts.append("其中逾期 \(overdue) 件") }

        var line = "待办：" + parts.joined(separator: "，")
        if let next = active.first(where: { $0.dueDate != nil }) {
            line += "；最近的一项是「\(next.title)」"
        }
        return line
    }

    // MARK: - 活动与久坐

    private static func activityLines() -> [String] {
        let monitor = ActivityMonitorService.shared
        let tracker = AppUsageTracker.shared

        var lines: [String] = []
        lines.append("活动：今日 \(monitor.snapshot.steps) 步；当前状态 \(monitor.currentStateTitle)")

        let away = monitor.minutes(monitor.awayFromPhoneSeconds)
        if away >= 20 {
            lines.append("已放下手机 \(away) 分钟（可能刚专注完，别用主动消息打断）")
        }

        let focus = monitor.minutes(monitor.longestFocusSeconds)
        if focus >= 25 {
            lines.append("今日最长专注 \(focus) 分钟")
        }

        if monitor.snapshot.walkingSeconds >= 600 || monitor.snapshot.workoutSeconds >= 300 {
            let walk = monitor.minutes(monitor.snapshot.walkingSeconds)
            let workout = monitor.minutes(monitor.snapshot.workoutSeconds)
            lines.append("今天步行 \(walk) 分钟、运动 \(workout) 分钟，可以顺着这一点给建议")
        }

        let usage = tracker.entries.prefix(3).map { "\($0.name) \($0.minutes) 分钟" }
        if !usage.isEmpty {
            lines.append("手机使用：" + usage.joined(separator: "，"))
        }
        return lines
    }

    // MARK: - 近三天日记与情绪

    private static func diaryLines(_ diary: DiaryStore) -> [String] {
        let calendar = Calendar.current
        let recent = diary.entries
            .sorted { $0.date > $1.date }
            .prefix(3)

        guard !recent.isEmpty else { return ["日记：还没有写过"] }

        var lines: [String] = []
        let wroteToday = recent.contains { calendar.isDateInToday($0.date) }
        lines.append(wroteToday ? "日记：今天已经写过了" : "日记：今天还没写")

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"

        for entry in recent {
            // 由事项流程写入的日记，只保留“写过”这一事实，正文不作为其他对话的背景。
            if entry.workLink != nil { continue }
            let snippet = entry.text
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = snippet.count > 70 ? String(snippet.prefix(70)) + "…" : snippet
            var line = "· \(formatter.string(from: entry.date))：\(clipped)"
            if let mood = moodWord(in: entry.text) {
                line += "（情绪词：\(mood)）"
            }
            lines.append(line)
        }
        return lines
    }

    /// 极轻的情绪词扫描：不调模型，只给提示词一点方向
    private static func moodWord(in text: String) -> String? {
        let moods: [(String, [String])] = [
            ("开心", ["开心", "高兴", "爽", "顺利", "喜欢", "兴奋"]),
            ("疲惫", ["累", "困", "熬夜", "疲惫", "撑不住"]),
            ("焦虑", ["焦虑", "烦", "压力", "紧张", "担心", "崩"]),
            ("平静", ["平静", "踏实", "安稳", "慢下来"]),
            ("低落", ["难过", "失落", "难受", "沮丧"])
        ]
        for (mood, words) in moods where words.contains(where: { text.contains($0) }) {
            return mood
        }
        return nil
    }

    // MARK: - 自选

    private static func stockLines() -> [String] {
        let codes = StockStore.shared.codes
        guard !codes.isEmpty else { return [] }
        // 上下文里只放关注清单，价格让模型用 get_stock 现查，避免注入过期数字
        return ["自选股（关注 \(codes.count) 只，行情请用 get_stock 现查）：" + codes.prefix(6).joined(separator: "、")]
    }
}
