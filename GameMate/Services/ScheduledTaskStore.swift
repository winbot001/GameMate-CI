import Foundation
import Observation
import UserNotifications

/// App 在前台时也把闹钟/定时任务的通知弹出来并响铃
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let identifier = notification.request.identifier
        if identifier.hasPrefix("habit-"),
           let slot = HabitReminderSlot(notificationIdentifier: identifier) {
            let dayKey = notification.request.content.userInfo["habit.dayKey"] as? String
            await MainActor.run {
                HabitReminderStore.shared.markDelivered(slot: slot, dayKey: dayKey, at: Date())
            }
        }
        return [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let identifier = response.notification.request.identifier
        if identifier.hasPrefix("habit-") {
            let request = response.notification.request
            let input = HabitReminderResponse(
                identifier: identifier,
                actionIdentifier: response.actionIdentifier,
                dayKey: request.content.userInfo["habit.dayKey"] as? String,
                draft: request.content.userInfo["habit.draft"] as? String
            )
            await MainActor.run {
                HabitReminderHandling.handle(input)
            }
            return
        }

        await MainActor.run {
            let router = AppRouter.shared
            if identifier.hasPrefix("task-") {
                router.tab = .home
                router.pendingProactiveOpen = true
            } else if identifier.hasPrefix("briefing-") {
                // Phase 3：简报通知直达「简报收件箱」，等价于 gamemate://inbox
                _ = router.handle(GameMateDeepLink.inboxURL)
            } else if identifier.hasPrefix("brief-") {
                // 简报通知直接唤起 Ask 层，不落到首页
                ConversationRouter.open(.notification("brief"))
            } else if identifier.hasPrefix("alarm-") {
                router.tab = .home
            }
        }
    }
}

/// 一次性闹钟：用本地通知在指定时间提醒。
/// 闹钟是用户显式要求的「这个点叫醒我」，是唯一豁免统一静默的通道。
enum AlarmScheduler {
    /// 排一个闹钟，返回通知 identifier（用来记收据、单条撤销）
    static func schedule(at date: Date, label: String) async -> String? {
        guard NotificationGate.shouldSchedule(at: date, channel: .alarm) else { return nil }
        let center = UNUserNotificationCenter.current()
        let current = await settings(center)
        if current.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let updated = await settings(center)
        guard updated.authorizationStatus == .authorized || updated.authorizationStatus == .provisional else {
            return nil
        }

        let content = UNMutableNotificationContent()
        content.title = "闹钟"
        content.body = label.isEmpty ? "时间到了" : label
        content.sound = .default

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let identifier = "alarm-\(UUID().uuidString)"
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: trigger
        )

        do {
            try await center.add(request)
            return identifier
        } catch {
            return nil
        }
    }

    /// 取消单个还没响的闹钟（撤销收据用）
    static func cancel(identifier: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    struct PendingAlarm {
        let id: String
        let body: String
        let date: Date?
    }

    static func pending() async -> [PendingAlarm] {
        let center = UNUserNotificationCenter.current()
        let requests = await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { continuation.resume(returning: $0) }
        }
        return requests.compactMap { request in
            guard request.identifier.hasPrefix("alarm-"),
                  let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
            return PendingAlarm(id: request.identifier, body: request.content.body, date: trigger.nextTriggerDate())
        }
        .sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    /// 取消所有还没响的闹钟
    static func cancelAll() async -> Int {
        let alarms = await pending()
        let identifiers = alarms.map(\.id)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        return identifiers.count
    }

    private static func settings(_ center: UNUserNotificationCenter) async -> UNNotificationSettings {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0) }
        }
    }
}

/// 用户自己定的定时任务：每天或每周固定时间提醒，并在打开 App 时让助手执行。
struct ScheduledTask: Identifiable, Codable, Hashable {
    var id = UUID()
    var prompt: String
    var hour: Int
    var minute: Int
    /// 1=周日 … 7=周六；nil 表示每天
    var weekdays: [Int]?
    var createdAt = Date()
    var lastRunKey: String?
}

/// 定时任务的「今天该不该跑」规则，抽出来便于单测。
enum ScheduledTaskRules {
    /// 错过时间后最多补跑 3 小时，避免深夜打开 App 收到早间新闻
    static let lateWindow: TimeInterval = 3 * 60 * 60

    static func slot(hour: Int, minute: Int, on date: Date, calendar: Calendar = .current) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        components.second = 0
        return calendar.date(from: components)
    }

    static func matchesWeekday(_ task: ScheduledTask, on date: Date, calendar: Calendar = .current) -> Bool {
        guard let weekdays = task.weekdays, !weekdays.isEmpty else { return true }
        return weekdays.contains(calendar.component(.weekday, from: date))
    }

    static func isDue(_ task: ScheduledTask, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard task.lastRunKey != dayKey(now, calendar: calendar) else { return false }
        guard matchesWeekday(task, on: now, calendar: calendar) else { return false }
        guard let slot = slot(hour: task.hour, minute: task.minute, on: now, calendar: calendar) else {
            return false
        }
        let elapsed = now.timeIntervalSince(slot)
        return elapsed >= 0 && elapsed <= lateWindow
    }

    /// 创建时今天的时间点已经过了：标记今天已跑，等下一个周期，别立刻补跑
    static func shouldStartNextCycle(
        _ task: ScheduledTask,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard matchesWeekday(task, on: now, calendar: calendar),
              let slot = slot(hour: task.hour, minute: task.minute, on: now, calendar: calendar) else {
            return false
        }
        return now >= slot
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

@MainActor
@Observable
final class ScheduledTaskStore {
    static let shared = ScheduledTaskStore()

    private(set) var tasks: [ScheduledTask] = []
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("scheduled_tasks.json")
        load()
    }

    @discardableResult
    func add(prompt: String, hour: Int, minute: Int, weekdays: [Int]?, now: Date = Date()) -> ScheduledTask? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let duplicate = tasks.contains {
            $0.prompt == trimmed && $0.hour == hour && $0.minute == minute && $0.weekdays == weekdays
        }
        guard !duplicate else { return nil }

        var task = ScheduledTask(prompt: trimmed, hour: hour, minute: minute, weekdays: weekdays)
        if ScheduledTaskRules.shouldStartNextCycle(task, now: now) {
            task.lastRunKey = ScheduledTaskRules.dayKey(now)
        }
        tasks.append(task)
        save()
        Task { await syncNotifications() }
        return task
    }

    func remove(id: UUID) {
        tasks.removeAll { $0.id == id }
        save()
        Task { await syncNotifications() }
    }

    @discardableResult
    func restore(_ incoming: [ScheduledTask]) -> Int {
        var added = 0
        for var task in incoming {
            if tasks.contains(where: { $0.id == task.id }) { continue }
            let duplicate = tasks.contains {
                $0.prompt == task.prompt
                    && $0.hour == task.hour
                    && $0.minute == task.minute
                    && $0.weekdays == task.weekdays
            }
            guard !duplicate else { continue }
            task.lastRunKey = nil
            tasks.append(task)
            added += 1
        }
        if added > 0 {
            save()
            Task { await syncNotifications() }
        }
        return added
    }

    func markRun(id: UUID, at date: Date = Date()) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].lastRunKey = ScheduledTaskRules.dayKey(date)
        save()
    }

    func dueTasks(now: Date = Date()) -> [ScheduledTask] {
        tasks.filter { ScheduledTaskRules.isDue($0, now: now) }
    }

    func describe(_ task: ScheduledTask) -> String {
        let time = String(format: "%02d:%02d", task.hour, task.minute)
        guard let weekdays = task.weekdays, !weekdays.isEmpty else {
            return "每天 \(time)"
        }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let labels = weekdays.sorted().compactMap { day -> String? in
            guard day >= 1, day <= 7 else { return nil }
            return "周" + names[day - 1]
        }
        return labels.joined(separator: "、") + " " + time
    }

    /// 权限从「未决定/拒绝」变成允许后，调用它把已有任务的通知补排一遍
    func resyncNotifications() async {
        await syncNotifications()
    }

    private func syncNotifications() async {
        let center = UNUserNotificationCenter.current()
        let settings = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0) }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        center.removePendingNotificationRequests(withIdentifiers: tasks.flatMap(Self.identifiers))

        for task in tasks {
            // 统一静默闸门：23:00–07:00 的重复触发器改到 07:00 再排。
            let gated = NotificationGate.gatedTime(
                hour: task.hour,
                minute: task.minute,
                channel: .scheduledTask
            )

            let content = UNMutableNotificationContent()
            content.title = "鲸"
            content.body = task.prompt
            content.sound = .default

            if let weekdays = task.weekdays, !weekdays.isEmpty {
                for weekday in weekdays {
                    var components = DateComponents()
                    components.weekday = weekday
                    components.hour = gated.hour
                    components.minute = gated.minute
                    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                    let request = UNNotificationRequest(
                        identifier: "task-\(task.id.uuidString)-\(weekday)",
                        content: content,
                        trigger: trigger
                    )
                    try? await center.add(request)
                }
            } else {
                var components = DateComponents()
                components.hour = gated.hour
                components.minute = gated.minute
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                let request = UNNotificationRequest(
                    identifier: "task-\(task.id.uuidString)-daily",
                    content: content,
                    trigger: trigger
                )
                try? await center.add(request)
            }
        }
    }

    private static func identifiers(_ task: ScheduledTask) -> [String] {
        if let weekdays = task.weekdays, !weekdays.isEmpty {
            return weekdays.map { "task-\(task.id.uuidString)-\($0)" } + ["task-\(task.id.uuidString)-daily"]
        }
        return ["task-\(task.id.uuidString)-daily"]
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        tasks = (try? JSONDecoder().decode([ScheduledTask].self, from: data)) ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tasks) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}