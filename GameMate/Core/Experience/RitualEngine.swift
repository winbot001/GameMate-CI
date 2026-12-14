import Foundation

enum RitualKind: String, CaseIterable, Identifiable {
    case morning

    var id: String { rawValue }

    var title: String {
        "今天只有一件事"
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

enum RitualEngine {
    /// 5:00–10:00 是早上窗口；其余时段不展示仪式。
    static func window(for date: Date, calendar: Calendar = .current) -> RitualKind? {
        let minutes = ExperienceCalendar.minutesOfDay(date, calendar: calendar)
        if minutes >= 5 * 60 && minutes < 10 * 60 { return .morning }
        return nil
    }
}
