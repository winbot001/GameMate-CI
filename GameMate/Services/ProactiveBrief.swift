import Foundation

/// 它主动发来的话：早上和晚上各一次，直接落在当前对话里。
/// 一天只发一次，靠 UserDefaults 记「今天这一档说过了没」。
@MainActor
enum ProactiveBrief {
    enum Slot: String {
        case morning
        case evening
    }

    private static let storageKey = "assistant.lastBrief"
    private static let muteKey = "assistant.briefMuteDay"

    /// 「今天别打扰」：只压今天，明天自动恢复
    static func isMutedToday(now: Date = Date()) -> Bool {
        UserDefaults.standard.string(forKey: muteKey) == dayToken(now)
    }

    static func muteToday(now: Date = Date()) {
        UserDefaults.standard.set(dayToken(now), forKey: muteKey)
    }

    static func unmute() {
        UserDefaults.standard.removeObject(forKey: muteKey)
    }

    /// 只在合理的时间段里主动说话：太晚或中午都不打扰
    static func dueSlot(
        now: Date = Date(),
        morningStart: Int = 6,
        eveningStart: Int = 20
    ) -> Slot? {
        // 深夜安静时段不主动开口
        guard !ProactiveQuiet.isQuiet(at: now) else { return nil }
        let hour = Calendar.current.component(.hour, from: now)
        let morning = min(max(morningStart, 0), 11)
        let evening = min(max(eveningStart, 12), 23)
        if (morning..<12).contains(hour) { return .morning }
        if (evening..<24).contains(hour) { return .evening }
        return nil
    }

    static func hasDelivered(_ slot: Slot, now: Date = Date()) -> Bool {
        UserDefaults.standard.string(forKey: storageKey) == token(slot, now)
    }

    static func markDelivered(_ slot: Slot, now: Date = Date()) {
        UserDefaults.standard.set(token(slot, now), forKey: storageKey)
    }

    /// 单测用：清掉「今天已经说过」的标记
    static func resetDelivery() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    /// 截图和自动化流程里不要插话，否则每次出图的内容都不一样
    static var isSuppressedForAutomation: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-startTab") || arguments.contains("-askAssistant")
    }

    private static func token(_ slot: Slot, _ now: Date) -> String {
        "\(dayToken(now))-\(slot.rawValue)"
    }

    private static func dayToken(_ now: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: now)
    }
}
