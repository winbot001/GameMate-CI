import Foundation

/// 懂边界的克制主动性：深夜、刚结束专注时干脆不打扰。
///
/// 注意：这里不再对正文做任何「放轻语气」的改写。
/// 以前会在主动消息前面加一句「不着急，等你方便再看。」——那属于客户端固定话术，
/// 已经删除；是否打扰由上面的静默判断决定，说了什么由模型自己说。
@MainActor
enum ProactiveQuiet {
    /// 安静时段：统一由 `QuietHours` 提供（默认 23:00–07:00）。
    /// 这里不再自己写 23:30–06:30 的第二套边界。
    static func isQuiet(at date: Date = Date()) -> Bool {
        QuietHours.contains(date)
    }

    /// 最近刚结束一段「放下手机」的专注（15 分钟 – 4 小时），此刻别再催
    static func justFinishedFocus(now: Date = Date()) -> Bool {
        let away = AppUsageTracker.shared.awayFromPhoneSeconds
        return away >= 15 * 60 && away <= 4 * 3600
    }

    /// 通知是否该静音（深夜或刚专注完）
    static func shouldSilenceNotification(at date: Date = Date()) -> Bool {
        isQuiet(at: date) || justFinishedFocus(now: date)
    }
}