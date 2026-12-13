import SwiftUI
import Foundation
import UIKit
import Combine

/// 深海鲸 2.0 的根容器：
/// 三个一级画布（今天 / 探索 / 足迹）+ 底部胶囊导航 + 中央常驻 AI 钮 + 全屏对话页（AskLayerView）。
struct RootView: View {
    @State private var router = AppRouter.shared
    @State private var bridge = CommandBridge.shared
    @State private var taskRunner = ScheduledTaskRunner.shared
    @State private var taskRuns = ScheduledTaskRunStore.shared
    @State private var showCall = false
    @State private var callOrigin: AppTab = .home
    @State private var showPlayer = ProcessInfo.processInfo.arguments.contains("-openPlayer")
    @State private var showMemory = false
    /// 访问过的页面才实例化，避免一启动就同时拉三页的网络
    @State private var visited: Set<AppTab> = [.home]

    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @State private var usage = AppUsageTracker.shared
    @State private var activity = ActivityMonitorService.shared
    @State private var receipts = ActionReceiptStore.shared
    /// 小组件快照的三个数据源：活人感状态 / 未闭环 / 实时活动
    @State private var experience = ExperienceStore.shared
    @State private var openLoops = OpenLoopStore.shared
    @State private var focusActivity = FocusLiveActivityController.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            AppBackground()

            canvases
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 底部 Chrome 的实体托底：从透明平滑过渡到画布底色，
            // 挡住滚到 Dock / TabBar 缝隙里的半截卡片（含底部安全区）。
            bottomScrim

            bottomChrome

            // 全站统一的 4 秒写入收据：任何页面的写入都走同一条底部提示
            receiptOverlay

            // 截图演示：三时段通知预览（只在带 -habitNotificationDemo 时出现）
            if ScreenshotMode.habitNotificationDemo {
                HabitNotificationPreviewStack()
                    .padding(.horizontal, Space.l)
                    .padding(.top, 56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: router.tab) { _, newTab in
            visited.insert(newTab)
            router.rememberTab()
            hideKeyboard()
            usage.enter(module(for: newTab))
        }
        .onChange(of: router.askPresented) { _, presented in
            // Ask 层单独算一段「鲸对话」时长
            usage.enter(presented ? .ask : module(for: router.tab))
        }
        .onChange(of: router.callRequest) { _, _ in
            guard !showCall else { return }
            callOrigin = router.tab
            showCall = true
        }
        .fullScreenCover(isPresented: $showCall, onDismiss: {
            router.tab = callOrigin
            visited.insert(callOrigin)
        }) {
            VoiceCallView()
                .interactiveDismissDisabled()
        }
        // 对话统一是全屏单页：Dock、卡片、深链、快捷动作都走同一个入口。
        .fullScreenCover(isPresented: askPresentedBinding) {
            AskLayerView()
        }
        .sheet(isPresented: $showPlayer, onDismiss: {
            usage.enter(router.askPresented ? .ask : module(for: router.tab))
        }) {
            MusicView()
                .onAppear { usage.enter(.music) }
        }
        .sheet(isPresented: $showMemory) {
            MemoryCenterView()
        }
        .preferredColorScheme(preferredScheme)
        .sensoryFeedback(.selection, trigger: router.tab)
        .task {
            // 截图流程的本地演示数据；正常运行不带参数，什么也不写
            HabitDemoSeeder.seedIfRequested(todos: todos)
            // 活动监测只在「足迹 › 状态」页可见时开启：
            // 全局启动 CMMotionActivityManager / CMPedometer 会让传感器整机常驻，是发热大户。
            usage.enter(module(for: router.tab))
            usage.markInteraction()
            routePendingCommand()
            // 冷启动就被深链唤起时，onChange 不会补发，这里消费一次
            consumeDeepLinkActions()
            // 小组件里轻点「完成」排下的动作，启动时消费一次；随后写一份最新快照
            WidgetSnapshotService.consumeWidgetActions(todos: todos, diary: diary, experience: experience, settings: settings)
            refreshWidgetSnapshot()
            focusActivity.syncWithSystem()
            // 先排通知：简报要等模型，不能让它拖住通知
            // 从图标进来也算「看到过」：先补记 openedAt，再对账，避免误判成两小时没点开。
            HabitReminderStore.shared.markImplicitlyOpened(now: Date())
            await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
            await ScheduledTaskStore.shared.resyncNotifications()
            // 主动消息跟着 App 走，不再依赖用户点开对话页
            await assistant.deliverBriefIfDue(todos: todos, diary: diary, settings: settings)
            await runScheduledTasks()
        }
        .task(id: scenePhase) {
            // App 开着跨过执行时间点时也要跑，不必等下次回到前台
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await runScheduledTasks()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .onChange(of: bridge.pending) { _, _ in
            routePendingCommand()
        }
        .onChange(of: router.pendingMemoryOpen) { _, open in
            guard open else { return }
            router.pendingMemoryOpen = false
            showMemory = true
        }
        .onAppear {
            // 恢复上次的页签时，别让画布区域空着
            visited.insert(router.tab)
            // 首帧已经渲染出来了：清掉启动标记，下次启动可以照常恢复页签
            router.markLaunchCompleted()
        }
        .onChange(of: scenePhase, initial: false) { _, phase in
            if phase == .background {
                usage.leave()
                activity.stop()
                return
            }
            guard phase == .active else { return }
            usage.markInteraction()
            usage.enter(router.askPresented ? .ask : module(for: router.tab))
            WidgetSnapshotService.consumeWidgetActions(todos: todos, diary: diary, experience: experience, settings: settings)
            refreshWidgetSnapshot()
            focusActivity.syncWithSystem()
            // 用户从图标主动进来一次，就算这一档有回应（对应评测 P1-6）
            HabitReminderStore.shared.markImplicitlyOpened(now: Date())
            Task {
                await Reminders.sync(todos.items)
                await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
                // 从系统设置里刚打开通知权限时，把已有待办提醒和定时任务补排上
                await ScheduledTaskStore.shared.resyncNotifications()
                await assistant.deliverBriefIfDue(todos: todos, diary: diary, settings: settings)
                await runScheduledTasks()
            }
        }
        // 时区 / 跨天 / 夏令时变化时重算下一次触发
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            Task { await HabitReminders.sync(todos: todos, diary: diary, settings: settings) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await HabitReminders.sync(todos: todos, diary: diary, settings: settings) }
        }
        // MARK: - 小组件快照 / 实时活动
        //
        // 待办、日记、步数、未闭环、早晚仪式任一变化都刷新快照，
        // 让主屏 / 锁屏上的鲸和 App 内保持同一份今天。
        .onChange(of: todos.items) { _, _ in
            refreshWidgetSnapshot()
        }
        .onChange(of: diary.entries) { _, _ in
            refreshWidgetSnapshot()
        }
        .onChange(of: activity.snapshot) { _, _ in
            refreshWidgetSnapshot()
        }
        .onChange(of: experience.data) { _, _ in
            refreshWidgetSnapshot()
        }
        .onChange(of: openLoops.revision) { _, _ in
            refreshWidgetSnapshot()
        }
        .onChange(of: router.pendingCompleteOneThing) { _, pending in
            guard pending else { return }
            router.pendingCompleteOneThing = false
            completeOneThingFromDeepLink()
        }
        .onChange(of: router.pendingEndFocus) { _, pending in
            guard pending else { return }
            router.pendingEndFocus = false
            Task { await focusActivity.end(completed: false) }
            refreshWidgetSnapshot()
        }
    }

    // MARK: - 三个画布

    /// 全屏对话的开关：SwiftUI 只负责「关」，打开仍由 ConversationRouter / AppRouter 触发。
    private var askPresentedBinding: Binding<Bool> {
        Binding(
            get: { router.askPresented },
            set: { presented in
                if !presented { router.closeAsk() }
            }
        )
    }

    private var canvases: some View {
        ZStack {
            if visited.contains(.home) || router.tab == .home {
                DashboardView()
                    .opacity(router.tab == .home ? 1 : 0)
                    .allowsHitTesting(router.tab == .home && !router.askPresented)
                    .accessibilityHidden(router.tab != .home)
            }
            if visited.contains(.discover) || router.tab == .discover {
                DiscoverView()
                    .opacity(router.tab == .discover ? 1 : 0)
                    .allowsHitTesting(router.tab == .discover && !router.askPresented)
                    .accessibilityHidden(router.tab != .discover)
            }
            if visited.contains(.notes) || router.tab == .notes {
                NotesView()
                    .opacity(router.tab == .notes ? 1 : 0)
                    .allowsHitTesting(router.tab == .notes && !router.askPresented)
                    .accessibilityHidden(router.tab != .notes)
            }
        }
    }

    // MARK: - 底部

    /// 底部 Chrome 的渐变托底：上缘完全透明，越往下越实，最后一段用画布底色收口。
    /// 不做材质（Material），避免滚动时每帧重新合成模糊层。
    private var bottomScrim: some View {
        LinearGradient(
            stops: [
                .init(color: Theme.bg.opacity(0), location: 0),
                .init(color: Theme.bg.opacity(0.55), location: 0.32),
                .init(color: Theme.bg.opacity(0.94), location: 0.72),
                .init(color: Theme.bg, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: 176)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bottomChrome: some View {
        VStack(spacing: Space.s) {
            PersistentMusicBar { showPlayer = true }
            // v1 结构：Spotlight AI Dock 常驻在 3 段 Dock 正上方
            SpotlightAIDock()
            CapsuleTabBar()
        }
        .padding(.bottom, 6)
        .animation(.easeOut(duration: 0.2), value: player.source)
    }

    /// 全站收据条：读 ActionReceiptStore，每 0.25 秒重算倒计时。
    /// 没有可撤销收据时完全不挂 TimelineView，避免 0.25 秒空转让浮层持续重绘。
    @ViewBuilder
    private var receiptOverlay: some View {
        if hasLiveReceipt || ScreenshotMode.receiptDemo {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    if let receipt = receipts.liveUndoable(at: context.date) {
                        ReceiptToast(
                            receipt: receipt,
                            now: context.date,
                            queuedCount: receipts.pendingUndoableCount(at: context.date)
                        ) {
                            undoReceipt(receipt)
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.bottom, 150)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if ScreenshotMode.receiptDemo {
                        ReceiptToast(receipt: ScreenshotMode.demoReceipt(now: context.date), now: context.date) {
                            // 截图态：不落盘
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.bottom, 150)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .animation(.easeOut(duration: 0.2), value: receipts.receipts.first?.id)
        }
    }

    private var hasLiveReceipt: Bool {
        receipts.receipts.contains { $0.isUndoableNow(at: Date()) }
    }

    private func undoReceipt(_ receipt: ActionReceipt) {
        Task { @MainActor in
            guard await receipts.undo(id: receipt.id, todos: todos, diary: diary) != nil else { return }
            Haptics.selection()
        }
    }

    /// 到点的定时任务：让助手按用户定下的指令跑一轮，结果留在对话页
    @MainActor
    private func runScheduledTasks() async {
        guard !taskRunner.isRunning else { return }
        for task in ScheduledTaskStore.shared.dueTasks() {
            let finished = await taskRunner.run(
                task,
                settings: settings,
                todos: todos,
                diary: diary
            )
            guard finished else { break }
            ScheduledTaskStore.shared.markRun(id: task.id)
        }
    }

    private func module(for tab: AppTab) -> UsageModule {
        switch tab {
        case .home: return .today
        case .discover: return .discover
        case .notes: return .footprint
        }
    }

    // MARK: - 小组件 / 实时活动

    private func refreshWidgetSnapshot() {
        WidgetSnapshotService.refresh(todos: todos, diary: diary, experience: experience, settings: settings)
    }

    /// 冷启动时消费实时活动深链动作；运行中由 onChange 消费。
    private func consumeDeepLinkActions() {
        if router.pendingCompleteOneThing {
            router.pendingCompleteOneThing = false
            completeOneThingFromDeepLink()
        }
        if router.pendingEndFocus {
            router.pendingEndFocus = false
            Task { await focusActivity.end(completed: false) }
            refreshWidgetSnapshot()
        }
    }

    /// 实时活动 / 小组件深链「完成今天那件事」：与 CompleteOneThingIntent 走同一套规则。
    private func completeOneThingFromDeepLink() {
        let snapshot = WidgetSnapshotStore.app.load()
        let plan = CompleteOneThingLogic.plan(for: snapshot)

        switch plan {
        case .completeTodo(let id):
            if let todoID = UUID(uuidString: id),
               let index = todos.items.firstIndex(where: { $0.id == todoID }) {
                let item = todos.items[index]
                if !item.isDone {
                    todos.toggle(item)
                    receipts.record(
                        action: "todo.complete",
                        target: item.title,
                        summary: "完成「\(item.title)」",
                        payload: .restoreTodo(item, index: index)
                    )
                    Haptics.success()
                }
            }

        case .markSnapshotDone:
            var updated = snapshot ?? WidgetSnapshot()
            updated.oneThingDone = true
            WidgetSnapshotStore.app.save(updated)
            OneThingManualDoneStore.markDone()

        case .alreadyDone, .nothingToDo:
            break
        }

        if plan != .alreadyDone, plan != .nothingToDo {
            Task { await focusActivity.end(completed: true) }
        }
        refreshWidgetSnapshot()
    }

    private var preferredScheme: ColorScheme? {
        AppearanceOverride.forced ?? settings.appearance.colorScheme
    }

    /// 快捷指令递进来的命令：待办在这里直接写，问题交给 Ask 层
    private func routePendingCommand() {
        guard let command = bridge.pending else { return }

        switch command {
        case .ask(let text):
            bridge.pending = nil
            ConversationRouter.open(.siri(prompt: text, context: currentContext()))

        case .focusInput:
            bridge.pending = nil
            ConversationRouter.open(.siri(prompt: nil, context: currentContext()))

        case .startCall:
            bridge.pending = nil
            router.requestCall()

        case .addDiary(let text):
            bridge.pending = nil
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            var entry = DiaryEntry()
            entry.text = trimmed
            diary.add(entry)

        case .addTodo(let title, let due):
            bridge.pending = nil

            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            var item = TodoItem()
            item.title = trimmed
            if let due, !due.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let date = NaturalDate.parse(due) {
                    item.dueDate = date
                } else {
                    // 解析不出也别丢：把原话记进备注，用户之后还能手动改
                    item.notes = "时间：\(due)"
                }
            }
            todos.add(item)
            router.tab = .notes
            visited.insert(.notes)
        }
    }

    private func currentContext() -> AskContext {
        var context = AskContext(tab: router.tab.title)
        if player.source != .none, !player.title.isEmpty {
            context.musicTitle = player.title
        }
        return context
    }
}
