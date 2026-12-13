import Foundation

/// CI 截图 / 演示用的启动开关。只有带对应参数时才生效，正常运行完全不受影响。
enum ScreenshotMode {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    /// 截图 / 自动化流程：不要弹系统权限框，否则截图会被弹框挡住。
    static var isScreenshotRun: Bool {
        arguments.contains("-startTab")
            || arguments.contains("-appearance")
            || arguments.contains("-seedHabitDemo")
    }

    /// 首次启动时写入两条演示待办，让答案卡有真实数据可展示。
    static var seedHabitDemo: Bool { arguments.contains("-seedHabitDemo") }
    /// Dock 建议面板默认展开。
    static var openDockSuggestions: Bool { arguments.contains("-openDockSuggestions") }
    /// 快捷技能面板默认展开（截图用，不改变正常流程）。
    static var openQuickSkills: Bool { arguments.contains("-openQuickSkills") }
    /// 按住说话状态默认展示（不真正启动识别）。
    static var pushToTalkDemo: Bool { arguments.contains("-pushToTalkDemo") }
    /// 底部收据条默认展示（稳定倒计时，不落盘）。
    static var receiptDemo: Bool { arguments.contains("-receiptDemo") }

    /// 探索页用本地演示资讯，避免截图依赖网络。
    static var seedDiscoverDemo: Bool { arguments.contains("-seedDiscoverDemo") }

    /// 下拉刷新进度条常驻（截图用，不发起网络请求）。
    static var discoverRefreshDemo: Bool { arguments.contains("-discoverRefreshDemo") }

    /// 设置页直接弹出（截图用）。
    static var openSettings: Bool { arguments.contains("-openSettings") }

    /// 鲸的记忆中心直接弹出（截图用）。
    static var openMemoryCenter: Bool { arguments.contains("-openMemoryCenter") }

    /// 今日一刻强制展示某一种（截图用）：`-dailyMomentKind quiz|excerpt|quote`。
    static var dailyMomentKind: DailyMomentKind? {
        guard let index = arguments.firstIndex(of: "-dailyMomentKind"),
              arguments.index(after: index) < arguments.endIndex else { return nil }
        return DailyMomentKind(rawValue: arguments[arguments.index(after: index)])
    }

    /// 今日一刻 / 记忆中心截图时不要被早晚仪式全屏盖住。
    static var suppressRitual: Bool {
        dailyMomentKind != nil || openMemoryCenter
    }

    /// 首次答案卡动作后的权限说明弹层直接展示（截图用，不请求系统权限）。
    static var habitPermissionPrimer: Bool { arguments.contains("-habitPermissionPrimer") }

    /// 三时段通知预览叠层（截图用，使用本地演示数据，不排真实通知）。
    static var habitNotificationDemo: Bool { arguments.contains("-habitNotificationDemo") }

    /// 设置页展示降频暂停状态（截图用，写入演示暂停状态）。
    static var habitDegradedDemo: Bool { arguments.contains("-habitDegradedDemo") }

    /// 截图用的稳定收据：倒计时固定停在一个数字上，不写入任何数据。
    static func demoReceipt(now: Date) -> ActionReceipt {
        return ActionReceipt(
            action: "focus.complete",
            target: "25 分钟",
            summary: "已记录 · 专注 25 分钟",
            createdAt: now.addingTimeInterval(-1),
            undoable: true,
            payload: .removeDiary(UUID())
        )
    }
}

/// 截图流程用的本地种子数据：只在第一次带 `-seedHabitDemo` 启动时写入。
@MainActor
enum HabitDemoSeeder {
    private static let key = "gm.habitDemoSeed.v1"

    static func seedIfRequested(todos: TodoStore) {
        guard ScreenshotMode.seedHabitDemo else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)

        let now = Date()

        var first = TodoItem()
        first.title = "收尾昨晚的 SwiftUI 笔记"
        first.dueDate = now.addingTimeInterval(12 * 60)
        first.priority = .high
        first.createdAt = now.addingTimeInterval(-3600)
        todos.add(first)

        var second = TodoItem()
        second.title = "给妈妈回个电话"
        second.dueDate = now.addingTimeInterval(3 * 3600)
        second.createdAt = now.addingTimeInterval(-1800)
        todos.add(second)
    }
}