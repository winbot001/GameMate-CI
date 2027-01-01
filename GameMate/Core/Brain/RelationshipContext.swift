import Foundation

/// 关系上下文：认识第 N 天、最近 7 天互动次数、未闭环话题数。
/// 只读，不改变三层记忆结构；首次启动日期缺失时用当前日期补上，不阻塞任何流程。
@MainActor
enum RelationshipContext {
    static let firstLaunchKey = "gm.firstLaunchDate.v1"
    /// 「聊过 N 次」的持久化累计
    static let chatTallyKey = "gm.relationship.chatTally.v1"

    /// 累计口径：只存 total 和「上次看到的数」。
    struct ChatTally: Codable, Equatable {
        var total: Int = 0
        var lastObserved: Int = 0
    }

    /// 「聊过 N 次」= 历史累计，不是「最近 40 个会话里还剩几条」。
    /// 删除会话、超过 100 条被裁剪都只会让 observed 变小，累计值只增不减。
    static func cumulativeChatCount(
        observed: Int,
        defaults: UserDefaults = .standard,
        storageKey: String = chatTallyKey
    ) -> Int {
        let safeObserved = max(0, observed)
        var tally = loadTally(defaults: defaults, key: storageKey)
            ?? ChatTally(total: safeObserved, lastObserved: safeObserved)

        if safeObserved > tally.lastObserved {
            // 只把「这次比上次多出来的」累加进去，历史裁剪不会倒扣。
            tally.total += safeObserved - tally.lastObserved
            tally.lastObserved = safeObserved
        }
        if tally.total < safeObserved {
            // 首次启动 / 旧数据迁移：至少不能小于眼前能数到的数。
            tally.total = safeObserved
            tally.lastObserved = safeObserved
        }
        saveTally(tally, defaults: defaults, key: storageKey)
        return max(tally.total, safeObserved)
    }

    private static func loadTally(defaults: UserDefaults, key: String) -> ChatTally? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ChatTally.self, from: data)
    }

    private static func saveTally(_ tally: ChatTally, defaults: UserDefaults, key: String) {
        guard let data = try? JSONEncoder().encode(tally) else { return }
        defaults.set(data, forKey: key)
    }

    @discardableResult
    static func ensureFirstLaunch(now: Date = Date(), defaults: UserDefaults = .standard) -> Date {
        if let saved = defaults.object(forKey: firstLaunchKey) as? Date {
            return saved
        }
        defaults.set(now, forKey: firstLaunchKey)
        return now
    }

    static func daysKnown(
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current,
        firstLaunchAt: Date? = nil
    ) -> Int {
        let first = firstLaunchAt ?? ensureFirstLaunch(now: now, defaults: defaults)
        let start = calendar.startOfDay(for: first)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        return max(1, days + 1)
    }

    /// 最近 7 天用户主动说话的次数（只数 user 消息）。
    static func recentInteractionCount(
        messages: [ChatMessage],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let threshold = now.addingTimeInterval(-7 * 24 * 3600)
        return messages.filter { message in
            message.role == .user && message.date >= threshold && message.date <= now
        }.count
    }

    /// 注入系统提示的短句。只是背景，不要求模型主动汇报。
    static func promptFragment(
        now: Date = Date(),
        messages: [ChatMessage],
        openLoopCount: Int,
        firstLaunchAt: Date? = nil,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) -> String {
        let days = daysKnown(
            now: now,
            defaults: defaults,
            calendar: calendar,
            firstLaunchAt: firstLaunchAt
        )
        let interactions = recentInteractionCount(messages: messages, now: now, calendar: calendar)

        var line = "【关系】认识第 \(days) 天；最近 7 天聊了 \(interactions) 次"
        if openLoopCount > 0 {
            line += "；还有 \(openLoopCount) 件没聊完的事"
        }
        line += "。"
        return line + "\n（这些只是背景，不用刻意提，更不要编造互动或日期。）"
    }
}
