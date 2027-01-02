import SwiftUI
import UserNotifications
import Foundation

@main
struct GameMateApp: App {
    @State private var settings = SettingsStore()
    @State private var todos = TodoStore.shared
    @State private var diary = DiaryStore.shared
    @State private var player = AudioPlayerService.shared
    @State private var stock = StockStore.shared
    /// 助手是 App 级的：对话状态不该跟着某个页面重建
    @State private var assistant = AssistantViewModel()
    /// 导航 / 使用统计 / 活动监控 / 动作收据都是 App 级单例：
    /// 必须在根节点完整注入，任何深度的子页面读 @Environment 都不会缺对象。
    @State private var router = AppRouter.shared
    @State private var usage = AppUsageTracker.shared
    @State private var activity = ActivityMonitorService.shared
    @State private var receipts = ActionReceiptStore.shared
    /// Phase 3.5：深度任务的执行与历史都是 App 级状态，切页面 / 切后台都不该丢
    @State private var deepTasks = DeepTaskCenter.shared
    /// 回前台补跑简报要用它判断「真的回到了前台」
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if WhalePreview.enabled { return }
        #endif
        // 让资讯/榜单封面在滚动和再次进入时命中缓存，减少重复解码造成的卡顿
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            diskPath: "gm.urlcache"
        )
        // CI 端到端测试用：只有带 -seedAPIKey 时才从环境变量读 Key
        AssistantViewModel.seedKeyFromEnvironmentIfNeeded()
        // 构建期内置的 ModelKeys.plist（CI 从 Secrets 写）：装完即用的默认 Key
        ModelKeySeed.apply()
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        // 三时段提醒已下线：启动时清掉升级前遗留的 pending / delivered 通知。
        LegacyNotificationCleanup.removeThreeSlotReminders()
        // 旧账本里还没投递的三时段占位也一起释放，避免继续占用主动消息预算。
        ProactiveBus.shared.clearScheduled(source: .threeSlotReminder)
        // Phase 3：后台刷新必须在启动早期同步注册（identifier 与 Info.plist 严格一致）
        BriefingScheduler.registerIfNeeded()
        BriefingScheduler.scheduleNext()
    }

    @ViewBuilder private var appRoot: some View {
        #if DEBUG && targetEnvironment(simulator)
        if WhalePreview.enabled {
            WhalePreview()
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            appRoot
                .environment(settings)
                .environment(todos)
                .environment(diary)
                .environment(player)
                .environment(stock)
                .environment(assistant)
                .environment(router)
                .environment(usage)
                .environment(activity)
                .environment(receipts)
                .environment(deepTasks)
                .tint(Theme.accent)
                .onOpenURL { url in
                    // 统一深链：小组件 / 锁屏 / 实时活动 / 通知都从这里进 AppRouter。
                    Task { @MainActor in
                        _ = AppRouter.shared.handle(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    #if DEBUG && targetEnvironment(simulator)
                    if WhalePreview.enabled { return }
                    #endif
                    switch phase {
                    case .active:
                        // iOS 不保证 BGAppRefreshTask 准点：回到前台时静默补跑一次，
                        // 静默期 / 未到订阅时间点 / 今天已生成过都会自己跳过，绝不打扰。
                        Task { @MainActor in
                            _ = await BriefingRunner.shared.runCatchUp()
                            BriefingScheduler.scheduleNext()
                        }
                    case .background:
                        BriefingScheduler.scheduleNext()
                    default:
                        break
                    }
                }
        }
    }
}

/// 默认跟随系统；只有截图流程会传 `-appearance light|dark` 把外观钉死
enum AppearanceOverride {
    static var forced: ColorScheme? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-appearance"),
              arguments.index(after: index) < arguments.endIndex else {
            return nil
        }
        switch arguments[arguments.index(after: index)] {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}
