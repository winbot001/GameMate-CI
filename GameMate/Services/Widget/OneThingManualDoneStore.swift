import Foundation

/// 没有待办时，「今天一件事」是「给今天留一句」这类软事项。
/// 用户把它收好以后用一个按天生效的本地标记记住，避免下一次刷新快照又被算回未完成。
enum OneThingManualDoneStore {
    private static let key = "gm.oneThing.doneDay.v1"

    static func isDoneToday(now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: key) == ExperienceCalendar.dayKey(now)
    }

    static func markDone(now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(ExperienceCalendar.dayKey(now), forKey: key)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}