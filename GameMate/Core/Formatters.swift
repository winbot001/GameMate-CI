import Foundation

enum Format {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let dayParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        // 刚拉回来的数据会被格式化成「0秒后」，读起来别扭
        if Date().timeIntervalSince(date) < 60 { return "刚刚" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func hourLabel(_ iso: String) -> String {
        guard let marker = iso.firstIndex(of: "T") else { return iso }
        let time = iso[iso.index(after: marker)...]
        return String(time.prefix(5))
    }

    static func weekdayLabel(_ day: String) -> String {
        guard let date = dayParser.date(from: day) else { return day }
        return weekdayFormatter.string(from: date)
    }

    static func monthDay(_ day: String) -> String {
        guard let date = dayParser.date(from: day) else { return day }
        return monthDayFormatter.string(from: date)
    }

    static func todayTitle() -> String {
        todayTitleFormatter.string(from: Date())
    }

    // MARK: - 统一中文日期 / 24 小时制时间
    //
    // 不再依赖系统 locale 的 `.formatted(...)`：中文界面里出现「Dec 16, 2026」
    // 和「9:30 PM」是最容易露馅的系统层细节。

    private static func zhFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }

    // 视图中会高频取日期文案（列表每行、状态条、时间轴）。
    // DateFormatter 初始化很贵，这里按格式缓存；时区变化时重建一次。
    private static let zhDayFormatter = zhFormatter("M月d日")
    private static let zhTimeFormatter = zhFormatter("HH:mm")
    private static let zhDateTimeFormatter = zhFormatter("M月d日 HH:mm")
    private static let zhYearDayFormatter = zhFormatter("yyyy年M月d日")
    private static let zhYearDateTimeFormatter = zhFormatter("yyyy年M月d日 HH:mm")
    private static let monthDayFormatter = zhFormatter("M/d")
    private static let todayTitleFormatter = zhFormatter("M月d日 EEEE")

    /// 日期统一「M月d日」：12月16日
    static func zhDay(_ date: Date) -> String {
        zhDayFormatter.string(from: date)
    }

    /// 时间统一 24 小时制：21:30
    static func zhTime(_ date: Date) -> String {
        zhTimeFormatter.string(from: date)
    }

    /// 日期 + 24 小时制时间：12月16日 21:30
    static func zhDateTime(_ date: Date) -> String {
        zhDateTimeFormatter.string(from: date)
    }

    /// 跨年时补年份
    static func zhDayWithYear(_ date: Date) -> String {
        zhYearDayFormatter.string(from: date)
    }

    static func zhDateTimeWithYear(_ date: Date) -> String {
        zhYearDateTimeFormatter.string(from: date)
    }

    static func price(_ cents: Int?, currency: String?) -> String {
        guard let cents else { return "—" }
        if cents <= 0 { return "免费" }
        let value = Double(cents) / 100.0
        let symbol = symbolFor(currency: currency)
        return "\(symbol)\(String(format: "%.2f", value))"
    }

    private static func symbolFor(currency: String?) -> String {
        switch currency {
        case "CNY": return "¥"
        case "USD": return "$"
        case "JPY": return "¥"
        case "EUR": return "€"
        case "KRW": return "₩"
        default: return ""
        }
    }
}