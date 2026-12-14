import Foundation

// MARK: - 本地生活记录
//
// 所有新增状态都落在 `alive_experience.json`；每个结构体都逐字段
// `decodeIfPresent`，旧版本文件缺字段时退回默认值，不丢已有数据。

/// 一天里只记体验层需要的几个数字。
struct LifeDay: Codable, Equatable, Identifiable {
    var dayKey: String
    var steps: Int = 0
    var focusSeconds: TimeInterval = 0
    var workoutSeconds: TimeInterval = 0
    var opens: Int = 0
    var completedTodos: Int = 0
    var diaryWritten: Bool = false
    /// 当天第一次打开 App 的「分钟数」（例如 7:12 = 432）
    var firstOpenMinutes: Int?
    /// 当天最后一次交互
    var lastInteractionAt: Date?

    var id: String { dayKey }

    init(dayKey: String) {
        self.dayKey = dayKey
    }

    private enum CodingKeys: String, CodingKey {
        case dayKey, steps, focusSeconds, workoutSeconds, opens
        case completedTodos, diaryWritten, firstOpenMinutes, lastInteractionAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = c.aliveDecode(String.self, forKey: .dayKey, default: "")
        steps = c.aliveDecode(Int.self, forKey: .steps, default: 0)
        focusSeconds = c.aliveDecode(TimeInterval.self, forKey: .focusSeconds, default: 0)
        workoutSeconds = c.aliveDecode(TimeInterval.self, forKey: .workoutSeconds, default: 0)
        opens = c.aliveDecode(Int.self, forKey: .opens, default: 0)
        completedTodos = c.aliveDecode(Int.self, forKey: .completedTodos, default: 0)
        diaryWritten = c.aliveDecode(Bool.self, forKey: .diaryWritten, default: false)
        firstOpenMinutes = c.aliveDecodeOptional(Int.self, forKey: .firstOpenMinutes)
        lastInteractionAt = c.aliveDecodeOptional(Date.self, forKey: .lastInteractionAt)
    }
}

/// 一条「第一次」。
struct FirstUnlock: Codable, Equatable, Identifiable {
    /// 规则 id，例如 `earlyBird7`
    var id: String
    var title: String
    var icon: String
    var unlockedAt: Date
    /// 当时的一句原话（来自日记 / 对话，取不到就是 nil）
    var evidence: String?
    /// 具体数字，例如「连续 7 天 7:30 前打开」
    var detail: String

    private enum CodingKeys: String, CodingKey {
        case id, title, icon, unlockedAt, evidence, detail
    }

    init(id: String, title: String, icon: String, unlockedAt: Date, evidence: String?, detail: String) {
        self.id = id
        self.title = title
        self.icon = icon
        self.unlockedAt = unlockedAt
        self.evidence = evidence
        self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.aliveDecode(String.self, forKey: .id, default: UUID().uuidString)
        title = c.aliveDecode(String.self, forKey: .title, default: "第一次")
        icon = c.aliveDecode(String.self, forKey: .icon, default: "sparkles")
        unlockedAt = c.aliveDecode(Date.self, forKey: .unlockedAt, default: Date())
        evidence = c.aliveDecodeOptional(String.self, forKey: .evidence)
        detail = c.aliveDecode(String.self, forKey: .detail, default: "")
    }
}

/// 怪事册里的一条稳定小习惯。
struct Oddity: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    /// 必须带证据原话
    var evidence: String
    var source: String
    var createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, text, evidence, source, createdAt
    }

    init(id: String, text: String, evidence: String, source: String, createdAt: Date) {
        self.id = id
        self.text = text
        self.evidence = evidence
        self.source = source
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.aliveDecode(String.self, forKey: .id, default: UUID().uuidString)
        text = c.aliveDecode(String.self, forKey: .text, default: "")
        evidence = c.aliveDecode(String.self, forKey: .evidence, default: "")
        source = c.aliveDecode(String.self, forKey: .source, default: "日记")
        createdAt = c.aliveDecode(Date.self, forKey: .createdAt, default: Date())
    }
}

/// 每日一问的答案。
struct AnsweredQuestion: Codable, Equatable, Identifiable {
    var id: String { dayKey }
    var dayKey: String
    var question: String
    var answer: String
    var answeredAt: Date

    private enum CodingKeys: String, CodingKey {
        case dayKey, question, answer, answeredAt
    }

    init(dayKey: String, question: String, answer: String, answeredAt: Date) {
        self.dayKey = dayKey
        self.question = question
        self.answer = answer
        self.answeredAt = answeredAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = c.aliveDecode(String.self, forKey: .dayKey, default: "")
        question = c.aliveDecode(String.self, forKey: .question, default: "")
        answer = c.aliveDecode(String.self, forKey: .answer, default: "")
        answeredAt = c.aliveDecode(Date.self, forKey: .answeredAt, default: Date())
    }
}

/// 每日一问的状态机：连续 3 天不答就停一周。
struct DailyQuestionState: Codable, Equatable {
    var lastPresentedDay: String?
    var missedStreak: Int = 0
    var pausedUntil: Date?
    var answeredDay: String?
    var answered: [AnsweredQuestion] = []

    private enum CodingKeys: String, CodingKey {
        case lastPresentedDay, missedStreak, pausedUntil, answeredDay, answered
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastPresentedDay = c.aliveDecodeOptional(String.self, forKey: .lastPresentedDay)
        missedStreak = c.aliveDecode(Int.self, forKey: .missedStreak, default: 0)
        pausedUntil = c.aliveDecodeOptional(Date.self, forKey: .pausedUntil)
        answeredDay = c.aliveDecodeOptional(String.self, forKey: .answeredDay)
        answered = c.aliveDecode([AnsweredQuestion].self, forKey: .answered, default: [])
    }
}

/// 体验层落盘的全部状态。
struct ExperienceData: Codable, Equatable {
    var schemaVersion: Int = 1
    var firstLaunchAt: Date = Date()
    var days: [String: LifeDay] = [:]
    var lastActiveAt: Date?
    var lastBackgroundAt: Date?
    /// 旧版「回来感知」字段：只为旧文件解码兼容保留，已不再写入。
    var welcomeBackAt: Date?
    /// 旧版离开时长（分钟）：只为旧文件解码兼容保留，已不再写入。
    var awayMinutes: Int?

    // 早上仪式
    var morningEvaluatedDay: String?
    var morningShownDay: String?
    var morningSkippedDay: String?
    var morningSkipCount: Int = 0

    // 旧晚间仪式字段：只为旧文件解码兼容保留，已不再写入。
    var eveningEvaluatedDay: String?
    var eveningShownDay: String?
    var eveningSkippedDay: String?
    var eveningSkipCount: Int = 0
    var closedDay: String?
    var eveningNote: String?

    // 第一次 / 怪事
    var firstUnlocks: [FirstUnlock] = []
    var seenFirstsDay: String?
    var lastFirstDiscoveryDay: String?
    var recentFirstTitle: String?
    var oddities: [Oddity] = []
    /// 删掉的怪事（按 stableID 记档）：不封杀整类模板，用户随时可以恢复。
    var deletedOddities: [Oddity] = []
    var deletedOddityKeys: Set<String> = []

    // 每日猜谜 / 一问
    var question: DailyQuestionState = DailyQuestionState()
    var quizDay: String?
    var quizGuess: Int = 0
    var quizRevealed: Bool = false
    var quizActualSteps: Int = 0
    var quizRevealedAt: Date?
    var quizSkippedDays: Set<String> = []

    // 下拉求真 / 拒绝
    var refreshTruthIndex: Int = -1
    var refreshTapDay: String?
    var refreshTapCount: Int = 0
    var refreshRefusedDay: String?

    // 重排 / 撤回 / 答不上来 / 状态条
    var reorderRestoredDay: String?
    var retractedAnswerDay: String?
    var retractedAnswerTitle: String?
    var lookupMissDay: String?
    var lookupMissText: String?
    var statusSeedDay: String?
    var statusSeed: Int = 0

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, firstLaunchAt, days, lastActiveAt, lastBackgroundAt, welcomeBackAt, awayMinutes
        case morningEvaluatedDay, morningShownDay, morningSkippedDay, morningSkipCount
        case eveningEvaluatedDay, eveningShownDay, eveningSkippedDay, eveningSkipCount
        case closedDay, eveningNote
        case firstUnlocks, seenFirstsDay, lastFirstDiscoveryDay, recentFirstTitle, oddities, deletedOddities, deletedOddityKeys
        case question, quizDay, quizGuess, quizRevealed, quizActualSteps, quizRevealedAt, quizSkippedDays
        case refreshTruthIndex, refreshTapDay, refreshTapCount, refreshRefusedDay
        case reorderRestoredDay, retractedAnswerDay, retractedAnswerTitle
        case lookupMissDay, lookupMissText, statusSeedDay, statusSeed
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.aliveDecode(Int.self, forKey: .schemaVersion, default: 1)
        firstLaunchAt = c.aliveDecode(Date.self, forKey: .firstLaunchAt, default: Date())
        days = c.aliveDecode([String: LifeDay].self, forKey: .days, default: [:])
        lastActiveAt = c.aliveDecodeOptional(Date.self, forKey: .lastActiveAt)
        lastBackgroundAt = c.aliveDecodeOptional(Date.self, forKey: .lastBackgroundAt)
        welcomeBackAt = c.aliveDecodeOptional(Date.self, forKey: .welcomeBackAt)
        awayMinutes = c.aliveDecodeOptional(Int.self, forKey: .awayMinutes)

        morningEvaluatedDay = c.aliveDecodeOptional(String.self, forKey: .morningEvaluatedDay)
        morningShownDay = c.aliveDecodeOptional(String.self, forKey: .morningShownDay)
        morningSkippedDay = c.aliveDecodeOptional(String.self, forKey: .morningSkippedDay)
        morningSkipCount = c.aliveDecode(Int.self, forKey: .morningSkipCount, default: 0)
        eveningEvaluatedDay = c.aliveDecodeOptional(String.self, forKey: .eveningEvaluatedDay)
        eveningShownDay = c.aliveDecodeOptional(String.self, forKey: .eveningShownDay)
        eveningSkippedDay = c.aliveDecodeOptional(String.self, forKey: .eveningSkippedDay)
        eveningSkipCount = c.aliveDecode(Int.self, forKey: .eveningSkipCount, default: 0)
        closedDay = c.aliveDecodeOptional(String.self, forKey: .closedDay)
        eveningNote = c.aliveDecodeOptional(String.self, forKey: .eveningNote)

        firstUnlocks = c.aliveDecode([FirstUnlock].self, forKey: .firstUnlocks, default: [])
        seenFirstsDay = c.aliveDecodeOptional(String.self, forKey: .seenFirstsDay)
        lastFirstDiscoveryDay = c.aliveDecodeOptional(String.self, forKey: .lastFirstDiscoveryDay)
        recentFirstTitle = c.aliveDecodeOptional(String.self, forKey: .recentFirstTitle)
        oddities = c.aliveDecode([Oddity].self, forKey: .oddities, default: [])
        deletedOddities = c.aliveDecode([Oddity].self, forKey: .deletedOddities, default: [])
        deletedOddityKeys = c.aliveDecode(Set<String>.self, forKey: .deletedOddityKeys, default: [])

        question = c.aliveDecode(DailyQuestionState.self, forKey: .question, default: DailyQuestionState())
        quizDay = c.aliveDecodeOptional(String.self, forKey: .quizDay)
        quizGuess = c.aliveDecode(Int.self, forKey: .quizGuess, default: 0)
        quizRevealed = c.aliveDecode(Bool.self, forKey: .quizRevealed, default: false)
        quizActualSteps = c.aliveDecode(Int.self, forKey: .quizActualSteps, default: 0)
        quizRevealedAt = c.aliveDecodeOptional(Date.self, forKey: .quizRevealedAt)
        quizSkippedDays = c.aliveDecode(Set<String>.self, forKey: .quizSkippedDays, default: [])

        refreshTruthIndex = c.aliveDecode(Int.self, forKey: .refreshTruthIndex, default: -1)
        refreshTapDay = c.aliveDecodeOptional(String.self, forKey: .refreshTapDay)
        refreshTapCount = c.aliveDecode(Int.self, forKey: .refreshTapCount, default: 0)
        refreshRefusedDay = c.aliveDecodeOptional(String.self, forKey: .refreshRefusedDay)

        reorderRestoredDay = c.aliveDecodeOptional(String.self, forKey: .reorderRestoredDay)
        retractedAnswerDay = c.aliveDecodeOptional(String.self, forKey: .retractedAnswerDay)
        retractedAnswerTitle = c.aliveDecodeOptional(String.self, forKey: .retractedAnswerTitle)
        lookupMissDay = c.aliveDecodeOptional(String.self, forKey: .lookupMissDay)
        lookupMissText = c.aliveDecodeOptional(String.self, forKey: .lookupMissText)
        statusSeedDay = c.aliveDecodeOptional(String.self, forKey: .statusSeedDay)
        statusSeed = c.aliveDecode(Int.self, forKey: .statusSeed, default: 0)
    }
}

/// 一次采集给体验层的原始数字。
struct LifeSnapshot {
    var steps: Int = 0
    var focusSeconds: TimeInterval = 0
    var workoutSeconds: TimeInterval = 0
    var opens: Int = 0
    var interactions: [Date] = []
    var diaryTodayCount: Int = 0
    var completedTodos: Int = 0
    var firstOpenAt: Date?
}

/// 日记 / 对话里的一句证据。
struct ChatEvidence {
    var date: Date
    var text: String
    var source: String
}

// MARK: - 解码兼容

extension KeyedDecodingContainer {
    func aliveDecode<T: Decodable>(_ type: T.Type, forKey key: Key, default fallback: T) -> T {
        (try? decodeIfPresent(type, forKey: key)) ?? fallback
    }

    func aliveDecodeOptional<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }
}

// MARK: - 日期工具

enum ExperienceCalendar {
    /// 每次按当前时区现构造，避免 `static let` 把时区冻结在首次使用时刻。
    /// 旅行/改系统时区后，dayKey 必须跟着变，否则周区间和当天数据会对不上。
    private static func makeDayFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static func dayKey(_ date: Date, timeZone: TimeZone = .current) -> String {
        makeDayFormatter(timeZone: timeZone).string(from: date)
    }

    static func date(fromDayKey key: String, timeZone: TimeZone = .current) -> Date? {
        makeDayFormatter(timeZone: timeZone).date(from: key)
    }

    static func minutesOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    static func timeText(minutes: Int) -> String {
        let normalized = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", normalized / 60, normalized % 60)
    }

    static func timeText(_ date: Date, calendar: Calendar = .current) -> String {
        timeText(minutes: minutesOfDay(date, calendar: calendar))
    }

    static func number(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// 两个 dayKey 是否是日历上连续的下一天
    static func isNextDay(_ lhs: String, _ rhs: String, calendar: Calendar = .current) -> Bool {
        guard let left = date(fromDayKey: lhs),
              let right = date(fromDayKey: rhs),
              let next = calendar.date(byAdding: .day, value: 1, to: left) else {
            return false
        }
        return dayKey(next) == dayKey(right)
    }
}
