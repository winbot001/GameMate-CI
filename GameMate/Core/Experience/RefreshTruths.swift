import Foundation

/// 下拉刷新时出现的一句话：不是转圈，是「它在想」的本地真话。
///
/// 这里**不允许**出现写死的假数字或假时刻。所有带数字的句子都由
/// `RefreshTruthContext` 里的真实数据现算；没有对应数据时只用不含
/// 任何具体数字/时刻的克制观察句。
struct RefreshTruthContext: Equatable {
    var now: Date = Date()
    var calendar: Calendar = .current
    /// 最近 7 天（含今天）的真实 LifeDay
    var recentDays: [LifeDay] = []
    /// 今天的真实 LifeDay
    var today: LifeDay?
    /// 认识多少天
    var knownDays: Int = 0
    /// 真实日记条数
    var diaryCount: Int = 0
    /// 真实未闭环话题数
    var openLoopCount: Int = 0
    /// 真实待办数
    var pendingTodoCount: Int = 0
}

enum RefreshTruths {
    /// 当前上下文能说出的真话（顺序稳定，便于轮换）。
    static func lines(at context: RefreshTruthContext) -> [String] {
        var result: [String] = []

        let weeklySteps = context.recentDays.reduce(0) { $0 + max(0, $1.steps) }
        if weeklySteps > 0 {
            result.append("它把你这一周走过的 \(ExperienceCalendar.number(weeklySteps)) 步留在本机，没有上传。")
        }
        if context.diaryCount > 0 {
            result.append("它刚翻了一遍你的 \(context.diaryCount) 条日记，只看标题。")
        }
        if context.knownDays > 0 {
            result.append("它记得你已经来了 \(context.knownDays) 天。")
        }
        if context.openLoopCount > 0 {
            result.append("它记着 \(context.openLoopCount) 件还没聊完的事，没有催你。")
        }
        if context.pendingTodoCount > 0 {
            result.append("它在核对今天的 \(context.pendingTodoCount) 件待办，没有替你勾掉。")
        }
        if let today = context.today, today.opens > 0 {
            result.append("它数了一下，你今天打开它 \(today.opens) 次。")
        }
        if let today = context.today, today.focusSeconds >= 20 * 60 {
            let minutes = Int((today.focusSeconds / 60).rounded())
            result.append("你今天最长的一段专注有 \(minutes) 分钟，它记着。")
        }

        // 无数据时（以及有数据时的补充）只说观察，不编数字和时刻。
        result.append(contentsOf: observationLines)
        return result
    }

    /// 不含任何具体数字/时刻的克制观察句。
    static let observationLines: [String] = [
        "它在等你把最后一件事做完，不急。",
        "它把这一页重新挑了一遍，先给你看新的。",
        "它刚把一条没查到的东西标成待补。",
        "它在算今天还剩多少力气，不催你。",
        "它把你最近想聊又没聊完的话留着，等你自己提。",
        "它没联网，这一句是本地想出来的。"
    ]

    /// 空数据兜底句：绝不带数字。
    static let fallbackLine = "它在想，先不打扰。"

    static func line(at index: Int, context: RefreshTruthContext) -> String {
        let candidates = lines(at: context)
        guard !candidates.isEmpty else { return fallbackLine }
        let normalized = ((index % candidates.count) + candidates.count) % candidates.count
        return candidates[normalized]
    }

    static func nextIndex(after index: Int, context: RefreshTruthContext) -> Int {
        let count = lines(at: context).count
        guard count > 0 else { return 0 }
        return ((index + 1) % count + count) % count
    }
}