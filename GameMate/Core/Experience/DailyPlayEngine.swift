import Foundation

// MARK: - 每日猜谜

struct DailyQuizState: Equatable {
    var dayKey: String
    var guess: Int
    var guessLine: String
    var revealed: Bool
    var actualSteps: Int
    var revealLine: String?
    var actualKnown: Bool
}

enum DailyPlayEngine {
    static let questionPool: [String] = [
        "你今天最想把哪件事做完？",
        "如果今天只能留一句话，你想留什么？",
        "你最近几点最清醒？",
        "有什么事你一直想做、但总往后拖？",
        "你更喜欢早上还是晚上处理难事？",
        "最近哪件小事让你松了口气？",
        "你希望明天的自己少做什么？",
        "这周你最想被谁记住？"
    ]

    // MARK: - 猜步数

    static func guess(
        now: Date,
        days: [LifeDay],
        calendar: Calendar = .current
    ) -> (value: Int, line: String) {
        let weekday = calendar.component(.weekday, from: now)
        let weekdayName = weekdayName(weekday)
        let matching = days.filter { day in
            guard day.steps > 0, let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else { return false }
            return calendar.component(.weekday, from: date) == weekday
        }

        if matching.count >= 2 {
            let average = Double(matching.reduce(0) { $0 + $1.steps }) / Double(matching.count)
            let value = max(500, Int((average / 100).rounded()) * 100)
            return (value, "按你最近的\(weekdayName)，我猜 \(ExperienceCalendar.number(value)) 步左右。")
        }

        let value = baseGuess(weekday)
        return (value, "我猜你今天走了 \(ExperienceCalendar.number(value)) 步左右，\(weekdayHint(weekday))")
    }

    static func revealLine(guess: Int, actual: Int) -> String {
        guard actual > 0 else { return "今天还没拿到步数，这个我猜不了。" }
        let diff = actual - guess
        if abs(diff) < 300 {
            return "是 \(ExperienceCalendar.number(actual)) 步，差了 \(ExperienceCalendar.number(abs(diff)))。差不多。"
        }
        if diff > 0 {
            return "是 \(ExperienceCalendar.number(actual)) 步，差了 \(ExperienceCalendar.number(diff))。我低估你了。"
        }
        return "是 \(ExperienceCalendar.number(actual)) 步，差了 \(ExperienceCalendar.number(-diff))。我高估你了。"
    }

    private static func baseGuess(_ weekday: Int) -> Int {
        // weekday: 1 = 周日，2 = 周一 … 7 = 周六
        let values = [8100, 5200, 6800, 7200, 7000, 7600, 8600]
        let index = min(max(weekday - 1, 0), values.count - 1)
        return values[index]
    }

    private static func weekdayHint(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "周日你一般在收心。"
        case 2: return "周一你一般还在找状态。"
        case 3: return "周二你一般走得比周一多。"
        case 4: return "周三你一般最稳。"
        case 5: return "周四你一般懒得动。"
        case 6: return "周五你一般会多走一点。"
        default: return "周六你一般会出门。"
        }
    }

    static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "周日"
        case 2: return "周一"
        case 3: return "周二"
        case 4: return "周三"
        case 5: return "周四"
        case 6: return "周五"
        default: return "周六"
        }
    }

    // MARK: - 每日一问

    static func question(for dayKey: String) -> String {
        guard !questionPool.isEmpty else { return "今天想留下什么？" }
        var seed = 0
        for scalar in dayKey.unicodeScalars {
            seed = (seed &* 31 &+ Int(scalar.value)) % 1_000_003
        }
        return questionPool[abs(seed) % questionPool.count]
    }

    /// 每天推进一次：昨天没答就记一次漏答，连续 3 次停一周。
    static func advance(
        _ state: inout DailyQuestionState,
        now: Date,
        calendar: Calendar = .current
    ) {
        let today = ExperienceCalendar.dayKey(now)
        guard state.lastPresentedDay != today else { return }

        if let paused = state.pausedUntil {
            if now < paused {
                state.lastPresentedDay = today
                return
            }
            // 停满一周后重新开始，不把暂停期算成漏答
            state.pausedUntil = nil
            state.missedStreak = 0
            state.lastPresentedDay = today
            return
        }

        if let previousKey = state.lastPresentedDay,
           let previousDate = ExperienceCalendar.date(fromDayKey: previousKey) {
            let todayDate = calendar.startOfDay(for: now)
            let previousDay = calendar.startOfDay(for: previousDate)
            let gap = max(1, calendar.dateComponents([.day], from: previousDay, to: todayDate).day ?? 1)

            if state.answeredDay == previousKey {
                // 上次答了，但从那天之后到今天是空着的
                state.missedStreak += max(0, gap - 1)
            } else {
                state.missedStreak += gap
            }
        }

        if state.missedStreak >= 3 {
            state.pausedUntil = now.addingTimeInterval(7 * 24 * 3600)
            state.missedStreak = 0
        }

        state.lastPresentedDay = today
    }

    static func recordAnswer(
        _ state: inout DailyQuestionState,
        question: String,
        answer: String,
        now: Date
    ) {
        let dayKey = ExperienceCalendar.dayKey(now)
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        state.answeredDay = dayKey
        state.lastPresentedDay = dayKey
        state.missedStreak = 0
        state.answered.append(AnsweredQuestion(
            dayKey: dayKey,
            question: question,
            answer: trimmed,
            answeredAt: now
        ))
    }
}

enum DailyQuestionStatus: Equatable {
    case idle
    case due(String)
    case answered(String)
    case paused(Date)
}

// MARK: - 今天的状态条

enum DailyStatusEngine {
    static func line(
        now: Date,
        steps: Int,
        awaySeconds: TimeInterval,
        focusSeconds: TimeInterval,
        pendingTodos: Int,
        isClosed: Bool,
        seed: Int,
        stepsUpdatedAt: Date?
    ) -> String {
        if isClosed { return "今天收好了，明天早上再算。" }
        if let updated = stepsUpdatedAt,
           steps > 0,
           now.timeIntervalSince(updated) < 5 * 60 {
            return "刚算完你今天的步数。"
        }
        if awaySeconds >= 2 * 3600 {
            return "在等你回来，先不打扰。"
        }

        let minutes = ExperienceCalendar.minutesOfDay(now)
        if minutes >= 23 * 60 {
            let left = 24 * 60 - minutes
            return "今天还剩 \(left) 分钟，不用再安排新事了。"
        }

        var lines: [String] = []
        if steps > 0 {
            lines.append("今天的步数它算过了。")
        }
        if focusSeconds > 0 {
            lines.append("你最长一段没碰手机，它记着。")
        }
        if pendingTodos > 0 {
            lines.append("今天剩下的待办，不用一次做完。")
        }
        lines.append("现在 \(ExperienceCalendar.timeText(minutes: minutes))，先做手上这件。")
        lines.append("它把你的数据留在本机，没有上传。")
        lines.append("它在等你回来，先不打扰。")

        guard !lines.isEmpty else { return "在等你回来，先不打扰。" }
        let bucket = Int(now.timeIntervalSince1970 / 1800)
        let index = abs(seed &+ bucket) % lines.count
        return lines[index]
    }
}

// MARK: - 今天卡片顺序

struct TodayCardOrder: Equatable {
    var briefFirst: Bool
    var reason: String?
}

enum TodayOrderEngine {
    /// 「一般在路上」只允许来自真实历史：最近 7 天里至少 3 天在 07:00–09:30 打开过，
    /// 才展示那个真实的高频时段；否则退化成不含任何时刻的克制理由。
    static let morningWindowStart = 7 * 60
    static let morningWindowEnd = 9 * 60 + 30
    static let habitualDayThreshold = 3

    static func order(now: Date, steps: Int, recentDays: [LifeDay] = []) -> TodayCardOrder {
        let minutes = ExperienceCalendar.minutesOfDay(now)
        if minutes >= morningWindowStart && minutes < morningWindowEnd && steps < 300 {
            if let typical = typicalMorningOpenMinutes(recentDays) {
                return TodayCardOrder(
                    briefFirst: true,
                    reason: "你 \(ExperienceCalendar.timeText(minutes: typical)) 一般在路上，先给你短的"
                )
            }
            return TodayCardOrder(briefFirst: true, reason: "早上先看短的，省点力气")
        }
        if minutes >= 15 * 60 && minutes < 18 * 60 && steps >= 4000 {
            return TodayCardOrder(
                briefFirst: true,
                reason: "你下午已经走了 \(ExperienceCalendar.number(steps)) 步，先看一眼节奏"
            )
        }
        return TodayCardOrder(briefFirst: false, reason: nil)
    }

    /// 真实高频早间时段：最近 7 天里落在 07:00–09:30 的 firstOpenMinutes 取中位数。
    /// 不足 `habitualDayThreshold` 天时返回 nil，绝不编一个「8:10」出来。
    static func typicalMorningOpenMinutes(_ days: [LifeDay]) -> Int? {
        let samples = days.compactMap(\.firstOpenMinutes)
            .filter { $0 >= morningWindowStart && $0 < morningWindowEnd }
            .sorted()
        guard samples.count >= habitualDayThreshold else { return nil }
        // 取中位数并向下取整到 5 分钟，读起来更像人记的「7 点半左右」。
        let median = samples[samples.count / 2]
        return (median / 5) * 5
    }
}