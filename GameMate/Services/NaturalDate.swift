import Foundation

/// 把「明天下午三点」「周五」「2026-11-29 20:00」这类说法变成一个时间点。
/// 解析不出来就返回 nil，让上层如实说格式不对，而不是猜一个时间。
enum NaturalDate {
    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let absolute = parseAbsolute(text, now: now, calendar: calendar) {
            return absolute
        }
        return parseSpoken(text, now: now, calendar: calendar)
    }

    // MARK: - 明确格式

    private static let absoluteFormats = [
        "yyyy-MM-dd HH:mm",
        "yyyy-MM-dd'T'HH:mm",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd",
        "M月d日 HH:mm",
        "M月d日",
        "M/d HH:mm",
        "M/d"
    ]

    private static func parseAbsolute(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = calendar.timeZone
        formatter.isLenient = false

        // 缺省值取「今天的 9:00」：日期格式没写年份就用今年，
        // 只写到日子没写钟点就按上午 9 点提醒
        var defaults = calendar.dateComponents([.year, .month, .day], from: now)
        defaults.hour = 9
        defaults.minute = 0
        formatter.defaultDate = calendar.date(from: defaults) ?? now

        let hasYear = text.range(of: "\\d{4}", options: .regularExpression) != nil

        for format in absoluteFormats {
            formatter.dateFormat = format
            guard let date = formatter.date(from: text) else { continue }

            // 「1月5日」在 12 月底说出来，指的是明年
            if !hasYear, let yesterday = calendar.date(byAdding: .day, value: -1, to: now), date < yesterday {
                return calendar.date(byAdding: .year, value: 1, to: date) ?? date
            }
            return date
        }
        return nil
    }

    // MARK: - 口语说法

    private static func parseSpoken(_ text: String, now: Date, calendar: Calendar) -> Date? {
        guard let day = resolveDay(text, now: now, calendar: calendar) else {
            return nil
        }

        let clock = resolveClock(text) ?? (hour: 9, minute: 0)
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = clock.hour
        components.minute = clock.minute
        components.second = 0

        guard var date = calendar.date(from: components) else { return nil }

        // 说「今天三点」但已经过了，就顺到明天；说「周五」但今天就是周五且已过，就顺到下周
        if date < now {
            if weekdayNumber(in: text) != nil {
                date = calendar.date(byAdding: .day, value: 7, to: date) ?? date
            } else if text.contains("今天") || text.contains("今晚") || text.contains("今早") {
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            } else {
                // 只说钟点又已经过了：按明天算，别排出一条一生成就逾期的待办
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            }
        }

        return date
    }

    private static func resolveDay(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)

        if text.contains("大后天") {
            return calendar.date(byAdding: .day, value: 3, to: today)
        }
        if text.contains("后天") {
            return calendar.date(byAdding: .day, value: 2, to: today)
        }
        if text.contains("明天") || text.contains("明早") || text.contains("明晚") || text.contains("明儿") {
            return calendar.date(byAdding: .day, value: 1, to: today)
        }
        if text.contains("今天") || text.contains("今晚") || text.contains("今早") {
            return today
        }

        if let weekday = weekdayNumber(in: text) {
            let current = calendar.component(.weekday, from: today)

            if text.contains("下周") {
                // 「下周一」指下一个自然周的周一，不是把本周的周一再加七天
                let toMonday = (2 - current + 7) % 7
                let nextMonday = calendar.date(byAdding: .day, value: toMonday == 0 ? 7 : toMonday, to: today)
                let offset = (weekday - 2 + 7) % 7
                return nextMonday.flatMap { calendar.date(byAdding: .day, value: offset, to: $0) }
            }

            let delta = (weekday - current + 7) % 7
            return calendar.date(byAdding: .day, value: delta, to: today)
        }

        // 只说时间没说日子（「下午三点」），按今天算
        if resolveClock(text) != nil {
            return today
        }

        return nil
    }

    private static let weekdayNames: [Character: Int] = [
        "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1
    ]

    private static func weekdayNumber(in text: String) -> Int? {
        for marker in ["周", "星期", "礼拜"] {
            guard let range = text.range(of: marker) else { continue }
            let rest = text[range.upperBound...]
            if let character = rest.first, let number = weekdayNames[character] {
                return number
            }
        }
        return nil
    }

    // MARK: - 钟点

    private static func resolveClock(_ text: String) -> (hour: Int, minute: Int)? {
        if let parts = firstMatch(text, pattern: "(\\d{1,2})[:：](\\d{2})"),
           let rawHour = Int(parts[1]), let rawMinute = Int(parts[2]) {
            var hour = rawHour
            if isAfternoon(text), hour < 12 { hour += 12 }
            return (min(hour, 23), min(rawMinute, 59))
        }

        if let parts = firstMatch(text, pattern: "(\\d{1,2}|[一二两三四五六七八九十]{1,3})点(半|(\\d{1,2})分?)?"),
           let rawHour = number(from: parts[1]) {
            var hour = rawHour
            var minute = 0
            if parts[2] == "半" {
                minute = 30
            } else if !parts[3].isEmpty, let parsed = Int(parts[3]) {
                minute = parsed
            }
            if isAfternoon(text), hour < 12 { hour += 12 }
            return (min(hour, 23), min(minute, 59))
        }

        return nil
    }

    private static func isAfternoon(_ text: String) -> Bool {
        ["下午", "傍晚", "晚上", "今晚", "明晚", "夜里", "夜间"].contains { text.contains($0) }
    }

    private static let chineseNumbers: [String: Int] = [
        "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9, "十": 10,
        "十一": 11, "十二": 12
    ]

    private static func number(from token: String) -> Int? {
        if let value = Int(token) { return value }
        return chineseNumbers[token]
    }

    /// 返回整个匹配加各分组，[0] 是全文
    private static func firstMatch(_ text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }

        var groups: [String] = []
        for index in 0..<match.numberOfRanges {
            let groupRange = match.range(at: index)
            if groupRange.location == NSNotFound {
                groups.append("")
            } else if let swiftRange = Range(groupRange, in: text) {
                groups.append(String(text[swiftRange]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}
