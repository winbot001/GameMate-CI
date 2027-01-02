import Foundation

/// 一天里的四段状态。边界小时可配置，默认：清晨 5–10、白天 10–18、傍晚 18–23、深夜 23–5。
///
/// 口径（与全站统一静默配置的关系）：
/// - `DayPhase.lateNight` 是**说话语气的低能量态**（23:00–05:00）：只影响问候语和「别主动开口」，
///   **不影响正文长度，不压列表，也绝不拦截用户提问**；
/// - 通知静默是另一件事，统一由 `QuietHours` / `NotificationGate` 管（23:00–07:00）；
/// - 两个窗口的起点共用 `QuietHours.startHour`，05:00–07:00 之间对话已恢复，但通知仍然静默。
enum DayPhase: String, CaseIterable, Hashable {
    case dawn
    case day
    case evening
    case lateNight

    var title: String {
        switch self {
        case .dawn: return "清晨"
        case .day: return "白天"
        case .evening: return "傍晚"
        case .lateNight: return "深夜"
        }
    }
}

/// 时段状态，只回答一件事：现在能不能主动开口（早晚简报 / 通知）。
///
/// 历史教训：这里以前带 `maxSentences` / `allowsLists`，后处理按它们截句、压列表；
/// 后来还带一段 `promptFragment` 去命令模型「短句、别列清单」。两者都已被删除：
/// **时段不参与任何回答正文的生成或改写**，用户问什么就给什么。
/// 现在它只剩 `phase` 与 `allowsProactive`，供主动消息与页面问候使用。
struct ToneProfile: Equatable {
    let phase: DayPhase
    /// 只控制「用户没开口时要不要先说话」，不控制用户问答
    let allowsProactive: Bool
}

/// 时间 / 能量状态机：只做时段识别，用给早晚问候与「要不要主动开口」。
/// 它**不再改写、删减或截断任何回答正文**（正文由 `ChatBubblePresentation.finalizedAnswer` 原样保留）。
struct TimeTone: Equatable {
    var dawnStartHour: Int
    var dayStartHour: Int
    var eveningStartHour: Int
    var lateNightStartHour: Int

    static let standard = TimeTone()

    init(
        dawnStartHour: Int = 5,
        dayStartHour: Int = 10,
        eveningStartHour: Int = 18,
        // 和通知静默边界共用同一个起点（23:00），避免再出现第二套夜间定义。
        lateNightStartHour: Int = QuietHours.startHour
    ) {
        self.dawnStartHour = min(max(dawnStartHour, 0), 23)
        self.dayStartHour = min(max(dayStartHour, 0), 23)
        self.eveningStartHour = min(max(eveningStartHour, 0), 23)
        self.lateNightStartHour = min(max(lateNightStartHour, 0), 23)
    }

    func phase(at date: Date, calendar: Calendar = .current) -> DayPhase {
        let hour = calendar.component(.hour, from: date)
        if hour >= lateNightStartHour || hour < dawnStartHour {
            return .lateNight
        }
        if hour < dayStartHour {
            return .dawn
        }
        if hour < eveningStartHour {
            return .day
        }
        return .evening
    }

    func profile(at date: Date, calendar: Calendar = .current) -> ToneProfile {
        let phase = phase(at: date, calendar: calendar)
        // 深夜不主动开口；其余时段允许。这里只影响主动消息，和问答正文无关。
        return ToneProfile(phase: phase, allowsProactive: phase != .lateNight)
    }
}