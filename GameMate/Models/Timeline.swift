import Foundation

enum TimelineItem: Identifiable {
    case todo(TodoItem)
    case diary(DiaryEntry)

    var id: String {
        switch self {
        case .todo(let item): return "todo-\(item.id.uuidString)"
        case .diary(let entry): return "diary-\(entry.id.uuidString)"
        }
    }

    var timestamp: Date {
        switch self {
        case .todo(let item): return item.dueDate ?? item.createdAt
        case .diary(let entry): return entry.date
        }
    }
}

struct TimelineDay: Identifiable {
    let id: String
    let day: Date
    let items: [TimelineItem]
}

/// 把待办和日记按天合并；同一天内按时间先后排，天与天之间新的在前
enum TimelineBuilder {
    static func days(
        todos: [TodoItem],
        diary: [DiaryEntry],
        calendar: Calendar = .current
    ) -> [TimelineDay] {
        var buckets: [Date: [TimelineItem]] = [:]

        for item in todos {
            let day = calendar.startOfDay(for: item.dueDate ?? item.createdAt)
            buckets[day, default: []].append(.todo(item))
        }
        for entry in diary {
            let day = calendar.startOfDay(for: entry.date)
            buckets[day, default: []].append(.diary(entry))
        }

        return buckets.keys.sorted(by: >).map { day in
            let items = (buckets[day] ?? []).sorted { $0.timestamp < $1.timestamp }
            return TimelineDay(
                id: "day-\(day.timeIntervalSince1970)",
                day: day,
                items: items
            )
        }
    }
}
