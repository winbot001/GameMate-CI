import Foundation
import UserNotifications

/// 待办到期提醒：每次数据变动后整体重排，简单且不会留下孤儿通知。
/// 所有排程先经过 `ProactiveBus`：静默、全天 3 条预算、内容去重与优先级统一在这里判断。
enum Reminders {
    private static let prefix = "todo-"

    static func sync(_ items: [TodoItem]) async {
        // 截图 / 自动化启动时不要弹「允许通知」：种子待办会触发系统授权框，
        // 框会盖住整张截图，而且 CI 上没人能点它。
        guard !ScreenshotMode.isScreenshotRun else { return }

        let center = UNUserNotificationCenter.current()
        let dueItems = items
            .filter { !$0.isDone && ($0.dueDate ?? .distantPast) > Date() }
            .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }

        // 权限只由用户主动动作请求（答案卡动作 / 设置里的提醒开关），
        // 冷启动和待办数据变化都不再弹系统授权框。
        let status = await authorizationStatus(center)
        guard status == .authorized || status == .provisional else { return }

        let pending = await pendingRequests(center)
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ours.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ours)
        }
        // 本次会整体重排，先让出旧占位；已投递的记录保留，继续占今天的预算。
        ProactiveBus.shared.clearScheduled(source: .todoDue)

        for item in dueItems {
            guard let due = item.dueDate else { continue }
            // 统一静默闸门：23:00–07:00 到期的待办不打扰，顺延到 07:00。
            // 已经过了顺延时间的（例如昨天 23:15 的到期）不再补排，避免一开 App 就连环响。
            let fire = NotificationGate.nextAllowedDate(after: due, channel: .todoDue)
            guard fire > Date() else { continue }

            let request = ProactiveRequest(
                source: .todoDue,
                key: prefix + item.id.uuidString,
                date: fire
            )
            let admission = ProactiveBus.shared.admit(request)
            guard admission.accepted else { continue }
            if !admission.evictedKeys.isEmpty {
                // 到期待办的优先级最高：被顶掉的时段提醒立即从系统队列撤掉。
                center.removePendingNotificationRequests(withIdentifiers: admission.evictedKeys)
                ProactiveBus.shared.evict(keys: admission.evictedKeys)
            }

            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.notes.isEmpty ? "该做这件事了" : item.notes
            content.sound = .default

            var components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            components.second = 0
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let notification = UNNotificationRequest(
                identifier: prefix + item.id.uuidString,
                content: content,
                trigger: trigger
            )
            do {
                try await center.add(notification)
                ProactiveBus.shared.recordScheduled(request)
            } catch {
                AppLog.error("待办到期提醒排程失败：\(error.localizedDescription)")
            }
        }
    }

    /// 取消某条待办的提醒（删除/完成时顺带清掉）
    static func cancel(id: UUID) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [prefix + id.uuidString])
    }

    private static func authorizationStatus(_ center: UNUserNotificationCenter) async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private static func pendingRequests(_ center: UNUserNotificationCenter) async -> [UNNotificationRequest] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests)
            }
        }
    }
}