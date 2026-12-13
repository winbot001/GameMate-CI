import Foundation

/// 全站通知共用的静默边界：默认 23:00–07:00。
///
/// 收敛前项目里同时存在 23:00–07:00（预算）、23:30–06:30（主动消息）、
/// 23:00–05:00（对话语气）三套夜间边界，23:15 / 06:45 这些时刻各模块
/// 互相矛盾。现在只保留这一处定义：
/// - 通知静默：`QuietHours`（23:00–07:00），所有会打扰用户的通道统一走 `NotificationGate`；
/// - 对话低能量态：`TimeTone` 的 23:00–05:00 只是**说话方式**，不是静默边界，
///   它的起点与这里共用 `QuietHours.startHour`，边界差异在 `TimeTone` 里写明。
enum QuietHours {
    /// 默认静默起点：23:00
    static let startHour = 23
    /// 默认静默终点：07:00
    static let endHour = 7

    static var startMinute: Int { startHour * 60 }
    static var endMinute: Int { endHour * 60 }

    /// 某天里的「分钟数」是否落在静默窗口里（左闭右开）。
    static func contains(minutes: Int) -> Bool {
        let normalized = ((minutes % 1440) + 1440) % 1440
        let start = startMinute
        let end = endMinute
        if start == end { return false }
        if start < end {
            return normalized >= start && normalized < end
        }
        // 跨零点：23:00–07:00
        return normalized >= start || normalized < end
    }

    static func contains(hour: Int, minute: Int) -> Bool {
        contains(minutes: hour * 60 + minute)
    }

    static func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return contains(
            hour: components.hour ?? 0,
            minute: components.minute ?? 0
        )
    }
}

/// 会发通知的通道。每个通道都必须显式声明自己是否受静默管束。
enum NotificationChannel: String, CaseIterable, Hashable {
    /// 三时段提醒（07:30 / 12:30 / 21:30）
    case habitReminder
    /// 待办到期提醒
    case todoDue
    /// 用户自己设定的定时任务循环通知
    case scheduledTask
    /// 定时任务 / 主动消息的结果即时通知
    case taskResult
    /// 主动消息（open loop、问候、简报）
    case proactive
    /// 用户显式设定的闹钟：唯一豁免静默的通道
    case alarm

    /// 闹钟是用户明确要求的「这个点叫醒我」，属于显式意图，单独放行；
    /// 待办、定时任务、简报、结果通知一律受静默管束。
    var isQuietExempt: Bool { self == .alarm }

    var title: String {
        switch self {
        case .habitReminder: return "三时段提醒"
        case .todoDue: return "待办到期"
        case .scheduledTask: return "定时任务"
        case .taskResult: return "任务结果"
        case .proactive: return "主动消息"
        case .alarm: return "闹钟"
        }
    }
}

/// 统一的通知闸门：所有 `UNNotificationRequest` 的排程入口都先过这里。
/// 纯函数，不持有状态，方便单测注入固定时间与日历。
enum NotificationGate {
    /// 这个时刻能不能排 / 发这条通知。
    static func shouldSchedule(
        at date: Date,
        channel: NotificationChannel,
        calendar: Calendar = .current
    ) -> Bool {
        if channel.isQuietExempt { return true }
        return !QuietHours.contains(date, calendar: calendar)
    }

    /// 落在静默窗口里的通知顺延到下一个 07:00；不需要顺延时原样返回。
    /// 显式闹钟通道不做顺延。
    static func nextAllowedDate(
        after date: Date,
        channel: NotificationChannel,
        calendar: Calendar = .current
    ) -> Date {
        if channel.isQuietExempt { return date }
        guard QuietHours.contains(date, calendar: calendar) else { return date }

        // 23:xx 的静默要顺延到「次日 07:00」；00:00–07:00 的静默顺延到「当天 07:00」。
        let hour = calendar.component(.hour, from: date)
        let base: Date
        if hour >= QuietHours.startHour {
            base = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        } else {
            base = calendar.startOfDay(for: date)
        }
        var components = calendar.dateComponents([.year, .month, .day], from: base)
        components.hour = QuietHours.endHour
        components.minute = 0
        components.second = 0
        return calendar.date(from: components) ?? date
    }

    /// 只有「时:分」的重复触发器（`UNCalendarNotificationTrigger(repeats: true)`）
    /// 没法表示「这一次顺延」，所以静默窗内的时刻直接改到 07:00 再排。
    static func gatedTime(
        hour: Int,
        minute: Int,
        channel: NotificationChannel
    ) -> (hour: Int, minute: Int) {
        if channel.isQuietExempt { return (hour, minute) }
        guard QuietHours.contains(hour: hour, minute: minute) else { return (hour, minute) }
        return (QuietHours.endHour, 0)
    }
}