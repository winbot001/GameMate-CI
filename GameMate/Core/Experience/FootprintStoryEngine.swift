import Foundation

struct StoryNode: Identifiable, Equatable {
    var id: String
    var minutes: Int
    var time: String
    var text: String
    var icon: String
}

struct DayStory: Equatable {
    var title: String
    var nodes: [StoryNode]
    var steps: Int
    var focusMinutes: Int
    var phoneDownCount: Int
    var opens: Int
    var emptyText: String?
}

struct DayStoryInput {
    var day: LifeDay
    var interactions: [Date] = []
    var segments: [ActivitySegment] = []
    var completedTodos: [(title: String, at: Date)] = []
    var diary: [(title: String, at: Date)] = []
    var steps: Int = 0
    var focusSeconds: TimeInterval = 0
    var now: Date = Date()
    var calendar: Calendar = .current
}

struct WeeklyRecap: Equatable {
    var weekStartText: String
    var totalSteps: Int
    var focusMinutes: Int
    var earliestRise: String
    var latestSleep: String
    var workoutDays: Int
    var diaryDays: Int
    var title: String
    var line: String
}

/// 足迹「你这一天」卡底部的一句话摘要：用真实数据拼一句，短、不铺张，不再展示长段旁白。
enum FootprintDaySummary {
    static func line(
        movementText: String?,
        movementMinutes: Int,
        phoneDownMinutes: Int,
        completedTodoTitle: String?
    ) -> String {
        var parts: [String] = []
        if let movementText, !movementText.isEmpty, movementMinutes > 0 {
            parts.append("\(movementText) \(movementMinutes) 分钟")
        }
        if phoneDownMinutes > 0 {
            parts.append("放下手机 \(phoneDownMinutes) 分钟")
        }
        if let raw = completedTodoTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let short = raw.count > 12 ? String(raw.prefix(12)) + "…" : raw
            parts.append("完成了「\(short)」")
        }
        guard !parts.isEmpty else { return "今天还没记下什么，先走两步看看。" }
        return parts.joined(separator: "，") + "。"
    }
}

enum FootprintStoryEngine {
    static func dayStory(_ input: DayStoryInput) -> DayStory {
        let sortedInteractions = input.interactions.sorted()
        let opens = sessionCount(sortedInteractions)
        var nodes: [StoryNode] = []

        if let first = sortedInteractions.first {
            nodes.append(node(
                at: first,
                text: "打开了我，先看了一眼今天",
                icon: "iphone",
                calendar: input.calendar
            ))
        }

        if let segment = input.segments
            .filter({ ($0.kind == .walking || $0.kind == .running || $0.kind == .cycling) && $0.duration >= 300 })
            .max(by: { $0.duration < $1.duration }) {
            let minutes = Int((segment.duration / 60).rounded())
            nodes.append(node(
                at: segment.start,
                text: "\(kindText(segment.kind))，动了 \(minutes) 分钟",
                icon: segment.kind.symbol,
                calendar: input.calendar
            ))
        }

        if let todo = input.completedTodos.sorted(by: { $0.at < $1.at }).first {
            nodes.append(node(
                at: todo.at,
                text: "把「\(shorten(todo.title, limit: 14))」做掉了",
                icon: "checkmark.circle.fill",
                calendar: input.calendar
            ))
        }

        if let gap = longestGap(sortedInteractions), gap.seconds >= 20 * 60 {
            let minutes = Int((gap.seconds / 60).rounded())
            nodes.append(StoryNode(
                id: "focus-\(Int(gap.start.timeIntervalSince1970))",
                minutes: ExperienceCalendar.minutesOfDay(gap.start, calendar: input.calendar),
                time: ExperienceCalendar.timeText(gap.start, calendar: input.calendar),
                text: "到 \(ExperienceCalendar.timeText(gap.end, calendar: input.calendar))，把手机放下了 \(minutes) 分钟",
                icon: "moon.zzz"
            ))
        }

        if let entry = input.diary.sorted(by: { $0.at > $1.at }).first {
            nodes.append(node(
                at: entry.at,
                text: "写下「\(shorten(entry.title, limit: 14))」",
                icon: "book.closed.fill",
                calendar: input.calendar
            ))
        }

        if let last = sortedInteractions.last,
           let first = sortedInteractions.first,
           last.timeIntervalSince(first) >= 30 * 60 {
            nodes.append(node(
                at: last,
                text: "最后看了我一眼",
                icon: "moon.stars.fill",
                calendar: input.calendar
            ))
        }

        nodes = deduplicated(nodes).sorted { $0.minutes < $1.minutes }
        if nodes.count > 6 { nodes = Array(nodes.prefix(6)) }

        let focusMinutes = Int((input.focusSeconds / 60).rounded())
        let phoneDownCount = phoneDownCount(sortedInteractions)
        let steps = max(input.steps, input.day.steps)

        var title: String
        // 标题和空态用同一个判据：有步数或有节点就是「有内容」，
        // 不允许出现「标题写走了 9,240 步、正文写今天没什么可讲」的自相矛盾。
        let hasSubstance = !nodes.isEmpty || steps > 0
        if steps > 0 {
            title = "走了 \(ExperienceCalendar.number(steps)) 步，最长专注 \(focusMinutes) 分钟"
        } else if let first = nodes.first, let last = nodes.last, nodes.count >= 2 {
            title = "从 \(first.time) 到 \(last.time)，你来了 \(opens) 次"
        } else if !nodes.isEmpty {
            title = "今天只有一件小事"
        } else {
            title = "今天还没什么可讲的"
        }

        var emptyText: String?
        if !hasSubstance {
            // 真的一整天什么都没留下：这时「没什么可讲的」才成立。
            if opens > 0 {
                emptyText = "今天还没什么可讲的——你只打开了我 \(opens) 次。"
            } else {
                emptyText = "今天还没什么可讲的——你还没打开过我。"
            }
        } else if nodes.count < 3 {
            // 有内容但不够铺开：节点照常展示，这里只补一句说明，绝不顶掉叙事。
            emptyText = "剩下的时间没记到什么，这些就是今天的全部。"
        }

        return DayStory(
            title: title,
            nodes: nodes,
            steps: steps,
            focusMinutes: focusMinutes,
            phoneDownCount: phoneDownCount,
            opens: opens,
            emptyText: emptyText
        )
    }

    // MARK: - 周结算

    static func week(
        containing date: Date,
        days: [LifeDay],
        todayDay: LifeDay?,
        calendar: Calendar = .current
    ) -> WeeklyRecap {
        // 中文区默认 firstWeekday = 1（周日），`dateInterval(of: .weekOfYear)`
        // 在周日会退化成只有当天 1 天。这里显式把一周锚成「周一 → 周日」，
        // 保证周日结算覆盖完整 7 天，而不是只统计当天。
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        weekCalendar.minimumDaysInFirstWeek = 4

        var start: Date
        var end: Date
        if let interval = weekCalendar.dateInterval(of: .weekOfYear, for: date) {
            start = interval.start
            end = interval.end
        } else {
            start = weekCalendar.startOfDay(for: date)
            end = weekCalendar.date(byAdding: .day, value: 1, to: start) ?? start
        }
        // 兜底：任何日历实现给出的区间不足 7 天时，回落到「过去 7 天（含当天）」。
        if let dayCount = weekCalendar.dateComponents([.day], from: start, to: end).day, dayCount < 7 {
            let todayStart = weekCalendar.startOfDay(for: date)
            start = weekCalendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            end = weekCalendar.date(byAdding: .day, value: 1, to: todayStart) ?? date
        }

        var scoped = days.filter { day in
            guard let dayDate = ExperienceCalendar.date(
                fromDayKey: day.dayKey,
                timeZone: weekCalendar.timeZone
            ) else { return false }
            return dayDate >= start && dayDate < end
        }
        if let todayDay, !scoped.contains(where: { $0.dayKey == todayDay.dayKey }) {
            scoped.append(todayDay)
        }

        let totalSteps = scoped.reduce(0) { $0 + $1.steps }
        let focusMinutes = Int((scoped.reduce(0) { $0 + $1.focusSeconds } / 60).rounded())
        let rises = scoped.compactMap(\.firstOpenMinutes).filter { $0 > 0 }
        let sleeps = scoped.compactMap { day -> Int? in
            guard let last = day.lastInteractionAt else { return nil }
            return ExperienceCalendar.minutesOfDay(last, calendar: calendar)
        }
        let earliestRise = rises.min().map { ExperienceCalendar.timeText(minutes: $0) } ?? "—"
        let latestSleep = sleeps.max().map { ExperienceCalendar.timeText(minutes: $0) } ?? "—"
        let workoutDays = scoped.filter { $0.workoutSeconds >= 600 }.count
        let diaryDays = scoped.filter(\.diaryWritten).count

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = weekCalendar.timeZone
        formatter.dateFormat = "M月d日"
        let weekStartText = formatter.string(from: start)

        let title = totalSteps > 0
            ? "这一周，你走了 \(ExperienceCalendar.number(totalSteps)) 步"
            : "这一周还没攒够数字"
        let line = "最长专注 \(focusMinutes) 分钟 · 最早 \(earliestRise) 起 · 最晚 \(latestSleep) 睡"
        return WeeklyRecap(
            weekStartText: weekStartText,
            totalSteps: totalSteps,
            focusMinutes: focusMinutes,
            earliestRise: earliestRise,
            latestSleep: latestSleep,
            workoutDays: workoutDays,
            diaryDays: diaryDays,
            title: title,
            line: line
        )
    }

    // MARK: - 纯函数

    static func sessionCount(_ interactions: [Date], gap: TimeInterval = 30 * 60) -> Int {
        let sorted = interactions.sorted()
        guard sorted.count > 0 else { return 0 }
        var count = 1
        for index in 1..<sorted.count where sorted[index].timeIntervalSince(sorted[index - 1]) > gap {
            count += 1
        }
        return count
    }

    static func phoneDownCount(_ interactions: [Date]) -> Int {
        let sorted = interactions.sorted()
        guard sorted.count >= 2 else { return 0 }
        var count = 0
        for index in 1..<sorted.count {
            let gap = sorted[index].timeIntervalSince(sorted[index - 1])
            if gap >= 300 && gap < 6 * 3600 { count += 1 }
        }
        return count
    }

    static func longestGap(_ interactions: [Date]) -> (start: Date, end: Date, seconds: TimeInterval)? {
        let sorted = interactions.sorted()
        guard sorted.count >= 2 else { return nil }
        var best: (Date, Date, TimeInterval)?
        for index in 1..<sorted.count {
            let seconds = sorted[index].timeIntervalSince(sorted[index - 1])
            guard seconds < 6 * 3600 else { continue }
            if best == nil || seconds > best!.2 {
                best = (sorted[index - 1], sorted[index], seconds)
            }
        }
        guard let best else { return nil }
        return (start: best.0, end: best.1, seconds: best.2)
    }

    private static func node(
        at date: Date,
        text: String,
        icon: String,
        calendar: Calendar
    ) -> StoryNode {
        let minutes = ExperienceCalendar.minutesOfDay(date, calendar: calendar)
        return StoryNode(
            id: "\(icon)-\(Int(date.timeIntervalSince1970))",
            minutes: minutes,
            time: ExperienceCalendar.timeText(minutes: minutes),
            text: text,
            icon: icon
        )
    }

    private static func deduplicated(_ nodes: [StoryNode]) -> [StoryNode] {
        var seen = Set<String>()
        var result: [StoryNode] = []
        for node in nodes {
            let key = "\(node.minutes)-\(node.icon)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(node)
        }
        return result
    }

    private static func kindText(_ kind: ActivityKind) -> String {
        switch kind {
        case .walking: return "出门走路"
        case .running: return "出门跑步"
        case .cycling: return "骑车出门"
        default: return "出门动了动"
        }
    }

    private static func shorten(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= limit { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}
