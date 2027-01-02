import Foundation
import SwiftUI

struct TodoItem: Identifiable, Codable, Hashable {
    enum Priority: Int, Codable, CaseIterable, Identifiable {
        case low = 0
        case normal = 1
        case high = 2

        var id: Int { rawValue }

        var label: String {
            switch self {
            case .low: return "低"
            case .normal: return "普通"
            case .high: return "紧急"
            }
        }
    }

    var id: UUID = UUID()
    var title: String = ""
    var notes: String = ""
    var isDone: Bool = false
    var dueDate: Date? = nil
    var priority: Priority = .normal
    var createdAt: Date = Date()
    var completedAt: Date? = nil
    var repeatRule: RepeatRule? = nil
    /// 已写入系统日历的事件 id；没有就是还没同步
    var calendarEventID: String? = nil
    var workLink: WorkLink? = nil
    // 可选存储使旧版记录无损加载，默认不标记。
    var flagged: Bool? = nil
    var isFlagged: Bool {
        get { flagged == true }
        set { flagged = newValue ? true : nil }
    }

    var isOverdue: Bool {
        guard let dueDate, !isDone else { return false }
        return dueDate < Date()
    }
}

enum RepeatRule: String, Codable, CaseIterable, Identifiable {
    case daily
    case weekly
    case monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "每天"
        case .weekly: return "每周"
        case .monthly: return "每月"
        }
    }

    /// 完成后下一次的截止时间，按日历顺延
    func next(after date: Date) -> Date {
        let calendar = Calendar.current
        switch self {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: date) ?? date
        case .weekly:
            return calendar.date(byAdding: .weekOfYear, value: 1, to: date) ?? date
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: date) ?? date
        }
    }
}

extension TodoItem.Priority {
    var color: Color {
        switch self {
        case .low: return Theme.accentAlt
        case .normal: return Theme.accent
        case .high: return Theme.coral
        }
    }
}
