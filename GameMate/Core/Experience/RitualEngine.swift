import Foundation

enum RitualKind: String, CaseIterable, Identifiable {
    case morning
    case evening

    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: return "今天只有一件事"
        case .evening: return "今天结束了"
        }
    }
}

/// 早上那一张卡：只保留一件最值得做的事。
struct RitualCard: Equatable {
    var title: String
    var reason: String
    var actionTitle: String
    var icon: String

    static let fallback = RitualCard(
        title: "先给自己十分钟",
        reason: "今天还没有到期的待办，先做一件让今天站稳的小事。",
        actionTitle: "开始",
        icon: "cup.and.saucer"
    )
}

struct EveningInput {
    var steps: Int = 0
    var yesterdaySteps: Int?
    var focusSeconds: TimeInterval = 0
    var completedTodos: Int = 0
    var opens: Int = 0
    var firstOpenMinutes: Int?
    var lastInteractionAt: Date?
    var diaryTitle: String?
    var calendar: Calendar = .current
}

enum RitualEngine {
    /// 5:00–10:00 是早上窗口；21:00 之后是晚上窗口。
    static func window(for date: Date, calendar: Calendar = .current) -> RitualKind? {
        let minutes = ExperienceCalendar.minutesOfDay(date, calendar: calendar)
        if minutes >= 5 * 60 && minutes < 10 * 60 { return .morning }
        if minutes >= 21 * 60 { return .evening }
        return nil
    }

    /// 晚上那 2–3 句话，必须带具体数字。
    static func eveningLines(_ input: EveningInput) -> [String] {
        var lines: [String] = []

        if input.steps > 0 {
            var first = "今天你走了 \(ExperienceCalendar.number(input.steps)) 步"
            if let yesterday = input.yesterdaySteps, yesterday > 0 {
                let diff = input.steps - yesterday
                if abs(diff) < 400 {
                    first += "，和昨天差不多。"
                } else if diff > 0 {
                    first += "，比昨天多 \(ExperienceCalendar.number(diff))。"
                } else {
                    first += "，比昨天少 \(ExperienceCalendar.number(-diff))。"
                }
            } else {
                first += "，昨天没有留下记录。"
            }
            lines.append(first)
        } else {
            lines.append("今天没记到步数，先算你安静了一天。")
        }

        let focusMinutes = Int((input.focusSeconds / 60).rounded())
        if input.completedTodos > 0 {
            lines.append("把 \(input.completedTodos) 件事做掉了，最长一段专注 \(focusMinutes) 分钟。")
        } else if focusMinutes > 0 {
            lines.append("今天没硬逼自己做事，最长一段专注 \(focusMinutes) 分钟。")
        } else {
            lines.append("今天没硬逼自己做事。")
        }

        if let diaryTitle = input.diaryTitle, !diaryTitle.isEmpty {
            lines.append("你写下了「\(shorten(diaryTitle))」。")
        } else if input.opens > 0 {
            var third = "今天打开了我 \(input.opens) 次"
            if let last = input.lastInteractionAt {
                third += "，最后一次是 \(ExperienceCalendar.timeText(last, calendar: input.calendar))。"
            } else {
                third += "。"
            }
            lines.append(third)
        } else if let firstOpen = input.firstOpenMinutes {
            lines.append("今天最早 \(ExperienceCalendar.timeText(minutes: firstOpen)) 见。")
        } else {
            lines.append("今天没留下什么，也算过完了。")
        }

        return Array(lines.prefix(3))
    }

    static func eveningPlaceholder(now: Date = Date()) -> String {
        "今天最想留下的是……"
    }

    private static func shorten(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 18 { return trimmed }
        return String(trimmed.prefix(18)) + "…"
    }
}