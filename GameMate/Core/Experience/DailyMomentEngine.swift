import Foundation

/// 今日一刻的三种内容：每日猜谜 / 每日摘抄 / 名句。
/// 三种共用一张卡，只按日期轮换展示哪一种。
enum DailyMomentKind: String, CaseIterable, Identifiable, Hashable {
    case quiz
    case excerpt
    case quote

    var id: String { rawValue }

    /// 卡片标题旁的小标签
    var title: String {
        switch self {
        case .quiz: return "每日猜谜"
        case .excerpt: return "每日摘抄"
        case .quote: return "名句"
        }
    }
}

/// 某一天要展示的那一刻。`kind` 只由本地日期决定；
/// 摘抄 / 名句的内容继续沿用现有文库的轮换。
struct DailyMoment: Equatable {
    var kind: DailyMomentKind
    var dayKey: String
    /// 摘抄 / 名句的内容；猜谜为 nil。
    var passage: DailyPassage?
}

/// 今日一刻的呈现判定：猜谜被划掉后不再整块消失，改展示「文库 / 摘抄」替代卡。
enum DailyMomentPresentation {
    static func showsFallback(
        kind: DailyMomentKind,
        hasQuizState: Bool,
        isLoaded: Bool = true
    ) -> Bool {
        kind == .quiz && isLoaded && !hasQuizState
    }
}

/// 今日一刻的轮换规则。
///
/// 用「本地日历天数」而不是 `timeInterval / 86400`：
/// 夏令时、跨时区、跨零点都按用户眼前的当天算，同一天多次打开结果稳定。
enum DailyMomentEngine {
    static let kindCount = DailyMomentKind.allCases.count

    /// 只决定轮换相位，不跟随设备时区漂移。
    static let epochComponents = DateComponents(year: 2026, month: 1, day: 1)

    static func kind(now: Date = Date(), calendar: Calendar = .current) -> DailyMomentKind {
        let index = dayIndex(now: now, calendar: calendar)
        let normalized = ((index % kindCount) + kindCount) % kindCount
        return DailyMomentKind.allCases[normalized]
    }

    static func moment(now: Date = Date(), calendar: Calendar = .current) -> DailyMoment {
        moment(
            now: now,
            kind: kind(now: now, calendar: calendar),
            calendar: calendar
        )
    }

    /// 截图 / 测试可以指定 kind；内容仍按同一天从现有文库取。
    static func moment(
        now: Date = Date(),
        kind: DailyMomentKind,
        calendar: Calendar = .current
    ) -> DailyMoment {
        let passage: DailyPassage?
        switch kind {
        case .quiz:
            passage = nil
        case .excerpt:
            passage = DailyPassages.passage(
                now: now,
                source: .classicProse,
                calendar: calendar
            )
        case .quote:
            passage = DailyPassages.passage(
                now: now,
                source: .famousQuotes,
                calendar: calendar
            )
        }
        return DailyMoment(
            kind: kind,
            dayKey: ExperienceCalendar.dayKey(now, timeZone: calendar.timeZone),
            passage: passage
        )
    }

    /// 从固定起点算起的本地日历天数。
    /// 用 startOfDay + `.day` 分量，跨夏令时也不会被 23/25 小时的一天带偏。
    static func dayIndex(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let epoch = calendar.date(from: epochComponents) else { return 0 }
        let start = calendar.startOfDay(for: epoch)
        let today = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: start, to: today).day ?? 0
    }
}