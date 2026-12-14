import Foundation

/// 小组件 / 锁屏 / 实时活动 / Siri 共用的鲸文案。
/// 全部是纯函数：给定时段与快照，输出固定文案，方便单测钉死语气。
enum WidgetPresenceCopy {
    // MARK: - 存在感短句

    static func presenceLine(
        period: WidgetTimePeriod,
        oneThing: String,
        openLoop: String,
        eveningClosed: Bool,
        seed: Int = 0
    ) -> String {
        if eveningClosed {
            return period == .lateNight ? "今天收好了，去睡吧。" : "今天已经收好了，我替你留着。"
        }

        if !openLoop.isEmpty, period != .lateNight, oneThing.isEmpty {
            return "你之前说的「\(shorten(openLoop))」，我记着。"
        }

        let lines: [String]
        switch period {
        case .dawn:
            lines = [
                "早上好，我在。今天先挑一件要紧的。",
                "天刚亮，不急，先把今天站稳。"
            ]
        case .day:
            lines = [
                "我在，先做眼前这一件。",
                "今天不用全都做完，一件一件来。"
            ]
        case .evening:
            lines = [
                "今天差不多了，剩下的明天再说。",
                "天黑了，把今天收一收。"
            ]
        case .lateNight:
            lines = [
                "夜深了，该睡了。",
                "这个明天再说，你先睡。"
            ]
        }
        let index = ((seed % lines.count) + lines.count) % lines.count
        return lines[index]
    }

    // MARK: - 锁屏单行

    static func inlineText(
        period: WidgetTimePeriod,
        pendingTodoCount: Int,
        todaySteps: Int,
        eveningClosed: Bool
    ) -> String {
        if period == .lateNight { return "鲸 · 该睡了" }
        if eveningClosed { return "鲸 · 今天收好了" }
        if pendingTodoCount > 0 {
            return "鲸 · 还有 \(pendingTodoCount) 件事 · \(grouped(todaySteps)) 步"
        }
        return "鲸 · 今天清空了 · \(grouped(todaySteps)) 步"
    }

    // MARK: - 锁屏矩形

    static func rectangularTitle(_ snapshot: WidgetSnapshot, period: WidgetTimePeriod) -> String {
        if !snapshot.oneThingTitle.isEmpty {
            return snapshot.oneThingDone ? "已经收好了：\(snapshot.oneThingTitle)" : snapshot.oneThingTitle
        }
        if !snapshot.openLoopTitle.isEmpty { return "还记着：\(shorten(snapshot.openLoopTitle))" }
        switch period {
        case .dawn: return "今天先挑一件事"
        case .day: return "今天的一件事"
        case .evening: return "把今天收一收"
        case .lateNight: return "该睡了"
        }
    }

    static func rectangularNote(_ snapshot: WidgetSnapshot, period: WidgetTimePeriod) -> String {
        if period == .lateNight { return "鲸 · 该睡了" }
        if snapshot.eveningClosed { return "鲸 · 今天收好了" }
        if snapshot.pendingTodoCount > 0 {
            return "还有 \(snapshot.pendingTodoCount) 件事 · \(grouped(snapshot.todaySteps)) 步"
        }
        return "今天清空了 · \(grouped(snapshot.todaySteps)) 步"
    }

    // MARK: - 中号右侧三行

    static func stepsText(_ steps: Int) -> String {
        "\(grouped(steps)) 步"
    }

    static func offPhoneText(_ minutes: Int) -> String {
        minutes > 0 ? "放下手机 \(minutes) 分钟" : "还没放下手机"
    }

    static func daysTogetherText(_ days: Int) -> String {
        days <= 1 ? "认识第 1 天" : "认识第 \(days) 天"
    }

    // MARK: - 工具

    static func grouped(_ value: Int) -> String {
        // 手写分组：不再走 NumberFormatter，避免组件进程冷启动时的 ICU 开销与地区差异。
        let negative = value < 0
        var digits = String(abs(value))
        var result = ""
        while digits.count > 3 {
            let index = digits.index(digits.endIndex, offsetBy: -3)
            result = "," + String(digits[index...]) + result
            digits = String(digits[..<index])
        }
        result = digits + result
        return negative ? "-" + result : result
    }

    static func shorten(_ text: String, limit: Int = 22) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}