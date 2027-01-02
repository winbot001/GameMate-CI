import Foundation

/// 小组件 kind 常量：主 App 刷新与 Widget Extension 注册共用同一组名字。
enum GameMateWidgetKind {
    static let now = "WhaleNowWidget"
    static let lockScreen = "WhaleLockScreenWidget"
}

// MARK: - 时段
//
// 小组件、锁屏、AppIntent 共用同一套四时段口径（与主 App 的 TimeTone 对齐）：
// 清晨 5–10、白天 10–18、傍晚 18–23、深夜 23–5。
enum WidgetTimePeriod: String, Codable, CaseIterable, Equatable {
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

    /// 深夜是安静态：文案更短、对比更低，不催不劝。
    var isQuiet: Bool { self == .lateNight }

    static func resolve(hour: Int) -> WidgetTimePeriod {
        let safe = ((hour % 24) + 24) % 24
        if safe >= 23 || safe < 5 { return .lateNight }
        if safe < 10 { return .dawn }
        if safe < 18 { return .day }
        return .evening
    }

    static func resolve(date: Date, calendar: Calendar = .current) -> WidgetTimePeriod {
        resolve(hour: calendar.component(.hour, from: date))
    }
}

// MARK: - 小组件快照
//
// 主 App 与 Widget Extension 共用这一份轻量模型。所有字段逐项 `decodeIfPresent`：
// 旧版本文件缺字段、未来新增字段、单个字段类型异常，都不会让整份快照解不出来。
struct WidgetSnapshot: Codable, Equatable {
    var updatedAt: Date
    var timePeriod: WidgetTimePeriod
    var presenceLine: String
    var oneThingTitle: String
    var oneThingDone: Bool
    var pendingTodoCount: Int
    var todaySteps: Int
    var offPhoneMinutes: Int
    var openLoopTitle: String
    var daysTogether: Int
    var eveningClosed: Bool
    /// App 内部用来「完成今天那件事」的待办 id；不展示，只用于回写。
    var oneThingTodoID: String?
    /// 与今天页答案卡 / 仪式 / Siri 共用的候选 id，保证四端指向同一件事。
    var oneThingID: String?
    /// 今日名句（雾光精简小组件）
    var quoteText: String
    var quoteSource: String
    /// 简报未读数
    var unreadBriefingCount: Int

    init(
        updatedAt: Date = Date(),
        timePeriod: WidgetTimePeriod = .day,
        presenceLine: String = "",
        oneThingTitle: String = "",
        oneThingDone: Bool = false,
        pendingTodoCount: Int = 0,
        todaySteps: Int = 0,
        offPhoneMinutes: Int = 0,
        openLoopTitle: String = "",
        daysTogether: Int = 1,
        eveningClosed: Bool = false,
        oneThingTodoID: String? = nil,
        oneThingID: String? = nil,
        quoteText: String = "",
        quoteSource: String = "",
        unreadBriefingCount: Int = 0
    ) {
        self.updatedAt = updatedAt
        self.timePeriod = timePeriod
        self.presenceLine = presenceLine
        self.oneThingTitle = oneThingTitle
        self.oneThingDone = oneThingDone
        self.pendingTodoCount = pendingTodoCount
        self.todaySteps = todaySteps
        self.offPhoneMinutes = offPhoneMinutes
        self.openLoopTitle = openLoopTitle
        self.daysTogether = daysTogether
        self.eveningClosed = eveningClosed
        self.oneThingTodoID = oneThingTodoID
        self.oneThingID = oneThingID
        self.quoteText = quoteText
        self.quoteSource = quoteSource
        self.unreadBriefingCount = unreadBriefingCount
    }

    private enum CodingKeys: String, CodingKey {
        case updatedAt, timePeriod, presenceLine, oneThingTitle, oneThingDone
        case pendingTodoCount, todaySteps, offPhoneMinutes, openLoopTitle
        case daysTogether, eveningClosed, oneThingTodoID, oneThingID
        case quoteText, quoteSource, unreadBriefingCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
        timePeriod = (try? c.decodeIfPresent(WidgetTimePeriod.self, forKey: .timePeriod)) ?? .day
        presenceLine = (try? c.decodeIfPresent(String.self, forKey: .presenceLine)) ?? ""
        oneThingTitle = (try? c.decodeIfPresent(String.self, forKey: .oneThingTitle)) ?? ""
        oneThingDone = (try? c.decodeIfPresent(Bool.self, forKey: .oneThingDone)) ?? false
        pendingTodoCount = (try? c.decodeIfPresent(Int.self, forKey: .pendingTodoCount)) ?? 0
        todaySteps = (try? c.decodeIfPresent(Int.self, forKey: .todaySteps)) ?? 0
        offPhoneMinutes = (try? c.decodeIfPresent(Int.self, forKey: .offPhoneMinutes)) ?? 0
        openLoopTitle = (try? c.decodeIfPresent(String.self, forKey: .openLoopTitle)) ?? ""
        daysTogether = (try? c.decodeIfPresent(Int.self, forKey: .daysTogether)) ?? 1
        eveningClosed = (try? c.decodeIfPresent(Bool.self, forKey: .eveningClosed)) ?? false
        oneThingTodoID = try? c.decodeIfPresent(String.self, forKey: .oneThingTodoID)
        oneThingID = try? c.decodeIfPresent(String.self, forKey: .oneThingID)
        quoteText = (try? c.decodeIfPresent(String.self, forKey: .quoteText)) ?? ""
        quoteSource = (try? c.decodeIfPresent(String.self, forKey: .quoteSource)) ?? ""
        unreadBriefingCount = (try? c.decodeIfPresent(Int.self, forKey: .unreadBriefingCount)) ?? 0
    }

    /// 防脏数据：负数、离谱大数一律夹紧，避免小组件布局被 1e18 撑坏。
    func normalized() -> WidgetSnapshot {
        var copy = self
        copy.pendingTodoCount = min(max(copy.pendingTodoCount, 0), 9_999)
        copy.todaySteps = min(max(copy.todaySteps, 0), 9_999_999)
        copy.offPhoneMinutes = min(max(copy.offPhoneMinutes, 0), 100_000)
        copy.daysTogether = min(max(copy.daysTogether, 1), 100_000)
        copy.presenceLine = String(copy.presenceLine.prefix(120))
        copy.oneThingTitle = String(copy.oneThingTitle.prefix(80))
        copy.openLoopTitle = String(copy.openLoopTitle.prefix(80))
        copy.unreadBriefingCount = min(max(copy.unreadBriefingCount, 0), 999)
        copy.quoteText = String(copy.quoteText.prefix(160))
        copy.quoteSource = String(copy.quoteSource.prefix(80))
        return copy
    }
}