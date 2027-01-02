import SwiftUI
import Foundation
import UIKit
import Combine

/// 保留访问过的页面及其阅读位置，底部操作组按实际高度占用安全区。
struct RootView: View {
    @State private var router = AppRouter.shared
    @State private var bridge = CommandBridge.shared
    @State private var taskRunner = ScheduledTaskRunner.shared
    @State private var taskRuns = ScheduledTaskRunStore.shared
    @State private var keyboardVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showPlayer = ProcessInfo.processInfo.arguments.contains("-openPlayer")
    @State private var showMemory = false
    @State private var showActions = false
    /// 首次访问再创建页面，返回时保留原有浏览位置。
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

    var body: some View {
        VStack(spacing: 0) {
            canvases.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !keyboardVisible {
                if router.askPresented { bottomChrome }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppBackground())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !keyboardVisible && !router.askPresented { bottomChrome }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let call = router.voiceSession, call.isMinimized {
                VoiceReturnBar(work: call)
            }
        }
        .accessibilityHidden(router.voiceSession?.isMinimized == false)
        .overlay {
            if let call = router.voiceSession {
                // 收起只改变可见性，音频服务和识别任务始终属于同一个视图。
                VoiceCallView(work: call)
                    .id(call.id)
                    .opacity(call.isMinimized ? 0 : 1)
                    .allowsHitTesting(!call.isMinimized)
                    .accessibilityHidden(call.isMinimized)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: call.isMinimized)
            }
        }
        .sheet(item: $router.voiceReport) { record in
            VoiceHistorySheet(initial: record)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onChange(of: router.tab) { _, newTab in
            visited.insert(newTab)
            router.rememberTab()
            hideKeyboard()
            usage.enter(module(for: newTab))
        }
        .onChange(of: router.askPresented) { _, presented in
            // 鲸对话单独算一段时长；收起后落回原页面
            if !presented {
                keyboardVisible = false
                hideKeyboard()
            }
            usage.enter(presented ? .ask : module(for: router.tab))
        }
        .onChange(of: router.callRequest) { _, _ in
            hideKeyboard()
            if router.voiceSession == nil {
                router.voiceSession = VoiceCallWork(context: router.callContext)
            }
        }
        // 对话统一是全屏单页：Dock、卡片、深链、快捷动作都走同一个入口。
        .fullScreenCover(isPresented: $showPlayer, onDismiss: {
            usage.enter(router.askPresented ? .ask : module(for: router.tab))
        }) {
            MistDeckView()
                .onAppear { usage.enter(.music) }
        }
        .sheet(isPresented: $showMemory) {
            MemoryCenterView()
        }
        .sheet(isPresented: $showActions) {
            AssistantActionsView()
        }
        .preferredColorScheme(preferredScheme)
        .sensoryFeedback(.selection, trigger: router.tab)
        .task {
            // 截图流程的本地演示数据；正常运行不带参数，什么也不写
            HabitDemoSeeder.seedIfRequested(todos: todos)
            if ScreenshotMode.seedMistDemo || (ScreenshotMode.seedFootprintDemo && !ProcessInfo.processInfo.arguments.contains("-whalePreview")) {
                MistDemoSeeder.seedIfRequested(inbox: BriefingInboxStore.shared, todos: todos, diary: diary)
            }
            player.applyScreenshotDemoIfNeeded()
            activity.applyScreenshotDemoIfNeeded()
            usage.applyScreenshotDemoIfNeeded()
            experience.seedScreenshotDemoIfNeeded()
            if ScreenshotMode.openActions {
                if receipts.receipts.isEmpty {
                    receipts.record(action: "todo.add", target: "整理产品调研笔记", summary: "新建待办「整理产品调研笔记」", undoable: false)
                    receipts.record(action: "diary.write", target: "傍晚", summary: "写了一条日记", undoable: false)
                    receipts.record(action: "rule.add", target: "涉及数字时附来源", summary: "记住规则：涉及数字时附来源", undoable: false)
                }
                showActions = true
            }
            // 活动监测只在「足迹 › 状态」页可见时开启：
            // 全局启动 CMMotionActivityManager / CMPedometer 会让传感器整机常驻，是发热大户。
            usage.enter(module(for: router.tab))
            usage.markInteraction()
            routePendingCommand()
            // 冷启动就被深链唤起时，onChange 不会补发，这里消费一次
            // 小组件里轻点「完成」排下的动作，启动时消费一次；随后写一份最新快照
            refreshWidgetSnapshot()
            // 先排通知：简报要等模型，不能让它拖住通知
            await ScheduledTaskStore.shared.resyncNotifications()
            // 主动消息跟着 App 走，不再依赖用户点开对话页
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
        .onChange(of: router.pendingMemoryOpen, initial: true) { _, open in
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
            refreshWidgetSnapshot()
            Task {
                await Reminders.sync(todos.items)
                // 从系统设置里刚打开通知权限时，把已有待办提醒和定时任务补排上
                await ScheduledTaskStore.shared.resyncNotifications()
                await runScheduledTasks()
            }
        }
        // MARK: - 小组件快照 / 实时活动
        //
        // 待办、日记、步数、未闭环、早间仪式任一变化都刷新快照，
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
    }

    // MARK: - 四个常驻页与全屏问鲸

    private var canvases: some View {
        ZStack {
            if visited.contains(.home) || router.tab == .home {
                MistHomeView(openPlayer: { showPlayer = true })
                    .opacity(showHome ? 1 : 0)
                    .allowsHitTesting(showHome)
                    .accessibilityHidden(!showHome)
            }
            if visited.contains(.discover) || router.tab == .discover {
                DiscoverView()
                    .opacity(showDiscover ? 1 : 0)
                    .allowsHitTesting(showDiscover)
                    .accessibilityHidden(!showDiscover)
            }
            if visited.contains(.actions) || router.tab == .actions {
                WorkDashboardView()
                    .opacity(showWork ? 1 : 0)
                    .allowsHitTesting(showWork)
                    .accessibilityHidden(!showWork)
            }
            if visited.contains(.notes) || router.tab == .notes {
                NotesView()
                    .opacity(showNotes ? 1 : 0)
                    .allowsHitTesting(showNotes)
                    .accessibilityHidden(!showNotes)
            }
            if router.askPresented {
                AssistantView(
                    compact: false,
                    showsCloseButton: false,
                    standalonePage: false,
                    bottomReservedHeight: 0
                )
                .background(AppBackground())
                .zIndex(1)
            }
        }
    }

    private var showHome: Bool { !router.askPresented && router.tab == .home }
    private var showDiscover: Bool { !router.askPresented && router.tab == .discover }
    private var showWork: Bool { !router.askPresented && router.tab == .actions }
    private var showNotes: Bool { !router.askPresented && router.tab == .notes }

    // MARK: - 底部

    private var bottomChrome: some View {
        VStack(spacing: 6) {
            receiptOverlay
                .frame(maxWidth: 820)
            // 今天页已有播放器，其他常驻页在底栏上方显示迷你条。
            if player.source != .none && router.activeTab != .home && !router.askPresented {
                MiniMusicBar { showPlayer = true }
                    .frame(maxWidth: 820)
            }
            CapsuleTabBar()
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.source)
    }

    /// 全站收据条：读 ActionReceiptStore，每 0.25 秒重算倒计时。
    /// 没有可撤销收据时完全不挂 TimelineView，避免 0.25 秒空转让浮层持续重绘。
    @ViewBuilder
    private var receiptOverlay: some View {
        if hasLiveReceipt || ScreenshotMode.receiptDemo {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                if let receipt = receipts.liveUndoable(at: context.date) {
                    ReceiptToast(
                        receipt: receipt,
                        now: context.date,
                        queuedCount: receipts.pendingUndoableCount(at: context.date)
                    ) {
                        undoReceipt(receipt)
                    }
                    .padding(.horizontal, Space.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if ScreenshotMode.receiptDemo {
                    ReceiptToast(receipt: ScreenshotMode.demoReceipt(now: context.date), now: context.date) {
                        // 截图态：不落盘
                    }
                    .padding(.horizontal, Space.l)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: receipts.receipts.first?.id)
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
        case .actions: return .footprint // 延续原「足迹 › 待办」的使用时长统计
        case .notes: return .footprint
        case .whale: return .ask
        }
    }

    // MARK: - 小组件 / 实时活动

    private func refreshWidgetSnapshot() {
        WidgetSnapshotService.refresh(todos: todos, diary: diary, experience: experience)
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
            router.pendingWorkTodoID = item.id
            router.select(.actions)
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

