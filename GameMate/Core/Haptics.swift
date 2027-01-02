import UIKit

/// 全站统一的三档触感：
/// - `selection`：轻点 / 选择 / 切页；
/// - `success`：写入完成（收据出现的那一刻）；
/// - `attention`：需要用户看一眼（权限失败、删除确认、错误提示）。
///
/// 页面不要再各自 new 反馈生成器，语义统一走这里。
enum Haptics {
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func attention() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}