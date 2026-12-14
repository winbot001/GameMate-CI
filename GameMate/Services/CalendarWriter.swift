import Foundation
import EventKit

enum CalendarWriteError: LocalizedError {
    case noDueDate
    case denied
    case noCalendar
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .noDueDate: return "这条待办还没有截止时间"
        case .denied: return "没有日历权限，请在系统设置里允许「鲸」写入日历"
        case .noCalendar: return "没有找到可写入的日历"
        case .saveFailed(let detail): return "写入日历失败：\(detail)"
        }
    }
}

/// 把带日期的待办写成系统日历事件；重复待办会同步成重复事件。
@MainActor
enum CalendarWriter {
    private static let store = EKEventStore()

    static func requestAccess() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .writeOnly:
            return true
        case .denied, .restricted:
            return false
        default:
            return await withCheckedContinuation { continuation in
                store.requestWriteOnlyAccessToEvents { granted, _ in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    static func sync(_ item: TodoItem) async throws -> String {
        guard let due = item.dueDate else { throw CalendarWriteError.noDueDate }
        guard await requestAccess() else { throw CalendarWriteError.denied }
        guard let calendar = store.defaultCalendarForNewEvents
                ?? store.calendars(for: .event).first(where: { $0.allowsContentModifications }) else {
            throw CalendarWriteError.noCalendar
        }

        let event: EKEvent
        if let identifier = item.calendarEventID,
           let existing = store.event(withIdentifier: identifier) {
            event = existing
        } else {
            event = EKEvent(eventStore: store)
        }

        event.calendar = calendar
        event.title = item.title.isEmpty ? "待办" : item.title
        event.notes = item.notes
        event.recurrenceRules = recurrence(item.repeatRule)

        let components = Calendar.current.dateComponents([.hour, .minute], from: due)
        let isAllDay = (components.hour ?? 0) == 0 && (components.minute ?? 0) == 0
        event.isAllDay = isAllDay
        if isAllDay {
            event.startDate = Calendar.current.startOfDay(for: due)
            event.endDate = Calendar.current.date(byAdding: .day, value: 1, to: event.startDate) ?? event.startDate
        } else {
            event.startDate = due
            event.endDate = due.addingTimeInterval(30 * 60)
        }

        do {
            try store.save(event, span: item.repeatRule == nil ? .thisEvent : .futureEvents)
        } catch {
            throw CalendarWriteError.saveFailed(error.localizedDescription)
        }
        guard let identifier = event.eventIdentifier else {
            throw CalendarWriteError.saveFailed("日历没有返回事件 id")
        }
        return identifier
    }

    /// 删除待办时同步移除对应的日历事件；重复事件删整组
    static func delete(eventID: String) async {
        guard await requestAccess() else { return }
        guard let event = store.event(withIdentifier: eventID) else { return }
        let span: EKSpan = (event.recurrenceRules?.isEmpty == false) ? .futureEvents : .thisEvent
        try? store.remove(event, span: span)
    }

    private static func recurrence(_ rule: RepeatRule?) -> [EKRecurrenceRule]? {
        guard let rule else { return nil }
        let frequency: EKRecurrenceFrequency
        switch rule {
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        }
        return [EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)]
    }
}
