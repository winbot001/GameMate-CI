import SwiftUI
import UIKit
import Foundation

/// 今天：一张玻璃态 AI 简报卡 + 一块不透明的「今日画布」。
/// 画布只放此刻最有用的东西：到期待办（两列）、自选异动一行、今日一刻。
struct DashboardView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(StockStore.self) private var stock
    @Environment(AudioPlayerService.self) private var player

    private enum SheetTarget: String, Identifiable {
        case weather
        case library
        case stock
        case proactive
        case settings
        case memoryCenter
        case quickNote
        case quickWin
        case diaryDraft
        /// Phase 3：简报收件箱 / 本地资料库（全屏页，不占底部 Tab）
        case briefing
        case knowledge

        var id: String { rawValue }
    }

    @State private var router = AppRouter.shared
    @StateObject private var location = LocationProvider()
    @State private var weather = WeatherViewModel()
    @State private var watchQuotes: [StockQuote] = []
    @State private var scheduled = ScheduledTaskStore.shared
    /// Phase 3：简报收件箱（今天页入口卡只读它，有未读才显式提示）
    @State private var briefingInbox = BriefingInboxStore.shared
    @State private var watchTrends: [String: [Double]] = [:]
    @State private var quoteError: String?
    @State private var showWhy = false
    /// 夜间微日记：写入后的收据与撤销窗口
    @State private var nightSaved = false
    @State private var nightReceipt: ActionReceipt?
    @State private var sheet: SheetTarget?
    @State private var focus = FocusSessionStore.shared
    /// 下拉刷新：单飞 + 进度反馈 + 失败保留旧内容
    @State private var isRefreshing = false
    @State private var refreshNote: String?
    /// 「换一件」轮换在刷新后回到第一候选
    @State private var answerRefreshToken = 0
    /// 从夜间通知「改一句」带进来的草稿
    @State private var pendingDraftText: String?
    /// 首次答案卡动作后的一次性权限说明
    @State private var showReminderPrimer = false

    // MARK: - 活人感 3.0
    @State private var experience = ExperienceStore.shared
    @State private var activity = ActivityMonitorService.shared
    @State private var usage = AppUsageTracker.shared
    @State private var aliveSteps = 0
    @State private var aliveWorkoutSeconds: TimeInterval = 0
    @State private var ritual: RitualKind?
    @State private var ritualDeferred = false
    @State private var deferredSheet: SheetTarget?
    @State private var ritualCard = RitualCard.fallback
    /// 仪式卡「展示」时锁定的那条候选：点「开始」只处理这一条，不会因为排序变化误完成另一条
    @State private var ritualCandidate: AnswerCandidate?
    /// 仪式「开始」后落到今天页的接力态（「正在做：X」），避免 5 秒内重复同一句 reason
    @State private var ritualHandoff: AnswerCardHandoff?
    /// 仪式卡按钮防连点
    @State private var ritualThrottle = TapThrottle()
    /// 撤下答案卡前的二次确认
    @State private var confirmRetract = false
    /// 待撤下的那张卡标题（确认弹窗里用）
    @State private var retractTitle = ""
    @State private var ritualLines: [String] = []
    @State private var orderReasonExpiresAt = Date()
    @State private var quizState: DailyQuizState?
    /// 首帧 quizState 还没读出来时先别展示「划掉」替代卡
    @State private var quizLoaded = false
    /// 记忆 sheet 关闭后 +1，入口行的条数跟着重新读
    @State private var memoryRevision = 0
    /// 滚动期间绝不重算候选：只在 todos / 定时任务 / 体验数据变化时更新。
    @State private var cachedAnswerCandidates: [AnswerCandidate] = []
    @State private var cachedOrder = TodayCardOrder(briefFirst: false, reason: nil)
    @State private var cachedNightDraft = ""
    @State private var lastExperienceDay = ExperienceCalendar.dayKey(Date())
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        screenWithLocationObservers
            .alert("每天三条，够用就好", isPresented: $showReminderPrimer) {
                Button("开启提醒") { enableHabitReminders() }
                Button("以后再说", role: .cancel) {}
            } message: {
                Text("鲸会在 07:30 说一句早安，12:30 问一句状态，21:30 把今天的微日记草稿收进来。只在本机排程，随时可以在设置里关掉。")
            }
    }

    // MARK: - 屏幕修饰符链（每个表达式最多 1–2 个修饰符）

    private var baseScreen: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                AnyView(mainContent(proxy: proxy))
            }
        }
    }

    private var screenWithCover: some View {
        baseScreen.fullScreenCover(item: $ritual, onDismiss: {
            if let queued = deferredSheet {
                deferredSheet = nil
                sheet = queued
            } else if ritualDeferred {
                maybeShowRitual()
            }
        }) { kind in
            AnyView(ritualContent(for: kind))
        }
    }

    private var screenWithSheet: some View {
        screenWithCover.sheet(item: $sheet, onDismiss: {
            // 记忆可能刚在 sheet 里被新增 / 删除 / 隐藏，入口行条数重新读一次
            memoryRevision += 1
        }) { target in
            AnyView(sheetContent(for: target))
        }
    }

    private var screenWithObservers: some View {
        screenWithSheet
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    experience.markBackground()
                } else if phase == .active {
                    experience.markActive()
                    Task {
                        await refreshActivitySnapshot()
                        refreshExperience()
                        maybeShowRitual()
                    }
                }
            }
            .onChange(of: router.tab) { _, tab in
                guard tab == .home else { return }
                refreshExperience()
                maybeShowRitual()
            }
    }

    private var screenWithLaunchTasks: some View {
        screenWithObservers
            .task { await handleLaunch() }
            // 专注计时：只在真的有专注会话时挂一个到点任务，
            // 不再每秒轮询（1 秒 tick 会让整页 SwiftUI body 反复求值）。
            .task(id: focus.startedAt) {
                guard let startedAt = focus.startedAt else { return }
                let remaining = FocusSessionStore.duration - Date().timeIntervalSince(startedAt)
                if remaining > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                }
                guard !Task.isCancelled else { return }
                if focus.completeIfNeeded(diary: diary) != nil {
                    Haptics.success()
                }
            }
    }

    private var screenWithDayChange: some View {
        screenWithLaunchTasks
            // 跨天刷新交给系统通知：零点 / 时区 / 夏令时变化时各来一次。
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                handleDayChange()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                handleDayChange()
            }
    }

    private var screenWithTodoObservers: some View {
        screenWithDayChange
            .onChange(of: todos.items) { _, _ in
                recomputeAnswerCandidates()
            }
            .onChange(of: scheduled.tasks) { _, _ in
                recomputeAnswerCandidates()
            }
    }

    private var screenWithDeepLinkObservers: some View {
        screenWithTodoObservers
            .onChange(of: router.pendingProactiveOpen) { _, open in
                guard open else { return }
                router.pendingProactiveOpen = false
                if ritual != nil {
                    interruptRitualForDeepLink(.proactive)
                } else {
                    sheet = .proactive
                }
            }
            .onChange(of: router.pendingBriefingOpen) { _, open in
                guard open else { return }
                router.pendingBriefingOpen = false
                if ritual != nil {
                    interruptRitualForDeepLink(.briefing)
                } else {
                    sheet = .briefing
                }
            }
            .onChange(of: router.pendingKnowledgeOpen) { _, open in
                guard open else { return }
                router.pendingKnowledgeOpen = false
                if ritual != nil {
                    interruptRitualForDeepLink(.knowledge)
                } else {
                    sheet = .knowledge
                }
            }
            .onChange(of: router.pendingStockOpen) { _, open in
                guard open else { return }
                router.pendingStockOpen = false
                if ritual != nil {
                    interruptRitualForDeepLink(.stock)
                } else {
                    sheet = .stock
                }
            }
    }

    private var screenWithInputObservers: some View {
        screenWithDeepLinkObservers
            .onChange(of: router.pendingLightRecordOpen) { _, open in
                guard open else { return }
                router.pendingLightRecordOpen = false
                if ritual != nil {
                    interruptRitualForDeepLink(.quickNote)
                } else {
                    sheet = .quickNote
                }
            }
            .onChange(of: router.pendingDiaryDraft) { _, draft in
                guard let draft else { return }
                router.pendingDiaryDraft = nil
                pendingDraftText = draft
                if ritual != nil {
                    interruptRitualForDeepLink(.diaryDraft)
                } else {
                    sheet = .diaryDraft
                }
            }
    }

    private var screenWithRitualObservers: some View {
        screenWithInputObservers
            .onChange(of: router.pendingRitualOpen) { _, open in
                guard open else { return }
                router.pendingRitualOpen = false
                maybeShowRitual(force: true)
            }
            .onChange(of: sheet?.id) { _, newID in
                // 通知深链 / 设置关掉后，把被推迟的早晚仪式补上
                if newID == nil, ritualDeferred {
                    maybeShowRitual()
                }
            }
    }

    private var screenWithMarketObservers: some View {
        screenWithRitualObservers
            .onChange(of: stock.codes) { _, _ in
                Task { await loadWatchQuotes() }
            }
            .onChange(of: settings.place) { _, newPlace in
                Task { await weather.load(place: newPlace) }
            }
    }

    private var screenWithLocationObservers: some View {
        screenWithMarketObservers
            .onChange(of: settings.useCurrentLocation) { _, enabled in
                if enabled {
                    location.request()
                } else {
                    Task { await weather.load(place: settings.place) }
                }
            }
            .onChange(of: location.location) { _, newLocation in
                guard let newLocation else { return }
                Task {
                    await weather.load(
                        latitude: newLocation.coordinate.latitude,
                        longitude: newLocation.coordinate.longitude,
                        placeName: "当前位置"
                    )
                }
            }
    }

    private func handleLaunch() async {
        // 截图演示：权限说明弹层、设置页、通知预览都是显式启动参数，正常运行不受影响
        if ScreenshotMode.habitPermissionPrimer { showReminderPrimer = true }
        if ScreenshotMode.openSettings { sheet = .settings }
        if ScreenshotMode.openMemoryCenter { sheet = .memoryCenter }

        await refreshActivitySnapshot()
        refreshExperience()

        await refreshAll()
        if router.pendingStockOpen {
            router.pendingStockOpen = false
            sheet = .stock
        }
        if router.pendingProactiveOpen {
            router.pendingProactiveOpen = false
            sheet = .proactive
        }
        if router.pendingBriefingOpen {
            router.pendingBriefingOpen = false
            sheet = .briefing
        }
        if router.pendingKnowledgeOpen {
            router.pendingKnowledgeOpen = false
            sheet = .knowledge
        }
        if router.pendingLightRecordOpen {
            router.pendingLightRecordOpen = false
            sheet = .quickNote
        }
        if let draft = router.pendingDiaryDraft {
            router.pendingDiaryDraft = nil
            pendingDraftText = draft
            sheet = .diaryDraft
        }
        maybeShowRitual()
        // 冷启动被 gamemate://ritual 唤起时，onChange 不会补发
        if router.pendingRitualOpen {
            router.pendingRitualOpen = false
            maybeShowRitual(force: true)
        }
    }

    // MARK: - 页面主体与弹层（拆开帮助编译器分别推断类型）

    @ViewBuilder
    private func mainContent(proxy: ScrollViewProxy) -> some View {
        AliveRefreshScrollView(action: { await refreshAll(isUserInitiated: true) }) {
            VStack(alignment: .leading, spacing: Space.l) {
                headerSection

                answerAndRitualSection

                if !experience.isTodayClosed() {
                    dailyMomentSection
                    canvasSection
                    proactiveAndStockSection
                }

                memoryCenterEntryRow
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.xs)
            .padding(.bottom, 148)
            .task {
                // 截图流程：把「今日一刻」滚到顶部，三种 kind 各拍一张。
                guard ScreenshotMode.dailyMomentKind != nil else { return }
                // 首帧时猜谜状态可能还没算出来，多试两次，目标出现后再停。
                for _ in 0..<4 {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("dailyMoment", anchor: .top)
                    }
                }
            }
        }
        .background(AppBackground())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: router.tabReselect) { _, _ in
            guard router.tab == .home else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("tabTop", anchor: .top)
            }
        }
    }

    @ViewBuilder
    private func sheetContent(for target: SheetTarget) -> some View {
        switch target {
        case .weather:
            if let snapshot = weather.snapshot {
                WeatherDetailView(
                    snapshot: snapshot,
                    placeName: weather.placeName.isEmpty ? settings.place.name : weather.placeName
                )
            }
        case .library:
            QuoteLibraryView()
        case .stock:
            stockSheet
        case .proactive:
            ProactiveCenterView()
        case .settings:
            SettingsView()
        case .memoryCenter:
            MemoryCenterView()
        case .quickNote:
            QuickCaptureSheet(kind: .note)
        case .quickWin:
            QuickCaptureSheet(kind: .win)
        case .diaryDraft:
            DiaryEditorView(entry: nil, draftText: pendingDraftText ?? nightDraft)
        case .briefing:
            BriefingInboxView()
        case .knowledge:
            KnowledgeBaseView(
                initialDocumentID: router.pendingKnowledgeDocumentID
            )
        }
    }

    @ViewBuilder
    private func ritualContent(for kind: RitualKind) -> some View {
        switch kind {
        case .morning:
            MorningRitualView(card: ritualCard) {
                performRitualCard()
            } onSkip: {
                experience.skipRitual(.morning)
                ritual = nil
                Haptics.selection()
            }
            .interactiveDismissDisabled()
        case .evening:
            EveningRitualView(lines: ritualLines) { note in
                keepEvening(note: note)
            } onSkip: {
                experience.skipRitual(.evening)
                ritual = nil
                Haptics.selection()
            }
            .interactiveDismissDisabled()
        }
    }

    // MARK: - 页面区块（拆开帮助编译器分别推断类型）

    private var headerSection: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: Space.l) {
                header
                    .id("tabTop")

                AliveStatusLine(text: statusLine)

                briefingInboxCard

                if let welcomeBack = experience.welcomeBackLine() {
                    AliveReturnLine(text: welcomeBack) {
                        experience.dismissWelcomeBack()
                    }
                    .transition(.opacity)
                }

                if let refreshNote {
                    refreshNoteRow(refreshNote)
                }
            }
        )
    }

    private var answerAndRitualSection: AnyView {
        AnyView(
            Group {
                if experience.isTodayClosed() {
                    StaticTodayCard(
                        steps: todayDay.steps,
                        completedTodos: todayDay.completedTodos,
                        focusSeconds: todayDay.focusSeconds,
                        note: experience.data.eveningNote
                    )
                } else {
                    VStack(alignment: .leading, spacing: Space.l) {
                        briefAndAnswerSection

                        if let miss = experience.lookupMiss() {
                            LookupMissCard(detail: miss) {
                                experience.dismissLookupMiss()
                            }
                        }
                    }
                }
            }
        )
    }

    @ViewBuilder
    private var briefAndAnswerSection: some View {
        if let retracted = experience.retractedAnswer() {
            RetractedAnswerNote(title: retracted) {
                experience.clearRetractedAnswer()
                GMHaptic.light()
            }
            aiBriefCard
        } else if currentOrder.briefFirst {
            aiBriefCard
            MovedReasonRow(
                text: currentOrder.reason ?? "",
                expiresAt: orderReasonExpiresAt
            ) {
                restoreTodayOrder()
            }
            answerCardSection
        } else {
            answerCardSection
            aiBriefCard
        }
    }

    private var proactiveAndStockSection: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: Space.l) {
                proactiveRow
                stockRow
            }
        )
    }

    // MARK: - 活人感 3.0

    private var todayDay: LifeDay {
        experience.todayDay()
    }

    private var currentOrder: TodayCardOrder {
        cachedOrder
    }

    private var statusLine: String {
        DailyStatusEngine.line(
            now: Date(),
            steps: todayDay.steps,
            awaySeconds: activity.awayFromPhoneSeconds,
            focusSeconds: todayDay.focusSeconds,
            pendingTodos: todos.todayItems.count,
            isClosed: experience.isTodayClosed(),
            seed: experience.data.statusSeed,
            stepsUpdatedAt: activity.snapshot.updatedAt
        )
    }

    private var dailyMomentSection: AnyView {
        // 猜谜日首帧还没读出 quizState：先不占位，避免闪一张只有标题的空卡
        guard dailyMoment.kind != .quiz || quizLoaded else {
            return AnyView(EmptyView())
        }
        return AnyView(
            Group {
                if DailyMomentPresentation.showsFallback(
                    kind: dailyMoment.kind,
                    hasQuizState: quizState != nil,
                    isLoaded: quizLoaded
                ) {
                    DailyMomentFallbackCard(
                        onOpenLibrary: { sheet = .library },
                        onOpenMemoryCenter: { sheet = .memoryCenter }
                    )
                } else {
                    DailyMomentCard(
                        moment: dailyMoment,
                        quizState: quizState,
                        onRevealQuiz: { revealQuiz() },
                        onDismissQuiz: { skipQuiz() },
                        onOpenLibrary: { sheet = .library }
                    )
                }
            }
            .id("dailyMoment")
        )
    }

    private var dailyMoment: DailyMoment {
        let now = Date()
        if let forced = ScreenshotMode.dailyMomentKind {
            return DailyMomentEngine.moment(now: now, kind: forced)
        }
        return DailyMomentEngine.moment(now: now)
    }

    private var memoryCenterEntryRow: AnyView {
        AnyView(MemoryCenterEntryRow(revision: memoryRevision) { sheet = .memoryCenter })
    }

    private func refreshActivitySnapshot() async {
        if let steps = await AliveActivityReader.todaySteps() {
            aliveSteps = max(aliveSteps, steps)
        }
        if let workout = await AliveActivityReader.todayWorkoutSeconds() {
            aliveWorkoutSeconds = max(aliveWorkoutSeconds, workout)
        }
    }

    private func refreshExperience() {
        let now = Date()
        let calendar = Calendar.current
        let interactions = usage.today.interactions
        let completed = todos.completed.filter { item in
            guard let at = item.completedAt else { return false }
            return calendar.isDate(at, inSameDayAs: now)
        }.count
        let diaryToday = diary.entries.filter { calendar.isDate($0.date, inSameDayAs: now) }.count

        experience.capture(
            LifeSnapshot(
                steps: max(activity.snapshot.steps, aliveSteps),
                focusSeconds: activity.longestFocusSeconds,
                workoutSeconds: max(activity.snapshot.workoutSeconds, aliveWorkoutSeconds),
                opens: FootprintStoryEngine.sessionCount(interactions),
                interactions: interactions,
                diaryTodayCount: diaryToday,
                completedTodos: completed,
                firstOpenAt: interactions.first
            ),
            now: now
        )
        experience.refreshDerived(
            diary: diary.entries,
            todos: todos.items,
            chats: chatEvidence(),
            now: now
        )

        quizState = experience.quiz(now: now, actualSteps: max(activity.snapshot.steps, aliveSteps))
        quizLoaded = true
        lastExperienceDay = ExperienceCalendar.dayKey(now)
        recomputeAnswerCandidates()
        cachedOrder = experience.todayOrder(now: now, steps: max(activity.snapshot.steps, aliveSteps))
        if briefPeriod == .night {
            cachedNightDraft = HabitReminderContentBuilder.nightDraft(habitSnapshot)
        }

        if cachedOrder.briefFirst && orderReasonExpiresAt <= now {
            orderReasonExpiresAt = now.addingTimeInterval(GMotion.receiptWindow)
        }
    }

    /// 今天页的候选卡只在数据真的变化时算一次，滚动与普通重绘不再重算。
    private func recomputeAnswerCandidates() {
        cachedAnswerCandidates = AnswerCardEngine.candidates(
            AnswerCardInput(
                todos: todos.items,
                hasDiaryToday: wroteDiaryToday,
                proactive: ProactiveMessages.items(settings: settings, tasks: scheduled.tasks),
                now: Date()
            )
        )
    }

    /// 跨天只由系统通知 / 回到前台触发；不跑每秒轮询。
    private func handleDayChange() {
        let today = ExperienceCalendar.dayKey(Date())
        guard today != lastExperienceDay else { return }
        lastExperienceDay = today
        Task {
            await refreshActivitySnapshot()
            refreshExperience()
            maybeShowRitual()
        }
    }

    private func chatEvidence() -> [ChatEvidence] {
        let store = ConversationStore.shared
        var evidence: [ChatEvidence] = []
        for meta in store.metas.prefix(5) {
            for message in store.messages(for: meta.id).suffix(20) where message.role == .user {
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                evidence.append(ChatEvidence(date: message.date, text: text, source: "对话"))
            }
        }
        return evidence
    }

    private func interruptRitualForDeepLink(_ target: SheetTarget) {
        guard let current = ritual else { return }
        deferredSheet = target
        ritual = nil
        experience.allowRitualAgain(current)
        ritualDeferred = true
    }

    private func maybeShowRitual(force: Bool = false) {
        guard !ScreenshotMode.suppressRitual else { return }
        guard ritual == nil, router.tab == .home, !experience.isTodayClosed() else { return }
        // 通知深链 / 设置 / 权限说明弹层优先；仪式等 sheet 关掉后再出现，避免互相覆盖。
        guard sheet == nil,
              !router.pendingLightRecordOpen,
              !router.pendingStockOpen,
              !router.pendingProactiveOpen,
              !router.pendingBriefingOpen,
              !router.pendingKnowledgeOpen,
              router.pendingDiaryDraft == nil else {
            ritualDeferred = true
            return
        }

        if force {
            // gamemate://ritual：用户主动要看，按当前真实时段开对应仪式；
            // 不在早晚窗口就安静留在今天页，不硬造一场假仪式。
            guard let kind = RitualEngine.window(for: Date()) else { return }
            presentRitual(kind)
            return
        }

        guard let kind = experience.sessionRitual() else {
            ritualDeferred = false
            return
        }
        presentRitual(kind)
    }

    private func presentRitual(_ kind: RitualKind) {
        switch kind {
        case .morning:
            let candidates = answerCandidates
            if AnswerCardEngine.needsFallback(candidates) {
                // 今天确实没有可做的事：这时才用「先给自己十分钟」，不再是死代码。
                ritualCandidate = nil
                ritualCard = .fallback
            } else if let candidate = candidates.first {
                ritualCandidate = candidate
                ritualCard = RitualCard(
                    title: candidate.title,
                    reason: candidate.reason,
                    actionTitle: candidate.actionTitle,
                    icon: candidate.icon
                )
            } else {
                ritualCandidate = nil
                ritualCard = .fallback
            }
        case .evening:
            ritualCandidate = nil
            ritualLines = RitualEngine.eveningLines(
                experience.eveningInput(diary: diary.entries)
            )
        }
        ritualDeferred = false
        ritual = kind
    }

    /// 点仪式卡的「开始」：只处理展示时锁定的那条候选。
    private func performRitualCard() {
        guard ritualThrottle.accept() else { return }
        let candidate = ritualCandidate
        ritual = nil
        ritualCandidate = nil
        // 没有具体候选（fallback「先给自己十分钟」）：安静落到今天页，不硬造一次完成。
        guard let candidate else {
            Haptics.selection()
            return
        }
        // 接力态：落到今天页第一张卡变成「正在做：X」，不再重复同一句 reason。
        // 只有真的「开始做一件事」才接力；记一笔 / 看看这类动作直接把页面让给对应流程。
        var handoff: AnswerCardHandoff?
        if case .completeTodo(_) = candidate.action {
            handoff = AnswerCardHandoff(
                candidateID: candidate.id,
                title: candidate.title,
                startedAt: Date()
            )
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            perform(candidate)
            ritualHandoff = handoff
        }
    }

    private func keepEvening(note: String) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            var entry = DiaryEntry()
            entry.text = "今天最想留下的是：\(trimmed)"
            diary.add(entry)
        }
        experience.completeEvening(note: trimmed)
        GMHaptic.success()
        GMotion.run(GMotion.successBounce, reduceMotion: reduceMotion) {
            ritual = nil
        }
        refreshExperience()
    }

    private func revealQuiz() {
        guard let state = experience.revealQuiz(actualSteps: max(activity.snapshot.steps, aliveSteps)) else {
            refreshExperience()
            return
        }
        GMHaptic.success()
        GMotion.run(GMotion.successBounce, reduceMotion: reduceMotion) {
            quizState = state
        }
    }

    private func skipQuiz() {
        experience.skipQuiz()
        GMotion.run(GMotion.standard, reduceMotion: reduceMotion) {
            quizState = nil
        }
        Haptics.selection()
    }

    private func restoreTodayOrder() {
        experience.restoreTodayOrder()
        orderReasonExpiresAt = Date()
        GMHaptic.light()
    }

    // MARK: - 顶部

    private var header: some View {
        PageHeader(title: "今天", subtitle: Format.todayTitle()) {
            HStack(spacing: Space.s) {
                if VolcanoConfig.isConfigured || AssistantViewModel.currentAPIKey != nil {
                    HeaderIconButton(systemName: "phone.fill") {
                        router.requestCall()
                    }
                    .accessibilityLabel("和鲸实时通话")
                }

                MoreMenuButton(
                    onProactive: { sheet = .proactive },
                    onSettings: { sheet = .settings }
                )
            }
        }
    }

    // MARK: - 答案卡（一屏一决策）

    private var answerCandidates: [AnswerCandidate] {
        cachedAnswerCandidates
    }

    /// 今天页真正展示的候选：仪式接力态排最前，其余候选中去掉已经接力过的那一条。
    private var displayAnswerCandidates: [AnswerCandidate] {
        AnswerCardEngine.displayCandidates(ritualHandoff, candidates: answerCandidates)
    }

    private var answerCardSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            AnswerCardSection(candidates: displayAnswerCandidates) { candidate in
                perform(candidate)
            }
            .id(answerRefreshToken)
            .contextMenu {
                if let shown = displayAnswerCandidates.first {
                    // 撤下是当天的破坏性操作：先二次确认，撤下后撤回条上还能「恢复」
                    Button("这条搞错了，撤下", role: .destructive) {
                        confirmRetract = true
                        retractTitle = shown.title
                    }
                }
            }
            .confirmationDialog(
                "撤下这张卡？",
                isPresented: $confirmRetract,
                titleVisibility: .visible
            ) {
                Button("撤下", role: .destructive) {
                    experience.retractAnswer(title: retractTitle)
                    ritualHandoff = nil
                    GMHaptic.soft()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("当天可以在撤回条上点「恢复」找回来。")
            }

            HabitQuickActions { kind in
                sheet = kind == .win ? .quickWin : .quickNote
            }

            FocusIslandControl(title: oneThingForIsland.title)
        }
    }

    private func perform(_ candidate: AnswerCandidate) {
        // 一旦真的动了手，接力态就完成使命，后面的候选按正常排序展示。
        ritualHandoff = nil
        switch candidate.action {
        case .completeTodo(let id):
            guard let index = todos.items.firstIndex(where: { $0.id == id }) else { return }
            let item = todos.items[index]
            guard !item.isDone else { return }
            todos.toggle(item)
            ActionReceiptStore.shared.record(
                action: "todo.complete",
                target: item.title,
                summary: "完成「\(item.title)」",
                payload: .restoreTodo(item, index: index)
            )
            Haptics.success()
            // 首次完成答案卡动作后，才问一次通知权限；冷启动不弹。
            offerHabitReminderPermissionIfNeeded()

        case .openProactive:
            sheet = .proactive
            Haptics.selection()

        case .captureDiary:
            sheet = .quickNote
            Haptics.selection()
        }
    }

    private func offerHabitReminderPermissionIfNeeded() {
        guard !HabitReminderPermission.hasAsked else { return }
        Task {
            let status = await HabitReminderPermission.status()
            guard status == .notDetermined, !HabitReminderPermission.hasAsked else { return }
            HabitReminderPermission.markAsked()
            showReminderPrimer = true
        }
    }

    private func enableHabitReminders() {
        Task {
            _ = await HabitReminderPermission.request()
            await Reminders.sync(todos.items)
            await HabitReminders.sync(todos: todos, diary: diary, settings: settings)
        }
    }

    // MARK: - AI 简报（三时段动态；画布上唯一保留毛玻璃的卡片）

    private enum BriefPeriod {
        case morning
        case midday
        case night
    }

    private var briefPeriod: BriefPeriod {
        let now = Date()
        // 和对话层共用同一套时段：23–5 深夜安静，5–10 清晨
        switch TimeTone.standard.profile(at: now).phase {
        case .lateNight:
            return .night
        case .dawn:
            return .morning
        default:
            break
        }
        let hour = Calendar.current.component(.hour, from: now)
        let minute = Calendar.current.component(.minute, from: now)
        let minutes = hour * 60 + minute
        if minutes >= 7 * 60 && minutes < 10 * 60 + 30 { return .morning }
        if minutes >= 21 * 60 { return .night }
        return .midday
    }

    private var briefTitle: String {
        switch briefPeriod {
        case .morning: return "晨间简报"
        case .midday: return "今日简报"
        case .night: return "今日回顾"
        }
    }

    private var isLateNight: Bool {
        // 和对话层共用同一个深夜边界：23:00–05:00
        TimeTone.standard.profile(at: Date()).phase == .lateNight
    }

    private var aiBriefCard: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "sparkles")
                    .font(.gmIcon(12, weight: .bold))
                    .foregroundStyle(Theme.accentText)
                Text(briefTitle)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
                Text(clockText())
                    .font(.gmNumeric(13, weight: .regular))
                    .foregroundStyle(Theme.tertiaryText)
            }

            Text(briefText)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3)

            if briefPeriod == .night {
                nightDraftBlock
            }

            if showWhy {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(whyLines, id: \.self) { line in
                        HStack(alignment: .top, spacing: 5) {
                            Circle()
                                .fill(Theme.accent.opacity(0.55))
                                .frame(width: 4, height: 4)
                                .padding(.top, 6)
                            Text(line)
                                .font(.gmBody)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            HStack(spacing: Space.s) {
                if briefPeriod == .night {
                    Button {
                        saveNightDraft()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: nightSaved ? "checkmark" : "book.closed")
                                .font(.gmIcon(11, weight: .bold))
                            Text(nightSaved ? "已收进足迹" : "收进足迹")
                                .font(.gmCompactControl.weight(.semibold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(GlassSoft.selectionGradient))
                    }
                    .buttonStyle(.plain)
                    .disabled(nightSaved)
                    .opacity(nightSaved ? 0.7 : 1)

                    if let nightReceipt, !nightReceipt.undone, Date().timeIntervalSince(nightReceipt.createdAt) <= ActionReceiptStore.undoWindow {
                        Button {
                            undoNightDraft(nightReceipt)
                        } label: {
                            Text("撤销")
                                .font(.gmCompactControl.weight(.semibold))
                                .foregroundStyle(Theme.destructiveText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Theme.coral.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        var context = AskContext(tab: "今天")
                        context.todoTitle = todos.todayItems.first?.title
                        ConversationRouter.open(.pageEntry(
                            prompt: briefPeriod == .morning
                                ? "帮我安排今天，先给最重要的一两件事。"
                                : "帮我看看现在该做什么，按剩余精力给一个安排。",
                            autoSend: true,
                            context: context
                        ))
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.gmIcon(11, weight: .bold))
                            Text(briefPeriod == .morning ? "帮我安排今天" : "帮我调一下节奏")
                                .font(.gmCompactControl.weight(.semibold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(GlassSoft.selectionGradient))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.snappy) { showWhy.toggle() }
                } label: {
                    Text(showWhy ? "收起" : "为什么？")
                        .font(.gmCompactControl)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.accentSoft))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    if weather.snapshot != nil {
                        sheet = .weather
                    } else if !settings.place.isSet {
                        settings.useCurrentLocation = true
                        location.request()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: weatherIcon)
                            .font(.gmIcon(12, weight: .semibold))
                        Text(weatherStrip)
                            .font(.gmCompactControl)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 20, padding: 0)
    }

    // MARK: - 夜间微日记草稿

    private var nightDraft: String {
        cachedNightDraft.isEmpty
            ? HabitReminderContentBuilder.nightDraft(habitSnapshot)
            : cachedNightDraft
    }

    /// 夜间草稿与 21:30 通知共用一份数据口径。
    private var habitSnapshot: HabitReminderSnapshot {
        let topModule = AppUsageTracker.shared.entries.first
        let music = player.source == .none ? nil : player.title
        return HabitReminderSnapshot(
            steps: max(activity.snapshot.steps, aliveSteps),
            completedToday: completedTodayCount,
            musicTitle: music,
            topModuleName: topModule?.name,
            topModuleMinutes: topModule?.minutes
        )
    }

    private var nightDraftBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "text.quote")
                    .font(.gmIcon(10, weight: .semibold))
                    .foregroundStyle(Theme.journal)
                Text("今日微日记草稿")
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
                Text("像你口吻的 2 句")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Text(nightDraft)
                .font(.gmBody)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.journal.opacity(0.10))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.journal.opacity(0.18), lineWidth: GlassSoft.hairline)
                }
        }
    }

    private var completedTodayCount: Int {
        let calendar = Calendar.current
        return todos.completed.filter { item in
            guard let doneAt = item.completedAt else { return false }
            return calendar.isDateInToday(doneAt)
        }.count
    }

    private func saveNightDraft() {
        guard !nightSaved else { return }
        var entry = DiaryEntry()
        entry.text = nightDraft
        diary.add(entry)
        let receipt = ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: "把今日微日记收进足迹",
            payload: .removeDiary(entry.id)
        )
        nightReceipt = receipt
        nightSaved = true
        Haptics.success()

        Task {
            try? await Task.sleep(nanoseconds: UInt64((ActionReceiptStore.undoWindow + 0.8) * 1_000_000_000))
            guard nightReceipt?.id == receipt.id else { return }
            nightReceipt = nil
        }
    }

    private func undoNightDraft(_ receipt: ActionReceipt) {
        Task { @MainActor in
            guard await ActionReceiptStore.shared.undo(id: receipt.id, todos: todos, diary: diary) != nil else { return }
            nightSaved = false
            nightReceipt = nil
            Haptics.selection()
        }
    }

    // MARK: - 简报文案

    private var briefText: String {
        switch briefPeriod {
        case .morning:
            return morningBriefText
        case .midday:
            return middayBriefText
        case .night:
            return nightBriefText
        }
    }

    private var morningBriefText: String {
        var parts: [String] = []
        let overdue = todos.active.filter(\.isOverdue).count
        let todayCount = todos.todayItems.count
        if overdue > 0 {
            parts.append("有 \(overdue) 件事逾期了，先处理它")
        } else if let first = todos.todayItems.first {
            parts.append("今天最关键的是「\(first.title)」")
        } else if todayCount > 0 {
            parts.append("今天有 \(todayCount) 件事到期")
        } else {
            parts.append("今天没有到期的待办")
        }

        if let snapshot = weather.snapshot {
            let desc = WeatherCode.describe(snapshot.current.code)
            let temp = Int(snapshot.current.temperature.rounded())
            let high = snapshot.daily.first.map { Int($0.high.rounded()) } ?? temp
            let low = snapshot.daily.first.map { Int($0.low.rounded()) } ?? temp
            var weatherLine = "\(briefPlaceName) \(temp)°，\(desc)，\(low)°~\(high)°"
            if desc.contains("雨") || desc.contains("雪") {
                weatherLine += "，出门记得带伞"
            } else if high - low >= 8 {
                weatherLine += "，早晚温差大"
            }
            parts.append(weatherLine)
        } else if weather.isLoading {
            parts.append("天气还在加载")
        } else if !settings.place.isSet {
            parts.append("还没设置常驻城市，先补一个吧")
        }

        return parts.joined(separator: "；") + "。"
    }

    private var middayBriefText: String {
        let monitor = ActivityMonitorService.shared
        let steps = monitor.snapshot.steps
        let away = monitor.minutes(monitor.awayFromPhoneSeconds)
        let usage = AppUsageTracker.shared.entries.first

        var parts: [String] = []

        if away >= 25 {
            parts.append("你已经放下手机 \(away) 分钟，节奏不错")
        } else if let usage, usage.minutes >= 40 {
            parts.append("在\(usage.name)里待了 \(usage.minutes) 分钟，要不要站起来走走")
        } else if steps >= 300 {
            parts.append("今天走了 \(steps) 步")
        } else {
            parts.append("今天还没怎么走动")
        }

        let overdue = todos.active.filter(\.isOverdue).count
        if overdue > 0 {
            parts.append("还有 \(overdue) 件逾期的事，挑一件收尾")
        } else if let next = todos.todayItems.first {
            parts.append("下一件是「\(next.title)」")
        } else if !wroteDiaryToday {
            parts.append("有空可以顺手记一句今天")
        }

        if let snapshot = weather.snapshot {
            parts.append("\(briefPlaceName) \(Int(snapshot.current.temperature.rounded()))°，\(WeatherCode.describe(snapshot.current.code))")
        }

        return parts.joined(separator: "；") + "。"
    }

    private var nightBriefText: String {
        if isLateNight {
            return "已经很晚了，今天先到这里。明天的事交给明天的你。"
        }

        var parts: [String] = []
        let steps = ActivityMonitorService.shared.snapshot.steps
        if steps > 0 {
            parts.append("今天走了 \(steps) 步")
        } else {
            parts.append("今天基本待在室内")
        }

        let done = completedTodayCount
        parts.append(done > 0 ? "完成 \(done) 件待办" : "没有硬性任务")

        if wroteDiaryToday {
            parts.append("日记已经写过了")
        } else {
            parts.append("日记还空着，下面这段可以直接收进去")
        }

        return parts.joined(separator: "，") + "。"
    }

    private var whyLines: [String] {
        var lines: [String] = []
        let overdue = todos.active.filter(\.isOverdue).count
        let todayCount = todos.todayItems.count
        if overdue > 0 { lines.append("\(overdue) 件待办已过截止时间，来自「足迹」里的截止时间") }
        if todayCount > 0 { lines.append("\(todayCount) 件今天到期") }
        if let snapshot = weather.snapshot {
            lines.append("天气来自 \(briefPlaceName) 的实时数据（体感 \(Int(snapshot.current.apparent.rounded()))°）")
        }

        let monitor = ActivityMonitorService.shared
        if monitor.snapshot.steps > 0 {
            lines.append("步数与运动状态来自 CoreMotion 本机识别")
        }
        let usage = AppUsageTracker.shared.entries.first
        if let usage {
            lines.append("使用分布来自本机模块计时（\(usage.name) \(usage.minutes) 分钟）")
        }
        if briefPeriod == .night {
            lines.append("微日记草稿只用了今天的步数、完成数、正在听的歌与最常用的模块，没有上传任何内容")
        }
        if lines.isEmpty { lines.append("本地还没有足够数据，先去设置里补上城市与自选") }
        return lines
    }

    private var wroteDiaryToday: Bool {
        diary.entries.contains { Calendar.current.isDateInToday($0.date) }
    }

    /// 灵动岛控制的标题与快照保持同一套「今天一件事」规则。
    private var oneThingForIsland: ResolvedOneThing {
        OneThingResolver.resolve(
            todos: todos.items,
            hasDiaryToday: wroteDiaryToday,
            proactive: ProactiveMessages.items(settings: settings, tasks: scheduled.tasks)
        )
    }

    private var briefPlaceName: String {
        let name = weather.placeName.isEmpty ? settings.place.name : weather.placeName
        return name.isEmpty ? "本地" : name
    }

    private var weatherStrip: String {
        guard let snapshot = weather.snapshot else {
            return settings.place.isSet ? "天气" : "设置城市"
        }
        return "\(Int(snapshot.current.temperature.rounded()))°"
    }

    private var weatherIcon: String {
        guard let snapshot = weather.snapshot else { return "cloud.sun.fill" }
        return WeatherCode.symbol(snapshot.current.code, isDay: snapshot.current.isDay)
    }

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func clockText() -> String {
        Self.clockFormatter.string(from: Date())
    }
    // MARK: - 今日画布

    private var canvasItems: [TodoItem] {
        Array(todos.todayItems.prefix(4))
    }

    private var canvasSection: AnyView {
        AnyView(
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("今日画布")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Button("看待办") {
                    router.select(.notes)
                }
                .font(.gmCompactControl)
                .foregroundStyle(Theme.accentText)
                .buttonStyle(.plain)
            }

            if canvasItems.isEmpty {
                Button {
                    ConversationRouter.open(.pageEntry(
                        prompt: "帮我看看今天该先做什么。",
                        autoSend: true,
                        context: AskContext(tab: "今天")
                    ))
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Theme.accentText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("今天还没有排期")
                                .font(.gmCardTitle)
                                .foregroundStyle(Theme.textPrimary)
                            Text("让鲸帮你看看今天该先做什么")
                                .font(.gmBody.weight(.medium))
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.gmIcon(12, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opaqueCard(corner: 20, padding: 0)
                }
                .buttonStyle(PressableCardStyle())
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: Space.m, alignment: .top),
                        GridItem(.flexible(), spacing: Space.m, alignment: .top)
                    ],
                    spacing: Space.m
                ) {
                    ForEach(canvasItems) { item in
                        canvasCard(item)
                    }
                }
            }
        }
        )
    }

    private func canvasCard(_ item: TodoItem) -> some View {
        Button {
            router.select(.notes)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text(timeText(item))
                        .font(.gmNumeric(13, weight: .semibold))
                        .foregroundStyle(item.isOverdue ? Theme.destructiveText : Theme.accentText)
                    Spacer(minLength: 0)
                    Circle()
                        .fill(item.priority.statusTint)
                        .frame(width: 5, height: 5)
                }

                Text(item.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if item.isOverdue {
                    Text("已逾期")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.destructiveText)
                } else if item.priority == .high {
                    Text("紧急")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.destructiveText)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .opaqueCard(corner: 20, padding: 0)
        }
        .buttonStyle(PressableCardStyle())
    }

    private func timeText(_ item: TodoItem) -> String {
        guard let due = item.dueDate else { return "未排期" }
        let components = Calendar.current.dateComponents([.hour, .minute], from: due)
        let allDay = (components.hour ?? 0) == 0 && (components.minute ?? 0) == 0
        if allDay { return "全天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: due)
    }

    // MARK: - 简报收件箱（克制的入口卡）

    /// 今天页顶部的入口：有未读才显式写「有 N 份新简报」，平时就一行紧凑入口。
    /// 不做彩色大卡、不轮播、不弹窗——简报是订阅内容，不该抢答案卡的位置。
    @ViewBuilder
    private var briefingInboxCard: some View {
        let unread = briefingInbox.unreadCount
        let todayCount = briefingInbox.todayItems().count
        Button {
            sheet = .briefing
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: unread > 0 ? "tray.full.fill" : "tray")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(unread > 0 ? Theme.accentText : Theme.secondaryText)

                if unread > 0 {
                    Text("有 \(unread) 份新简报")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                } else if todayCount > 0 {
                    Text("今天的 \(todayCount) 份简报")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                } else {
                    Text("简报收件箱")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                }

                Spacer(minLength: 0)

                Text(unread > 0 ? "去看看" : "订阅 \(briefingInbox.enabledTopics.count) 个主题")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
            .opaqueCard(corner: 18, padding: 0)
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel(unread > 0 ? "简报收件箱，有 \(unread) 份新简报" : "简报收件箱")
    }

    // MARK: - 主动消息（一条细行）

    @ViewBuilder
    private var proactiveRow: some View {
        let items = ProactiveMessages.items(settings: settings, tasks: scheduled.tasks)
        if !items.isEmpty {
            Button {
                sheet = .proactive
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "bell.badge")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                    Text("主动消息 \(items.count) 条")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text("最近 \(ProactiveMessages.timeText(items[0].nextRun))")
                        .font(.gmNumeric(13, weight: .regular))
                        .foregroundStyle(Theme.tertiaryText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(.horizontal, Space.m)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opaqueCard(corner: 20, padding: 0)
            }
            .buttonStyle(PressableCardStyle())
        }
    }

    // MARK: - 自选股（单行异动）

    @ViewBuilder
    private var stockRow: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button {
                sheet = .stock
            } label: {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Text("自选")
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.secondaryText)
                        Spacer(minLength: 0)
                        Text("行情 · 财经新闻")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                        Image(systemName: "chevron.right")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    if stock.codes.isEmpty {
                        Text("还没有自选股，点这里添加")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    } else if watchQuotes.isEmpty {
                        if let quoteError {
                            Text(quoteError)
                                .font(.gmMeta)
                                .foregroundStyle(Theme.warning)
                        } else {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Theme.accent)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Space.m) {
                                ForEach(watchQuotes.prefix(3)) { quote in
                                    stockChip(quote)
                                }
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(watchQuotes.prefix(3)) { quote in
                                    stockChip(quote)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !watchQuotes.isEmpty {
                CardActionButton(title: "问异动", icon: "sparkles") {
                    var context = AskContext(tab: "今天", pageDetail: "自选股")
                    context.stockName = watchQuotes.first?.name
                    context.symbol = watchQuotes.first?.code
                    ConversationRouter.open(.pageEntry(
                        prompt: "我的自选今天为什么这样走？挑一个说重点。",
                        autoSend: true,
                        context: context
                    ))
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    private func stockChip(_ quote: StockQuote) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(quote.name)
                .font(.gmCompactControl)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            HStack(spacing: 4) {
                Text(quote.priceText)
                    .font(.gmNumeric(13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(quote.percentText)
                    .font(.gmNumeric(13, weight: .medium))
                    .foregroundStyle(GainColor.of(quote.change))
            }
        }
    }

    private var stockSheet: some View {
        NavigationStack {
            ScrollView {
                StockView()
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.s)
                    .padding(.bottom, Space.xl)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("股票")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        NotificationCenter.default.post(name: .stockRefreshRequested, object: nil)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新行情")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { sheet = nil }
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    // MARK: - 数据

    private func refreshAll(isUserInitiated: Bool = false) async {
        if isUserInitiated {
            guard !isRefreshing else { return }
            isRefreshing = true
            refreshNote = nil
        }

        let started = Date()

        if settings.useCurrentLocation {
            location.request()
        }
        let weatherTask = Task { await weather.load(place: settings.place) }
        let quotesTask = Task { await loadWatchQuotes() }
        _ = await weatherTask.value
        _ = await quotesTask.value

        guard isUserInitiated else { return }

        // 进度反馈至少停留 0.5 秒，避免一闪而过
        let elapsed = Date().timeIntervalSince(started)
        if elapsed < 0.5 {
            try? await Task.sleep(nanoseconds: UInt64((0.5 - elapsed) * 1_000_000_000))
        }

        isRefreshing = false
        answerRefreshToken += 1

        if let message = weather.errorMessage ?? quoteError {
            refreshNote = message.isEmpty
                ? "这次没刷新成功，先看的是上次内容"
                : "这次没刷新成功，先看的是上次内容 · \(message)"
            Haptics.attention()
        } else {
            Haptics.selection()
        }
    }

    private func refreshNoteRow(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "wifi.slash")
                .padding(.top, 2)
            Text(note)
                .lineLimit(2)
        }
        .font(.gmMeta)
        .foregroundStyle(Theme.tertiaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadWatchQuotes() async {
        guard !stock.codes.isEmpty else {
            watchQuotes = []
            watchTrends = [:]
            return
        }

        let codes = Array(stock.codes.prefix(4))
        do {
            watchQuotes = try await StockService.quotes(for: codes)
            quoteError = nil
        } catch {
            quoteError = FriendlyError.text(error)
            return
        }

        await withTaskGroup(of: (String, [Double]).self) { group in
            for code in codes {
                group.addTask {
                    let points = (try? await StockService.trend(code: code, points: 24, timeout: 6)) ?? []
                    return (code, points)
                }
            }

            var result: [String: [Double]] = [:]
            for await (code, points) in group {
                result[code] = points
            }
            watchTrends = result
        }
    }
}
