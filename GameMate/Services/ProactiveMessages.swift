import Foundation

struct ProactiveMessage: Identifiable {
    enum Kind: Equatable {
        case brief
        case task

        var icon: String {
            switch self {
            case .brief: return "bell.badge"
            case .task: return "clock.arrow.circlepath"
            }
        }

        var label: String {
            switch self {
            case .brief: return "简报"
            case .task: return "任务"
            }
        }
    }

    let id: String
    let title: String
    let detail: String
    let nextRun: Date
    let kind: Kind
}

@MainActor
enum ProactiveMessages {
    static func items(
        tasks: [ScheduledTask],
        now: Date = Date()
    ) -> [ProactiveMessage] {
        var result: [ProactiveMessage] = []

        for task in tasks {
            guard let next = nextRun(
                hour: task.hour,
                minute: task.minute,
                weekdays: task.weekdays,
                after: now
            ) else { continue }
            result.append(ProactiveMessage(
                id: "task-\(task.id.uuidString)",
                title: shortened(task.prompt),
                detail: "自定义定时任务",
                nextRun: next,
                kind: .task
            ))
        }

        return result.sorted { $0.nextRun < $1.nextRun }
    }

    static func nextRun(
        hour: Int,
        minute: Int,
        weekdays: [Int]?,
        after now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let slot = ScheduledTaskRules.slot(hour: hour, minute: minute, on: day, calendar: calendar) else {
                continue
            }
            if let weekdays, !weekdays.isEmpty,
               !weekdays.contains(calendar.component(.weekday, from: slot)) {
                continue
            }
            if slot > now { return slot }
        }
        return nil
    }

    static func timeText(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let time = Format.zhTime(date)
        if calendar.isDateInToday(date) { return "今天 \(time)" }
        if calendar.isDateInTomorrow(date) { return "明天 \(time)" }

        let weekday = calendar.component(.weekday, from: date)
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return "周" + names[(weekday - 1 + 7) % 7] + " \(time)"
    }

    private static func shortened(_ text: String) -> String {
        ChineseTypography.truncate(text, limit: 18)
    }
}