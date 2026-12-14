import Foundation
import UserNotifications

/// 三时段提醒（P2a）已下线，但旧版本可能还给用户排了通知。
/// 启动时按 identifier 前缀清掉，避免升级后仍然弹旧提醒。
enum LegacyNotificationCleanup {
    private static let identifierPrefixes = ["habit.", "habit-"]

    static func removeThreeSlotReminders() {
        let center = UNUserNotificationCenter.current()

        center.getPendingNotificationRequests { requests in
            let stale = requests.map(\.identifier).filter(isThreeSlotReminder)
            guard !stale.isEmpty else { return }
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: stale)
        }

        center.getDeliveredNotifications { notifications in
            let stale = notifications.map(\.request.identifier).filter(isThreeSlotReminder)
            guard !stale.isEmpty else { return }
            UNUserNotificationCenter.current()
                .removeDeliveredNotifications(withIdentifiers: stale)
        }
    }

    private static func isThreeSlotReminder(_ identifier: String) -> Bool {
        identifierPrefixes.contains { identifier.hasPrefix($0) }
    }
}