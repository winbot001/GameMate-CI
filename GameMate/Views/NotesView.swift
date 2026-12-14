import SwiftUI
import Foundation
import UIKit

/// 记事：状态 / 待办 / 日记 / 助手动作四段（macOS Segmented Control）。
/// 「状态」是一屏可掌握的活动仪表盘：运动状态、步数、放下手机、专注、时间轴与使用分布。
struct NotesView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case status
        case todo
        case diary
        case actions

        var id: String { rawValue }

        var title: String {
            switch self {
            case .status: return "状态"
            case .todo: return "待办"
            case .diary: return "日记"
            case .actions: return "动作"
            }
        }

        var placeholder: String {
            switch self {
            case .status: return ""
            case .todo: return "记一件事…"
            case .diary: return "记一段今天…"
            case .actions: return ""
            }
        }

        var usesComposer: Bool {
            self == .todo || self == .diary
        }
    }

    private enum EditorTarget: Identifiable {
        case newTodo
        case editTodo(TodoItem)
        case newDiary
        case editDiary(DiaryEntry)
        case previewDiary(DiaryEntry)
        case voice

        var id: String {
            switch self {
            case .newTodo: return "newTodo"
            case .editTodo(let item): return "todo-\(item.id.uuidString)"
            case .newDiary: return "newDiary"
            case .editDiary(let entry): return "diary-\(entry.id.uuidString)"
            case .previewDiary(let entry): return "preview-\(entry.id.uuidString)"
            case .voice: return "voice"
            }
        }
    }

    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary

    @State private var router = AppRouter.shared
    @State private var mode: Mode = NotesView.initialMode
    @State private var editor: EditorTarget?
    @SceneStorage("gm.notes.draft.todo") private var todoDraft = ""
    @SceneStorage("gm.notes.draft.diary") private var diaryDraft = ""

    private var draft: String {
        get { mode == .todo ? todoDraft : diaryDraft }
        nonmutating set {
            if mode == .todo { todoDraft = newValue }
            if mode == .diary { diaryDraft = newValue }
        }
    }
    @State private var inputFocused = false
    @State private var inputHeight: CGFloat = 40
    @State private var pendingDelete: PendingDelete?
    @State private var showSettings = false
    @State private var showMemory = false
    /// 记忆 sheet 关闭后 +1，入口行的条数跟着重新读
    @State private var memoryRevision = 0
    @State private var showProactive = false
    @State private var todosExpanded = false
    @State private var calendarMessage: String?
    /// 助手动作收据时间线
    @State private var receipts = ActionReceiptStore.shared

    // MARK: - 活人感 3.0
    @State private var experience = ExperienceStore.shared
    @State private var activity = ActivityMonitorService.shared
    @State private var usage = AppUsageTracker.shared
    @State private var crumplingID: String?
    @State private var restoredID: UUID?
    /// 列表与叙事的重活只在数据变化时算一次；滚动 / 普通重绘不重排、不重算。
    @State private var cachedTodos: [TodoItem]?
    @State private var cachedDiary: [DiaryEntry]?
    @State private var cachedDayStory: DayStory?
    @State private var cachedWeeklyRecap: WeeklyRecap?
    @State private var cachedIsSunday = Calendar.current.component(.weekday, from: Date()) == 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let collapsedTodoLimit = 5
    private static let collapsedActionLimit = 5

    /// 删除仍然强确认：先问一句，再交给全站 4 秒收据。
    private enum PendingDelete: Identifiable {
        case todo(TodoItem)
        case diary(DiaryEntry)

        var id: String {
            switch self {
            case .todo(let item): return "todo-\(item.id.uuidString)"
            case .diary(let entry): return "diary-\(entry.id.uuidString)"
            }
        }

        var prompt: String {
            switch self {
            case .todo(let item): return "删除待办「\(item.title)」？"
            case .diary(let entry): return "删除日记「\(entry.title)」？"
            }
        }
    }


    private static let modeKey = "gm.notes.mode"

    /// CI 截图仍可以用 `-startSegment diary|actions` 直接落在某一段
    private static var initialMode: Mode {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-startSegment"),
           arguments.index(after: index) < arguments.endIndex,
           let mode = Mode(rawValue: arguments[arguments.index(after: index)]) {
            return mode
        }
        if let raw = UserDefaults.standard.string(forKey: modeKey),
           let saved = Mode(rawValue: raw) {
            return saved
        }
        return .status
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.m) {
                    header
                        .id("tabTop")

                    if let error = todos.loadError {
                        loadErrorBanner(error) { todos.dismissLoadError() }
                    }
                    if let error = diary.loadError {
                        loadErrorBanner(error) { diary.dismissLoadError() }
                    }

                    modeBar
                    if mode.usesComposer {
                        composer
                            .id(mode)
                    }

                    switch mode {
                    case .status:
                        FootprintSummary(
                            completed: todos.completed.count,
                            remaining: todos.active.count,
                            diaries: diary.entries.count,
                            actions: receipts.todayCount
                        )
                        storySection
                        MemoryCenterEntryRow(revision: memoryRevision) { showMemory = true }
                        ActivityDashboardView()

                    case .todo:
                        if todos.items.isEmpty {
                            EmptyStateView(
                                icon: "checklist",
                                title: "还没有待办",
                                message: "在上方记一件待办，或者让鲸帮你安排今天"
                            )
                            .card()
                        } else {
                            todoSection
                        }

                    case .diary:
                        if diary.entries.isEmpty {
                            EmptyStateView(
                                icon: "text.book.closed",
                                title: "还没有日记",
                                message: "在上方写一段今天，或者让鲸帮你写"
                            )
                            .card()
                        } else {
                            diarySection
                        }

                    case .actions:
                        actionsSection
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.l)
                .frame(maxWidth: 760)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .background(AppBackground())
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: router.tabReselect) { _, _ in
                guard router.tab == .notes else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo("tabTop", anchor: .top)
                }
            }
            .onChange(of: router.pendingTodoList, initial: true) { _, pending in
                guard pending else { return }
                router.pendingTodoList = false
                mode = .todo
                proxy.scrollTo("tabTop", anchor: .top)
            }
            .onChange(of: mode) { _, newMode in
                inputFocused = false
                UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeKey)
            }
            .onChange(of: router.tab) { _, tab in
                if tab != .notes { inputFocused = false }
            }
            .confirmationDialog(
                pendingDelete?.prompt ?? "删除？",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pendingDelete {
                    Button("删除", role: .destructive) {
                        confirmDelete(pendingDelete)
                    }
                }
                Button("取消", role: .cancel) {
                    pendingDelete = nil
                }
            } message: {
                Text("删除后 4 秒内仍可在底部收据条撤销。")
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showMemory, onDismiss: {
                memoryRevision += 1
            }) {
                MemoryCenterView()
            }
            .sheet(isPresented: $showProactive) {
                ProactiveCenterView()
            }
            .alert(
                "系统日历",
                isPresented: Binding(
                    get: { calendarMessage != nil },
                    set: { if !$0 { calendarMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) { calendarMessage = nil }
            } message: {
                Text(calendarMessage ?? "")
            }
            .sheet(item: $editor) { target in
                switch target {
                case .newTodo:
                    TodoEditorView(item: nil)
                case .editTodo(let item):
                    TodoEditorView(item: item)
                case .newDiary:
                    DiaryEditorView(entry: nil)
                case .editDiary(let entry):
                    DiaryEditorView(entry: entry)
                case .previewDiary(let entry):
                    DiaryPreviewView(entry: entry)
                case .voice:
                    VoiceInputSheet(hint: voiceHint) { spoken in
                        draft = draft.isEmpty ? spoken : draft + "\n" + spoken
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            inputFocused = true
                        }
                    }
                }
            }
            .task {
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
                        steps: activity.snapshot.steps,
                        focusSeconds: activity.longestFocusSeconds,
                        workoutSeconds: activity.snapshot.workoutSeconds,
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
                    chats: [],
                    now: now
                )
                refreshStoryCache()
            }
            .onChange(of: todos.items) { _, _ in refreshStoryCache() }
            .onChange(of: diary.entries) { _, _ in refreshStoryCache() }
            .onChange(of: activity.snapshot) { _, _ in refreshStoryCache() }
            .onChange(of: experience.data) { _, _ in refreshStoryCache() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                refreshStoryCache()
            }
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        PageHeader(
            title: "足迹",
            subtitle: todayLine
        ) {
            MoreMenuButton(
                onProactive: { showProactive = true },
                onSettings: { showSettings = true }
            )
        }
    }

    /// 三段切换：待办 / 日记 / 助手动作
    private var modeBar: some View {
        SegmentedBar(items: Mode.allCases, title: { $0.title }, selection: $mode)
    }

    private static let todayLineFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    private var todayLine: String {
        Self.todayLineFormatter.string(from: Date())
    }

    // MARK: - 你这一天 / 这一周

    private var isSunday: Bool { cachedIsSunday }

    private var storySection: some View {
        Group {
            if isSunday {
                if let cachedWeeklyRecap {
                    WeeklyRecapSection(recap: cachedWeeklyRecap)
                } else {
                    WeeklyRecapSection(recap: makeWeeklyRecap())
                }
            } else if let cachedDayStory {
                DayStorySection(story: cachedDayStory)
            } else {
                DayStorySection(story: makeDayStory())
            }
        }
    }

    private var todayStory: LifeDay {
        experience.todayDay()
    }

    private func makeDayStory() -> DayStory {
        let now = Date()
        let calendar = Calendar.current
        let today = todayStory
        let completed: [(title: String, at: Date)] = todos.completed.compactMap { item in
            guard let at = item.completedAt, calendar.isDate(at, inSameDayAs: now) else { return nil }
            return (title: item.title, at: at)
        }
        let diaryToday: [(title: String, at: Date)] = diary.entries.compactMap { entry in
            guard calendar.isDate(entry.date, inSameDayAs: now) else { return nil }
            return (title: entry.title, at: entry.date)
        }
        return FootprintStoryEngine.dayStory(DayStoryInput(
            day: today,
            interactions: usage.today.interactions,
            segments: activity.snapshot.segments,
            completedTodos: completed,
            diary: diaryToday,
            steps: max(activity.snapshot.steps, today.steps),
            focusSeconds: max(activity.longestFocusSeconds, today.focusSeconds),
            now: now,
            calendar: calendar
        ))
    }

    private func makeWeeklyRecap() -> WeeklyRecap {
        FootprintStoryEngine.week(
            containing: Date(),
            days: experience.allDays,
            todayDay: experience.todayDay(),
            calendar: Calendar.current
        )
    }

    /// 输入真的变了才重算、重排；滚动时 body 只读缓存。
    private func refreshStoryCache() {
        cachedIsSunday = Calendar.current.component(.weekday, from: Date()) == 1
        cachedTodos = makeSortedTodos()
        cachedDiary = makeSortedDiary()
        if cachedIsSunday {
            cachedWeeklyRecap = makeWeeklyRecap()
        } else {
            cachedDayStory = makeDayStory()
        }
    }

    // MARK: - 卡片

    private var sortedTodos: [TodoItem] {
        cachedTodos ?? makeSortedTodos()
    }

    private func makeSortedTodos() -> [TodoItem] {
        todos.items.sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone { return !lhs.isDone }
            let left = lhs.dueDate ?? lhs.createdAt
            let right = rhs.dueDate ?? rhs.createdAt
            return lhs.isDone ? left > right : left < right
        }
    }

    private var sortedDiary: [DiaryEntry] {
        cachedDiary ?? makeSortedDiary()
    }

    private func makeSortedDiary() -> [DiaryEntry] {
        diary.entries.sorted { $0.date > $1.date }
    }

    private var todoSection: some View {
        let all = sortedTodos
        let canCollapse = all.count > Self.collapsedTodoLimit
        let visible = todosExpanded ? all : Array(all.prefix(Self.collapsedTodoLimit))
        let hidden = all.count - visible.count

        return labeledArea("待办", icon: "checklist", count: all.count, color: Theme.accentText) {
            VStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, todo in
                    todoRow(todo)
                    if index < visible.count - 1 { divider }
                }

                if canCollapse {
                    if !visible.isEmpty { divider }
                    collapseButton(hidden: hidden, expanded: todosExpanded)
                }
            }
        }
    }

    private var diarySection: some View {
        let all = sortedDiary
        return labeledArea("日记", icon: "book.closed.fill", count: all.count, color: Theme.journal) {
            VStack(spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.element.id) { index, entry in
                    diaryRow(entry)
                    if index < all.count - 1 { divider }
                }
            }
        }
    }

    // MARK: - 助手动作

    @ViewBuilder
    private var actionsSection: some View {
        let all = receipts.receipts
        let items = Array(all.prefix(Self.collapsedActionLimit))

        if all.isEmpty {
            EmptyStateView(
                icon: "sparkles",
                title: "助手还没动过手",
                message: "让它记待办、写日记、排日程之后，这里会留下收据"
            )
            .card()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.gmIcon(12, weight: .bold))
                    Text("助手动作")
                        .font(.gmSection.weight(.semibold))
                    Text("\(all.count)")
                        .font(.gmNumeric(13, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.accentSoft))
                    Spacer(minLength: 0)
                    Text("只在本机")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.accentSoft))

                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, receipt in
                        receiptRow(receipt)
                        if index < items.count - 1 { divider }
                    }
                }
                .opaqueCard(
                    corner: 20,
                    padding: 0,
                    footprintTint: FootprintTint.color(for: "助手动作")
                )
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Theme.accent.opacity(0.55))
                        .frame(width: 3)
                        .padding(.vertical, 12)
                        .padding(.leading, 1)
                }
            }
        }
    }

    private func receiptRow(_ receipt: ActionReceipt) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: receipt.undone ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                .font(.gmIcon(15, weight: .semibold))
                .foregroundStyle(receipt.undone ? Theme.tertiaryText : Theme.success)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(receipt.summary)
                    .font(.gmBody.weight(.medium))
                    .foregroundStyle(receipt.undone ? Theme.secondaryText : Theme.textPrimary)
                    .strikethrough(receipt.undone, color: Theme.tertiaryText)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(timeOfDay(receipt.createdAt))
                        .font(.gmNumeric(13, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                    if receipt.undone {
                        Text("已撤销")
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.tertiaryText)
                    } else if receipt.undoable {
                        Text("4 秒内可撤销")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
            }

            Spacer(minLength: 0)

            if receipt.undoable, !receipt.undone {
                Button {
                    undoReceipt(receipt)
                } label: {
                    Text("撤销")
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.destructiveText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.coral.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
    }

    private func undoReceipt(_ receipt: ActionReceipt) {
        Task { @MainActor in
            guard await receipts.undo(id: receipt.id, todos: todos, diary: diary) != nil else { return }

            var restored: UUID?
            if let payload = receipt.payload {
                if case .restoreTodo(let item, _) = payload { restored = item.id }
                if case .restoreDiary(let entry) = payload { restored = entry.id }
            }
            if let restored {
                restoredID = restored
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    GMotion.run(GMotion.quick, reduceMotion: reduceMotion) { restoredID = nil }
                }
            }
            GMHaptic.selection()
        }
    }

    private func timeOfDay(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? Format.zhTime(date) : Format.zhDateTime(date)
    }

    private func collapseButton(hidden: Int, expanded: Bool) -> some View {
        Button {
            withAnimation(.snappy) {
                todosExpanded.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.gmIcon(11, weight: .bold))
                Text(expanded ? "收起待办" : "还有 \(hidden) 项待办")
                    .font(.gmControl.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.stroke.opacity(0.45))
            .frame(height: 0.5)
            .padding(.leading, 60)
    }

    private func labeledArea<Content: View>(
        _ title: String,
        icon: String,
        count: Int,
        color: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.gmIcon(12, weight: .bold))
                Text(title)
                    .font(.gmSection.weight(.semibold))
                Text("\(count)")
                    .font(.gmMeta.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(color.opacity(0.18)))
                Spacer(minLength: 0)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(color.opacity(0.13)))

            content()
                .glassCard(
                    corner: 20,
                    padding: 0,
                    tint: color,
                    footprintTint: FootprintTint.color(for: title)
                )
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color.opacity(0.62))
                        .frame(width: 3)
                        .padding(.vertical, 12)
                        .padding(.leading, 1)
                }
        }
    }

    private func todoRow(_ item: TodoItem) -> some View {
        HStack(alignment: .center, spacing: Space.m) {
            Button {
                if !item.isDone { TodoFeedback.completed() }
                withAnimation(.snappy) { todos.toggle(item) }
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.gmIcon(22))
                    .foregroundStyle(item.isDone ? Theme.accentText : item.priority.color)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(item.isDone ? Theme.tertiaryText : Theme.textPrimary)
                    .strikethrough(item.isDone, color: Theme.tertiaryText)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(timeText(item))
                        .font(.gmMeta)
                        .foregroundStyle(item.isOverdue && !item.isDone ? Theme.warning : Theme.secondaryText)
                        .monospacedDigit()
                    if item.calendarEventID != nil {
                        Image(systemName: "calendar")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .accessibilityLabel("已写入系统日历")
                    }
                    if !item.notes.isEmpty {
                        Text(item.notes)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { editor = .editTodo(item) }

            Spacer(minLength: Space.s)

            Image(systemName: "chevron.right")
                .font(.gmIcon(12, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.trailing, Space.m)
        }
        .padding(.leading, 4)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu {
            Button("编辑") { editor = .editTodo(item) }
            Button {
                var context = AskContext(tab: "足迹", pageDetail: "待办")
                context.todoTitle = item.title
                ConversationRouter.open(.pageEntry(
                    prompt: "这条待办该怎么安排？给我一个具体时间和步骤。",
                    autoSend: true,
                    context: context
                ))
            } label: {
                Label("问鲸", systemImage: "sparkles")
            }
            if item.dueDate != nil {
                Button {
                    addToCalendar(item)
                } label: {
                    Label(
                        item.calendarEventID == nil ? "加入系统日历" : "更新系统日历",
                        systemImage: "calendar.badge.plus"
                    )
                }
            }
            Button("删除", role: .destructive) {
                pendingDelete = .todo(item)
            }
        }
        .crumple(active: crumplingID == "todo-\(item.id.uuidString)", reduceMotion: reduceMotion)
        .scaleEffect(restoredID == item.id ? 0.92 : 1, anchor: .bottom)
        .animation(reduceMotion ? nil : GMotion.quick, value: restoredID)
        .transition(.opacity)
    }

    private func diaryRow(_ entry: DiaryEntry) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: "book.closed.fill")
                .font(.gmIcon(16, weight: .medium))
                .foregroundStyle(Theme.journal)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.journal.opacity(0.12)))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.s) {
                    Text(entry.title.isEmpty ? "日记" : entry.title)
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(dateTimeText(entry.date, allDay: false))
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                }

                if !entry.bodyPreview.isEmpty {
                    Text(entry.bodyPreview)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
        .contentShape(Rectangle())
        .onTapGesture { editor = .previewDiary(entry) }
        .contextMenu {
            Button("编辑") { editor = .editDiary(entry) }
            Button {
                var context = AskContext(tab: "足迹", pageDetail: "日记")
                context.itemTitle = entry.title
                ConversationRouter.open(.pageEntry(
                    prompt: "回顾一下这段日记，帮我总结一下这一天的状态。",
                    autoSend: true,
                    context: context
                ))
            } label: {
                Label("问鲸", systemImage: "sparkles")
            }
            Button("删除", role: .destructive) {
                pendingDelete = .diary(entry)
            }
        }
        .crumple(active: crumplingID == "diary-\(entry.id.uuidString)", reduceMotion: reduceMotion)
        .scaleEffect(restoredID == entry.id ? 0.92 : 1, anchor: .bottom)
        .animation(reduceMotion ? nil : GMotion.quick, value: restoredID)
        .transition(.opacity)
    }

    private func timeText(_ item: TodoItem) -> String {
        guard let due = item.dueDate else { return "没排期" }
        let components = Calendar.current.dateComponents([.hour, .minute], from: due)
        let allDay = (components.hour ?? 0) == 0 && (components.minute ?? 0) == 0
        return dateTimeText(due, allDay: allDay)
    }

    private func dateTimeText(_ date: Date, allDay: Bool) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)

        if allDay {
            return (sameYear ? Format.zhDay(date) : Format.zhDayWithYear(date)) + " 全天"
        }
        return sameYear ? Format.zhDateTime(date) : Format.zhDateTimeWithYear(date)
    }

    // MARK: - 分段内快速输入

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            HStack(alignment: .bottom, spacing: 2) {
                Button {
                    inputFocused = false
                    editor = .voice
                } label: {
                    Image(systemName: "waveform")
                        .font(.gmIcon(22, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
                .accessibilityLabel("语音输入")

                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text(mode.placeholder)
                            .font(.gmBody)
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }

                    GrowingTextView(
                        text: mode == .todo ? $todoDraft : $diaryDraft,
                        isFocused: $inputFocused,
                        height: $inputHeight,
                        isEditable: true,
                        onSubmit: submitDraft
                    )
                    .frame(height: inputHeight)
                }
                .padding(.leading, Space.m)

            }
            .background {
                Color.clear
                    .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if trimmedDraft.isEmpty {
                InputIconButton(systemName: "plus", isEnabled: true) {
                    inputFocused = false
                    editor = mode == .todo ? .newTodo : .newDiary
                }
                .accessibilityLabel(mode == .todo ? "详细添加待办" : "打开日记编辑器")
            } else {
                InputIconButton(systemName: "arrow.up", filled: true) {
                    submitDraft()
                }
                .accessibilityLabel(mode == .todo ? "添加待办" : "写进日记")
            }
        }
        .padding(6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var voiceHint: String {
        mode == .todo ? "说说要做什么，说完可以先改" : "说说今天发生了什么，说完可以先改"
    }

    private func confirmDelete(_ pending: PendingDelete) {
        pendingDelete = nil

        switch pending {
        case .todo(let item):
            let rowID = "todo-\(item.id.uuidString)"
            withAnimation(reduceMotion ? nil : Animation.easeIn(duration: GMotion.crumpleDuration)) {
                crumplingID = rowID
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(AliveDeleteTimeline.totalDuration * 1_000_000_000))
                guard let index = todos.items.firstIndex(where: { $0.id == item.id }) else {
                    crumplingID = nil
                    return
                }
                withAnimation(reduceMotion ? nil : Animation.easeOut(duration: GMotion.vanishDuration)) {
                    todos.remove(id: item.id)
                }
                ActionReceiptStore.shared.record(
                    action: "todo.delete",
                    target: item.title,
                    summary: "删除待办「\(item.title)」",
                    payload: .restoreTodo(item, index: index)
                )
                GMHaptic.light()
                crumplingID = nil
            }

        case .diary(let entry):
            let rowID = "diary-\(entry.id.uuidString)"
            withAnimation(reduceMotion ? nil : Animation.easeIn(duration: GMotion.crumpleDuration)) {
                crumplingID = rowID
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(AliveDeleteTimeline.totalDuration * 1_000_000_000))
                withAnimation(reduceMotion ? nil : Animation.easeOut(duration: GMotion.vanishDuration)) {
                    diary.remove(id: entry.id)
                }
                ActionReceiptStore.shared.record(
                    action: "diary.delete",
                    target: entry.title,
                    summary: "删除日记「\(entry.title)」",
                    payload: .restoreDiary(entry)
                )
                GMHaptic.light()
                crumplingID = nil
            }
        }
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    private func addToCalendar(_ item: TodoItem) {
        Task {
            do {
                let identifier = try await CalendarWriter.sync(item)
                var updated = item
                updated.calendarEventID = identifier
                todos.update(updated)
                calendarMessage = "已写入系统日历"
            } catch {
                calendarMessage = FriendlyError.text(error)
            }
        }
    }

    private func submitDraft() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }

        switch mode {
        case .todo:
            var item = TodoItem()
            item.title = text
            item.dueDate = NaturalDate.parse(text)
            todos.add(item)
            ActionReceiptStore.shared.record(
                action: "todo.add",
                target: item.title,
                summary: "新建待办「\(item.title)」",
                payload: .removeTodo(item.id)
            )
            Haptics.success()

        case .diary:
            var entry = DiaryEntry()
            entry.text = text
            diary.add(entry)
            MemoryExtractor.afterDiary(entry)
            ActionReceiptStore.shared.record(
                action: "diary.write",
                target: entry.title,
                summary: "记了一笔",
                payload: .removeDiary(entry.id)
            )
            Haptics.success()

        case .status, .actions:
            break
        }

        draft = ""
        inputFocused = false
    }

    private func loadErrorBanner(_ message: String, dismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.gmMeta)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("知道了", action: dismiss)
                .font(.gmControl)
                .foregroundStyle(Theme.accentText)
        }
        .glassCard(corner: 14, padding: Space.m)
        .shadow(color: GlassSoft.softShadow, radius: 6, x: 0, y: 2)
        .shadow(color: GlassSoft.outerShadow, radius: 2, x: 0, y: 1)
    }

}
