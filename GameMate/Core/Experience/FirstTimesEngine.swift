import Foundation

/// 「第一次」规则：全部来自本机已有数据，不新增权限、不新增采集。
enum FirstRule: String, CaseIterable, Identifiable {
    case earlyBird7
    case steps10k
    case phoneDown23
    case focus2h
    case earlyBird3
    case workout5
    case diary7
    case known30

    var id: String { rawValue }

    var title: String {
        switch self {
        case .earlyBird7: return "连续 7 天 7:30 前起床"
        case .steps10k: return "第一次单日 1 万步"
        case .phoneDown23: return "第一次 23 点前放下手机"
        case .focus2h: return "第一次专注满 2 小时"
        case .earlyBird3: return "第一次连续 3 天早起"
        case .workout5: return "第一次一周 5 天有运动"
        case .diary7: return "第一次连续 7 天写日记"
        case .known30: return "认识满 30 天"
        }
    }

    var icon: String {
        switch self {
        case .earlyBird7: return "sunrise.fill"
        case .steps10k: return "figure.walk"
        case .phoneDown23: return "moon.zzz.fill"
        case .focus2h: return "timer"
        case .earlyBird3: return "sunrise"
        case .workout5: return "figure.run"
        case .diary7: return "book.closed.fill"
        case .known30: return "heart.fill"
        }
    }
}

struct FirstTimesHistory {
    var days: [LifeDay] = []
    var diaryDays: Set<String> = []
    var firstLaunchAt: Date = Date()
    var todayKey: String = ""
    var now: Date = Date()
    /// dayKey -> 当天日记 / 对话里的一句原话
    var quotes: [String: String] = [:]
    var calendar: Calendar = .current
}

enum FirstTimesEngine {
    static func newUnlocks(history: FirstTimesHistory, existingIDs: Set<String>) -> [FirstUnlock] {
        FirstRule.allCases.compactMap { rule in
            guard !existingIDs.contains(rule.rawValue) else { return nil }
            return unlock(rule, history: history)
        }
    }

    static func unlock(_ rule: FirstRule, history: FirstTimesHistory) -> FirstUnlock? {
        switch rule {
        case .earlyBird7:
            return consecutiveUnlock(
                rule: rule,
                history: history,
                required: 7,
                predicate: { isEarlyBird($0) },
                title: "连续 7 天 7:30 前起床",
                detail: { days in
                    let latest = days.last?.firstOpenMinutes ?? 0
                    return "连续 7 天在 7:30 前打开，最近一次 \(ExperienceCalendar.timeText(minutes: latest))"
                }
            )

        case .steps10k:
            let candidates = history.days
                .filter { $0.steps >= 10000 }
                .sorted { $0.dayKey < $1.dayKey }
            guard let day = candidates.first else { return nil }
            return FirstUnlock(
                id: rule.rawValue,
                title: rule.title,
                icon: rule.icon,
                unlockedAt: unlockTime(for: day.dayKey, defaultMinutes: 20 * 60, history: history),
                evidence: history.quotes[day.dayKey],
                detail: "单日 \(ExperienceCalendar.number(day.steps)) 步"
            )

        case .phoneDown23:
            let candidates = history.days
                .filter { day in
                    guard day.dayKey < history.todayKey,
                          let last = day.lastInteractionAt else { return false }
                    return ExperienceCalendar.minutesOfDay(last, calendar: history.calendar) < 23 * 60
                }
                .sorted { $0.dayKey < $1.dayKey }
            guard let day = candidates.first, let last = day.lastInteractionAt else { return nil }
            return FirstUnlock(
                id: rule.rawValue,
                title: rule.title,
                icon: rule.icon,
                unlockedAt: unlockTime(for: day.dayKey, defaultMinutes: 23 * 60, history: history),
                evidence: history.quotes[day.dayKey],
                detail: "\(ExperienceCalendar.timeText(last, calendar: history.calendar)) 放下手机"
            )

        case .focus2h:
            let candidates = history.days
                .filter { $0.focusSeconds >= 7200 }
                .sorted { $0.dayKey < $1.dayKey }
            guard let day = candidates.first else { return nil }
            return FirstUnlock(
                id: rule.rawValue,
                title: rule.title,
                icon: rule.icon,
                unlockedAt: unlockTime(for: day.dayKey, defaultMinutes: 20 * 60, history: history),
                evidence: history.quotes[day.dayKey],
                detail: "最长专注 \(focusText(day.focusSeconds))"
            )

        case .earlyBird3:
            return consecutiveUnlock(
                rule: rule,
                history: history,
                required: 3,
                predicate: { isEarlyBird($0) },
                title: "第一次连续 3 天早起",
                detail: { _ in "连续 3 天在 7:30 前打开" }
            )

        case .workout5:
            return workoutWeekUnlock(history: history)

        case .diary7:
            return diaryStreakUnlock(history: history)

        case .known30:
            guard let unlockDate = history.calendar.date(byAdding: .day, value: 29, to: history.firstLaunchAt),
                  unlockDate <= history.now else { return nil }
            let quote = history.quotes
                .filter { $0.key <= history.todayKey }
                .max { $0.key < $1.key }?
                .value
            return FirstUnlock(
                id: rule.rawValue,
                title: rule.title,
                icon: rule.icon,
                unlockedAt: unlockDate,
                evidence: quote,
                detail: "认识第 30 天"
            )
        }
    }

    // MARK: - 连续天数

    private static func consecutiveUnlock(
        rule: FirstRule,
        history: FirstTimesHistory,
        required: Int,
        predicate: (LifeDay) -> Bool,
        title: String,
        detail: ([LifeDay]) -> String
    ) -> FirstUnlock? {
        let sorted = history.days
            .filter(predicate)
            .sorted { $0.dayKey < $1.dayKey }

        var run: [LifeDay] = []
        for day in sorted {
            if let last = run.last, ExperienceCalendar.isNextDay(last.dayKey, day.dayKey, calendar: history.calendar) {
                run.append(day)
            } else {
                run = [day]
            }
            if run.count == required {
                let lastDay = run[run.count - 1]
                return FirstUnlock(
                    id: rule.rawValue,
                    title: title,
                    icon: rule.icon,
                    unlockedAt: unlockTime(
                        for: lastDay.dayKey,
                        defaultMinutes: lastDay.firstOpenMinutes ?? 12 * 60,
                        history: history
                    ),
                    evidence: history.quotes[lastDay.dayKey],
                    detail: detail(run)
                )
            }
        }
        return nil
    }

    private static func isEarlyBird(_ day: LifeDay) -> Bool {
        guard let minute = day.firstOpenMinutes else { return false }
        return minute <= 7 * 60 + 30
    }

    // MARK: - 一周 5 天运动

    private static func workoutWeekUnlock(history: FirstTimesHistory) -> FirstUnlock? {
        var groups: [String: [LifeDay]] = [:]
        for day in history.days where day.workoutSeconds >= 600 {
            guard let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else { continue }
            let weekStart = history.calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
            groups[ExperienceCalendar.dayKey(weekStart), default: []].append(day)
        }

        let qualifying = groups
            .filter { $0.value.count >= 5 }
            .sorted { $0.key < $1.key }
        guard let week = qualifying.first else { return nil }

        let days = week.value.sorted { $0.dayKey < $1.dayKey }
        guard let fifth = days[safe: 4] else { return nil }
        let total = days.reduce(0) { $0 + $1.workoutSeconds }
        return FirstUnlock(
            id: FirstRule.workout5.rawValue,
            title: FirstRule.workout5.title,
            icon: FirstRule.workout5.icon,
            unlockedAt: unlockTime(for: fifth.dayKey, defaultMinutes: 20 * 60, history: history),
            evidence: history.quotes[fifth.dayKey],
            detail: "这一周 5 天有运动，共 \(durationText(total))"
        )
    }

    // MARK: - 连续 7 天日记

    private static func diaryStreakUnlock(history: FirstTimesHistory) -> FirstUnlock? {
        let sorted = history.diaryDays.sorted()
        var run: [String] = []
        for key in sorted {
            if let last = run.last, ExperienceCalendar.isNextDay(last, key, calendar: history.calendar) {
                run.append(key)
            } else {
                run = [key]
            }
            if run.count == 7 {
                let lastDay = run[6]
                return FirstUnlock(
                    id: FirstRule.diary7.rawValue,
                    title: FirstRule.diary7.title,
                    icon: FirstRule.diary7.icon,
                    unlockedAt: unlockTime(for: lastDay, defaultMinutes: 20 * 60, history: history),
                    evidence: history.quotes[lastDay],
                    detail: "连续 7 天写下日记"
                )
            }
        }
        return nil
    }

    // MARK: - 时间与文案

    private static func unlockTime(for dayKey: String, defaultMinutes: Int, history: FirstTimesHistory) -> Date {
        if dayKey == history.todayKey { return history.now }
        guard let day = ExperienceCalendar.date(fromDayKey: dayKey) else { return history.now }
        let candidate = day.addingTimeInterval(TimeInterval(defaultMinutes * 60))
        return min(candidate, history.now)
    }

    private static func focusText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 && rest > 0 { return "\(hours) 小时 \(rest) 分" }
        if hours > 0 { return "\(hours) 小时" }
        return "\(minutes) 分钟"
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 && rest > 0 { return "\(hours) 小时 \(rest) 分" }
        if hours > 0 { return "\(hours) 小时" }
        return "\(minutes) 分钟"
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}