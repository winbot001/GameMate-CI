import Foundation

/// 「今天」页背景的时段划分（按设备本地时间，`Calendar` 默认 `.current`）：
/// - 清晨 05:00–10:59
/// - 白天 11:00–16:59
/// - 傍晚/夜晚 17:00–次日 04:59（跨午夜）
///
/// 注意：这里只负责「今天」页的背景切换；对话语气 / 主动消息用的
/// `TimeTone.DayPhase` 是另一套口径（4 段，供问候与静默判断），二者互不影响。
enum TodayPeriod: String, CaseIterable, Hashable {
    case morning
    case noon
    case evening

    /// 界面说明 / 无障碍可用的时段名
    var title: String {
        switch self {
        case .morning: return "清晨"
        case .noon: return "白天"
        case .evening: return "傍晚·夜晚"
        }
    }

    /// 资源目录（Assets.xcassets）里约定的整屏背景图名。
    /// 每个 imageset 可分别提供 Any（浅色）与 Dark（深色）外观；
    /// 缺图时 `MistBackdrop` 自动回退到程序化山景 + 时段色调遮罩。
    var assetName: String {
        switch self {
        case .morning: return "TodayMorning"
        case .noon: return "TodayNoon"
        case .evening: return "TodayEvening"
        }
    }
}

/// 时段判断与边界计算。纯 Foundation，方便单测。
enum TodayPeriodSchedule {
    static let morningStartHour = 5
    static let noonStartHour = 11
    static let eveningStartHour = 17

    /// 一天内的三个切换点（本地时间小时）
    static let boundaryHours = [morningStartHour, noonStartHour, eveningStartHour]

    static func period(at date: Date, calendar: Calendar = .current) -> TodayPeriod {
        let hour = calendar.component(.hour, from: date)
        if hour < morningStartHour || hour >= eveningStartHour { return .evening }
        if hour < noonStartHour { return .morning }
        return .noon
    }

    /// 严格晚于 `date` 的下一个时段边界（本地时间 05:00 / 11:00 / 17:00）。
    static func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date {
        let candidates = boundaryHours.compactMap { hour in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: hour, minute: 0, second: 0),
                matchingPolicy: .nextTime
            )
        }
        return candidates.min() ?? date.addingTimeInterval(60 * 60)
    }

    /// 截图 / 自动化用的 `-todayPeriod morning|noon|evening` 启动参数；正常启动为 nil。
    static func launchOverride(arguments: [String] = ProcessInfo.processInfo.arguments) -> TodayPeriod? {
        guard let flag = arguments.firstIndex(of: "-todayPeriod"),
              arguments.indices.contains(flag + 1) else { return nil }
        return TodayPeriod(rawValue: arguments[flag + 1].lowercased())
    }

    static func effectivePeriod(
        at date: Date,
        calendar: Calendar = .current,
        override: TodayPeriod? = nil
    ) -> TodayPeriod {
        override ?? period(at: date, calendar: calendar)
    }
}
