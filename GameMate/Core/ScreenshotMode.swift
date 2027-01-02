import Foundation

/// CI 截图 / 演示用的启动开关。只有带对应参数时才生效，正常运行完全不受影响。
enum ScreenshotMode {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    /// 截图 / 自动化流程：不要弹系统权限框，否则截图会被弹框挡住。
    static var isScreenshotRun: Bool {
        arguments.contains("-startTab")
            || arguments.contains("-appearance")
            || arguments.contains("-seedHabitDemo")
            || arguments.contains("-seedChatDemo")
            || arguments.contains("-seedMistDemo")
            || arguments.contains("-seedMusicDemo")
            || arguments.contains("-seedDiscoverDemo")
            || arguments.contains("-seedFootprintDemo")
            || arguments.contains("-openAddPanel")
            || arguments.contains("-openBriefing")
            || arguments.contains("-openActions")
            || arguments.contains("-openBubbleMenu")
            || arguments.contains("-todayPeriod")
    }

    /// 截图用：固定今天页时段背景（`-todayPeriod morning|noon|evening`），正常运行返回 nil。
    static var todayPeriodOverride: TodayPeriod? {
        TodayPeriodSchedule.launchOverride(arguments: arguments)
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

    /// 对话页使用本地内存长文样例，验证全屏自然滚动且不触碰真实会话。
    static var seedChatDemo: Bool { arguments.contains("-seedChatDemo") }

    /// 截图用：打开第一条鲸回复的「复制 / 朗读」气泡菜单（只在演示对话下生效）。
    static var openBubbleMenu: Bool { arguments.contains("-openBubbleMenu") }

    /// 雾光 Phase 1 截图：写入两条演示简报，并在空数据时展示演示主动提醒 / 行情。
    static var seedMistDemo: Bool { arguments.contains("-seedMistDemo") }

    /// 雾光 Phase 1 截图：让黑胶组件 / 迷你条 / 唱片页显示一条演示曲目（不播放声音、不读真实文件）。
    static var seedMusicDemo: Bool { arguments.contains("-seedMusicDemo") }

    /// 设置页直接弹出（截图用）。
    static var openSettings: Bool { arguments.contains("-openSettings") }

    /// 鲸的记忆中心直接弹出（截图用）。
    static var openMemoryCenter: Bool { arguments.contains("-openMemoryCenter") }

    /// 雾光 Phase 2 截图：打开对话「+」面板（四项）。
    static var openAddPanel: Bool { arguments.contains("-openAddPanel") || arguments.contains("-openQuickSkills") }
    /// 雾光 Phase 2 截图：足迹演示数据（步数 / 时间轴 / 待办 / 日记）。
    static var seedFootprintDemo: Bool { arguments.contains("-seedFootprintDemo") }
    /// 雾光 Phase 2 截图：打开周结算。
    static var footprintWeekDemo: Bool { arguments.contains("-footprintWeek") }
    /// 雾光 Phase 2 截图：直接打开简报收件箱。
    static var openBriefing: Bool { arguments.contains("-openBriefing") }
    /// 雾光 Phase 2 截图：演示简报全部标为已读（联动今天/探索红点归零）。
    static var briefingReadDemo: Bool { arguments.contains("-briefingReadDemo") }
    /// 雾光 Phase 2 截图：直接打开设置里的助手动作页。
    static var openActions: Bool { arguments.contains("-openActions") }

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