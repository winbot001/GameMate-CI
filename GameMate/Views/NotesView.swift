import SwiftUI
import Foundation
import UIKit

/// 从行动页单独打开原来的周历，沿用编辑器和批量写入日历功能。
struct LegacyTodoListView: View {
    var body: some View { NotesView(weeklyList: true) }
}

/// 保留 status 持久化值及截图参数，切换分段时共用同一组页头入口。
struct NotesView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case status
        case diary
        case library

        var id: String { rawValue }

        var title: String {
            switch self {
            case .status: return "回顾"
            case .diary: return "日记"
            case .library: return "资料库"
            }
        }
    }

    private enum Period: String {
        case day
        case week
    }

    private enum EditorTarget: Identifiable {
        case newTodo(Date?)
        case editTodo(TodoItem)
        case newDiary
        case editDiary(DiaryEntry)
        case previewDiary(DiaryEntry)
        case knowledge
        case document(KnowledgeDocument)
        case quickNote
        case memory

        var id: String {
            switch self {
            case .newTodo(let date): return "newTodo-\(date?.timeIntervalSince1970 ?? 0)"
            case .editTodo(let item): return "todo-\(item.id.uuidString)"
            case .newDiary: return "newDiary"
            case .editDiary(let entry): return "diary-\(entry.id.uuidString)"
            case .previewDiary(let entry): return "preview-\(entry.id.uuidString)"
            case .knowledge: return "knowledge"
            case .document(let document): return "document-\(document.id)"
            case .quickNote: return "quickNote"
            case .memory: return "memory"
            }
        }
    }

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

    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var router = AppRouter.shared
    @State private var mode: Mode = NotesView.initialMode
    @State private var period: Period = ProcessInfo.processInfo.arguments.contains("-footprintWeek") ? .week : .day
    @State private var selectedDayKey: String = ExperienceCalendar.dayKey(Date())
    @State private var editor: EditorTarget?
    @State private var pendingDelete: PendingDelete?
    @State private var showSettings = false
    @State private var calendarMessage: String?
    @State private var shareURL: URL?
    @State private var renderingShare = false
    /// 半分钟刷新一次派生读数（「放下手机」等随时间增长的读数不再停在进页面的那一秒）
    @State private var clock = Date()

    @State private var experience = ExperienceStore.shared
    @State private var activity = ActivityMonitorService.shared
    @State private var usage = AppUsageTracker.shared

    private static let modeKey = "gm.notes.mode"
    private let weeklyList: Bool

    init(weeklyList: Bool = false) {
        self.weeklyList = weeklyList
    }

    private static var initialMode: Mode {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-startSegment"),
           arguments.index(after: index) < arguments.endIndex {
            let raw = arguments[arguments.index(after: index)]
            if raw == "actions" || raw == "review" { return .status }
            if raw == "knowledge" { return .library }
            if let mode = Mode(rawValue: raw) { return mode }
        }
        if let raw = UserDefaults.standard.string(forKey: modeKey),
           let saved = Mode(rawValue: raw) { return saved }
        return .status
    }

    private var todayKey: String { ExperienceCalendar.dayKey(Date()) }
    private var calendar: Calendar { Calendar.current }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if weeklyList {
                            todoContent
                        } else {
                            header.id("tabTop")
                            modeBar
                            switch mode {
                            case .status: statusContent
                            case .diary: diaryContent
                            case .library:
                                FootprintLibrary(openLibrary: { editor = .knowledge },
                                                 openDocument: { editor = .document($0) })
                            }
                        }
                    }
                    .padding(.horizontal, MistMetric.hPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 18)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .dismissKeyboardOnTap()
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(weeklyList ? "待办周历" : "足迹")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(weeklyList ? .visible : .hidden, for: .navigationBar)
                .toolbar {
                    if weeklyList {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }
                        }
                    }
                }
                .onChange(of: router.tabReselect) { _, _ in
                    guard !weeklyList, router.tab == .notes else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("tabTop", anchor: .top) }
                }
                .onChange(of: router.pendingDiaryEntryID, initial: true) { _, id in
                    guard !weeklyList, let id else { return }
                    router.pendingDiaryEntryID = nil
                    mode = .diary
                    proxy.scrollTo("tabTop", anchor: .top)
                    if let entry = diary.entries.first(where: { $0.id == id }) {
                        editor = .previewDiary(entry)
                    }
                }
                .onChange(of: mode) { _, newMode in
                    UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeKey)
                    proxy.scrollTo("tabTop", anchor: .top)
                }
                .task { refreshDerived() }
                .task {
                    guard !weeklyList else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 30_000_000_000)
                        guard !Task.isCancelled else { break }
                        clock = Date()
                    }
                }
                .onChange(of: statusMonitoringVisible, initial: true) { _, visible in
                    guard !weeklyList else { return }
                    if visible { startStatusMonitoring() } else { activity.stop() }
                }
                .onChange(of: todos.items) { _, _ in refreshDerived() }
                .onChange(of: diary.entries) { _, _ in refreshDerived() }
                .onChange(of: activity.snapshot) { _, _ in refreshDerived() }
                .confirmationDialog(
                    pendingDelete?.prompt ?? "删除？",
                    isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                    titleVisibility: .visible
                ) {
                    if let pendingDelete {
                        Button("删除", role: .destructive) { confirmDelete(pendingDelete) }
                    }
                    Button("取消", role: .cancel) { pendingDelete = nil }
                } message: {
                    Text("删除后 4 秒内仍可在底部收据条撤销。")
                }
                .sheet(isPresented: $showSettings) { SettingsView() }
                .sheet(item: $editor) { target in
                    switch target {
                    case .newTodo(let date):
                        TodoEditorView(item: nil, initialDueDate: date)
                    case .editTodo(let item):
                        TodoEditorView(item: item)
                    case .newDiary:
                        DiaryEditorView(entry: nil)
                    case .editDiary(let entry):
                        DiaryEditorView(entry: entry)
                    case .previewDiary(let entry):
                        DiaryPreviewView(entry: entry)
                    case .knowledge:
                        KnowledgeBaseView()
                    case .document(let document):
                        NavigationStack {
                            KnowledgeDocumentDetailView(documentID: document.id, fallback: document)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("完成") { editor = nil }
                                    }
                                }
                        }
                    case .quickNote:
                        QuickCaptureSheet(kind: .note)
                    case .memory:
                        MemoryCenterView()
                    }
                }
                .alert("系统日历", isPresented: Binding(
                    get: { calendarMessage != nil },
                    set: { if !$0 { calendarMessage = nil } }
                )) {
                    Button("好", role: .cancel) { calendarMessage = nil }
                } message: {
                    Text(calendarMessage ?? "")
                }
            }
        }
    }

    /// 活动监测只在「足迹 › 状态」页可见且 App 在前台时开启，离开或退后台立刻停传感器。
    private var statusMonitoringVisible: Bool {
        !weeklyList && router.tab == .notes && !router.askPresented && router.pendingDiaryEntryID == nil
            && mode == .status && scenePhase == .active
    }

    private func startStatusMonitoring() {
        // 截图 / 自动化流程不弹系统权限框、不碰真实传感器（演示数据由 -seedFootprintDemo 写入）
        guard !ScreenshotMode.isScreenshotRun else { return }
        activity.start()
        if activity.authorization == .unknown {
            // 首次进入状态页拉起系统「运动与健身」授权框；允许回调里自动接上采集与今日历史
            activity.requestAuthorization()
        }
    }

    private func refreshDerived() {
        guard !weeklyList else { return }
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
        experience.refreshDerived(diary: diary.entries, todos: todos.items, chats: [], now: now)
    }

    // MARK: - 头部与分段

    private var header: some View {
        let p = Mist.palette(scheme)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("足迹").font(MistType.pageTitle).foregroundStyle(p.textPrimary).accessibilityAddTraits(.isHeader)
                Text(Self.dateLine(Date())).font(MistType.sans(13, weight: .medium, relativeTo: .footnote)).foregroundStyle(p.textSecondary)
            }
            Spacer(minLength: 0)
            if mode == .diary {
                MistCircleIconButton(systemName: "mic", label: "语音速记") { editor = .quickNote }
            } else {
                MistCircleIconButton(systemName: "square.and.pencil", label: "写日记") { editor = .newDiary }
            }
            MistCircleIconButton(systemName: "gearshape", label: "设置") { showSettings = true }
        }
    }

    private static func dateLine(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: date)
    }

    private var modeBar: some View {
        Picker("足迹", selection: $mode) {
            ForEach(Mode.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: mode)
    }

    // MARK: - 状态

    private var weekDays: [LifeDay] {
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        weekCalendar.minimumDaysInFirstWeek = 4
        let end = Date()
        guard let interval = weekCalendar.dateInterval(of: .weekOfYear, for: end) else {
            return [experience.todayDay()]
        }
        var scoped = experience.allDays.filter { day in
            guard let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else { return false }
            return date >= interval.start && date < interval.end
        }
        let today = experience.todayDay()
        if !scoped.contains(where: { $0.dayKey == today.dayKey }) { scoped.append(today) }
        return scoped.sorted { $0.dayKey < $1.dayKey }
    }

    private var todayDay: LifeDay { experience.todayDay() }

    private var daySteps: Int { max(activity.snapshot.steps, todayDay.steps) }
    private var weekSteps: Int { weekDays.reduce(0) { $0 + max($1.steps, 0) } }

    private var weekRecap: WeeklyRecap {
        FootprintStoryEngine.week(
            containing: Date(),
            days: experience.allDays,
            todayDay: todayDay,
            calendar: calendar
        )
    }

    private var chartValues: [CGFloat] {
        if period == .day {
            let hourly = activity.snapshot.hourly
            if !hourly.isEmpty {
                let steps = hourly.map { CGFloat(max($0.steps, 0)) }
                if steps.reduce(0, +) > 0 {
                    let maxValue = max(steps.max() ?? 0, 1)
                    return steps.map { max(0.08, $0 / maxValue) }
                }
                // 没有按小时步数时用每小时主活动强度给出真实形状，避免整排等高
                let weights: [CGFloat] = hourly.map { item in
                    switch item.kind {
                    case .running, .cycling: return 2
                    case .walking: return 1
                    default: return 0
                    }
                }
                if weights.contains(where: { $0 > 0 }) {
                    let maxValue = max(weights.max() ?? 0, 1)
                    return weights.map { max(0.08, $0 / maxValue) }
                }
                return Array(repeating: 0.08, count: hourly.count)
            }
            return Array(repeating: 0.08, count: 18)
        }
        let values = weekDays.map { CGFloat(max($0.steps, 0)) }
        let maxValue = max(values.max() ?? 0, 1)
        return values.isEmpty ? Array(repeating: 0.08, count: 7) : values.map { max(0.08, $0 / maxValue) }
    }

    private var axisLabels: [String] {
        period == .day ? ["0 时", "6 时", "12 时", "18 时"] : ["一", "二", "三", "四", "五", "六", "日"]
    }

    private var rangeText: String {
        if period == .day {
            return "\(Format.zhDay(Date())) · \(Self.weekdayText(Date()))"
        }
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        guard let interval = weekCalendar.dateInterval(of: .weekOfYear, for: Date()) else { return Format.zhDay(Date()) }
        let start = interval.start
        let end = weekCalendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        return "\(Format.zhDay(start)) – \(Format.zhDay(end))"
    }

    private static func weekdayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }

    private var statusTitle: String { period == .week ? "这一周" : "你这一天" }

    /// 「你这一天」只留一句短摘要（真实数据拼出，约 30 字内），不再铺长段旁白或重复日期。
    private var statusSummaryLine: String {
        if period == .week {
            let recap = weekRecap
            return "\(recap.title)。\(recap.line)。"
        }
        let workoutSeconds = max(activity.snapshot.workoutSeconds, todayDay.workoutSeconds)
        let movement = activity.snapshot.segments
            .filter { $0.kind == .walking || $0.kind == .running || $0.kind == .cycling }
            .max { $0.duration < $1.duration }
        let movementText: String?
        let movementMinutes: Int
        if let movement, movement.duration > 0 {
            switch movement.kind {
            case .walking: movementText = "出门走了"
            case .running: movementText = "出门跑了"
            case .cycling: movementText = "骑车出门"
            default: movementText = "出门动了动"
            }
            movementMinutes = Int((movement.duration / 60).rounded())
        } else {
            let minutes = ActivityDashboardMath.minutes(workoutSeconds)
            movementText = minutes > 0 ? "运动了" : nil
            movementMinutes = minutes
        }
        let gapMinutes = FootprintStoryEngine.longestGap(usage.today.interactions)
            .map { Int(($0.seconds / 60).rounded()) } ?? 0
        let phoneDownMinutes = gapMinutes > 0
            ? gapMinutes
            : ActivityDashboardMath.minutes(usage.awayFromPhoneSeconds(at: clock))
        let now = clock
        let completedTitle = todos.completed
            .filter { item in
                guard let at = item.completedAt else { return false }
                return Calendar.current.isDate(at, inSameDayAs: now)
            }
            .sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
            .first?.title
        return FootprintDaySummary.line(
            movementText: movementText,
            movementMinutes: movementMinutes,
            phoneDownMinutes: phoneDownMinutes,
            completedTodoTitle: completedTitle
        )
    }

    /// 下方数字卡只保留预览里的两张：运动时长 / 放下手机，去掉小字副注。
    private var statusMetrics: [(title: String, value: String, icon: String)] {
        let workoutSeconds: TimeInterval = period == .week
            ? weekDays.reduce(0) { $0 + $1.workoutSeconds }
            : max(activity.snapshot.workoutSeconds, todayDay.workoutSeconds)
        let awayMinutes = ActivityDashboardMath.minutes(usage.awayFromPhoneSeconds(at: clock))
        return [
            ("运动时长", "\(ActivityDashboardMath.minutes(workoutSeconds)) 分钟", "figure.run"),
            ("放下手机", "\(awayMinutes) 分钟", "iphone.slash")
        ]
    }

    @ViewBuilder
    private var statusContent: some View {
        let p = Mist.palette(scheme)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(statusTitle)
                    .font(MistType.sectionTitle)
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 0)
                Button {
                    period = period == .week ? .day : .week
                    shareURL = nil
                    HapticFeedback.selection()
                } label: {
                    Text(period == .week ? "切换到今天" : "查看周结算")
                        .font(MistType.compactControl.weight(.semibold))
                        .foregroundStyle(p.accent)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(period == .week ? "切换到今天" : "查看周结算")

                // 保存图片收成一个小图标按钮，不再占一整行
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("保存这一天的图片")
                } else {
                    Button {
                        generateShareImage()
                    } label: {
                        Group {
                            if renderingShare {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(p.accent)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(renderingShare)
                    .accessibilityLabel("保存这一天的图片")
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ExperienceCalendar.number(period == .week ? weekSteps : daySteps))
                    .font(MistType.sans(30, weight: .bold, relativeTo: .largeTitle))
                    .foregroundStyle(p.textPrimary)
                    .monospacedDigit()
                Text("步")
                    .font(MistType.body)
                    .foregroundStyle(p.textSecondary)
                Spacer(minLength: 0)
            }

            MistStepChart(values: chartValues)
                .frame(height: 108)
                .padding(.top, 4)

            HStack {
                ForEach(axisLabels, id: \.self) { label in
                    Text(label).font(MistType.sans(11, weight: .medium, relativeTo: .caption1)).foregroundStyle(p.textSecondary)
                    if label != axisLabels.last { Spacer(minLength: 0) }
                }
            }

            Rectangle().fill(p.line).frame(height: 1)

            Text(statusSummaryLine)
                .font(MistType.sans(14, weight: .medium, relativeTo: .subheadline))
                .foregroundStyle(p.textPrimary.opacity(0.88))
                .lineSpacing(4)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .mistPanel(cornerRadius: MistMetric.panelRadius)

        FootprintSummary()
        HStack(spacing: 12) {
            Button("实时通话", systemImage: "phone") {
                guard AssistantViewModel.currentAPIKey != nil || VolcanoConfig.isConfigured else {
                    showSettings = true
                    return
                }
                router.updateAskContext(AskContext(tab: "足迹", pageDetail: "回顾"))
                router.requestCall()
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            Divider()
            Button("长期记忆", systemImage: "brain.head.profile") { editor = .memory }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 8)
        .mistPanel(cornerRadius: MistMetric.cardRadius)

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(statusMetrics.enumerated()), id: \.offset) { _, item in
                let pieces = item.value.split(separator: " ", maxSplits: 1).map { String($0) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.accent)
                        Text(item.title)
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                        Spacer(minLength: 0)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(pieces.first ?? item.value)
                            .font(MistType.sans(22, weight: .bold, relativeTo: .title3))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if pieces.count > 1 {
                            Text(pieces[1])
                                .font(MistType.sans(12.5, weight: .medium, relativeTo: .caption1))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                .mistPanel(cornerRadius: 22)
            }
        }

        timelineCard
        analyzeButton
    }

    private var timelineCard: some View {
        let p = Mist.palette(scheme)
        let now = clock
        let start = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now.addingTimeInterval(-8 * 3600)
        let safeStart = min(start, now.addingTimeInterval(-60))
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: activity.snapshot.segments,
            interactions: usage.today.interactions,
            from: safeStart,
            to: now
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今日活动时间轴")
                    .font(MistType.cardTitle)
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 0)
                Text("08:00 — 现在")
                    .font(MistType.meta)
                    .foregroundStyle(p.textSecondary)
            }
            ActivityTimelineBar(buckets: buckets)
                .frame(height: 14)
            HStack(spacing: 12) {
                legend("步行", color: p.accent)
                legend("运动", color: p.down)
                legend("看手机", color: p.up)
                legend("放下静置", color: p.textSecondary.opacity(0.5))
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(title).font(MistType.sans(11, weight: .medium, relativeTo: .caption1)).foregroundStyle(Mist.palette(scheme).textSecondary)
        }
    }

    private var analyzeButton: some View {
        let p = Mist.palette(scheme)
        return Button {
            var ctx = AskContext(tab: "足迹", pageDetail: "状态")
            ctx.itemTitle = "今日活动快照"
            ctx.activitySummary = activity.promptSummary()
            ConversationRouter.open(.pageEntry(prompt: "帮我看看今天的活动状态，我该怎么调整？", autoSend: true, context: ctx))
            Haptics.selection()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                Text("让鲸分析我的状态").font(MistType.control.weight(.semibold))
            }
            .foregroundStyle(p.onAccent)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Capsule().fill(p.accent))
        }
        .buttonStyle(.plain)
    }

    private func generateShareImage() {
        guard !renderingShare else { return }
        renderingShare = true
        Task { @MainActor in
            defer { renderingShare = false }
            let card = FootprintShareCard(
                title: statusTitle,
                steps: period == .week ? weekSteps : daySteps,
                range: rangeText,
                story: statusSummaryLine,
                values: chartValues,
                labels: axisLabels
            )
            let renderer = ImageRenderer(content: card.frame(width: 360).padding(20))
            renderer.scale = 3
            guard let image = renderer.uiImage, let data = image.pngData() else {
                Haptics.attention()
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("gamemate-footprint-\(period.rawValue)-\(todayKey).png")
            do {
                try data.write(to: url, options: .atomic)
                shareURL = url
                Haptics.success()
            } catch {
                Haptics.attention()
            }
        }
    }

    // MARK: - 待办

    private var weekDates: [Date] {
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        weekCalendar.minimumDaysInFirstWeek = 4
        let now = Date()
        let start = weekCalendar.dateInterval(of: .weekOfYear, for: now)?.start ?? weekCalendar.startOfDay(for: now)
        return (0..<7).compactMap { weekCalendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func todos(on day: Date) -> [TodoItem] {
        todos.items.filter { item in
            guard let due = item.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }.sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone { return !lhs.isDone }
            return (lhs.dueDate ?? lhs.createdAt) < (rhs.dueDate ?? rhs.createdAt)
        }
    }

    @ViewBuilder
    private var todoContent: some View {
        let p = Mist.palette(scheme)
        let selectedDate = ExperienceCalendar.date(fromDayKey: selectedDayKey) ?? Date()
        let dayItems = todos(on: selectedDate)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(Format.zhDay(selectedDate)) \(Self.weekdayText(selectedDate))")
                    .font(MistType.sectionTitle)
                    .foregroundStyle(p.textPrimary)
                Spacer(minLength: 0)
                Button {
                    editor = .newTodo(selectedDate)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                        Text("新待办").font(MistType.compactControl.weight(.semibold))
                    }
                    .foregroundStyle(p.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建待办")
            }

            HStack(spacing: 4) {
                ForEach(weekDates, id: \.self) { date in
                    let key = ExperienceCalendar.dayKey(date)
                    let selected = key == selectedDayKey
                    let isToday = calendar.isDateInToday(date)
                    Button {
                        selectedDayKey = key
                        HapticFeedback.selection()
                    } label: {
                        VStack(spacing: 4) {
                            Text(Self.weekdayShort(date))
                                .font(MistType.sans(11, weight: .medium, relativeTo: .caption1))
                            Text("\(calendar.component(.day, from: date))")
                                .font(MistType.sans(16, weight: selected ? .bold : .semibold, relativeTo: .callout))
                        }
                        .foregroundStyle(selected ? p.onAccent : (isToday ? p.accent : p.textPrimary))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(selected ? p.accent : Color.clear)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(Format.zhDay(date))")
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(6)
            .mistPanel(cornerRadius: 20)

            if dayItems.isEmpty {
                Text("这一天还没有待办")
                    .font(MistType.body)
                    .foregroundStyle(p.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .mistPanel(cornerRadius: MistMetric.cardRadius)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(dayItems.enumerated()), id: \.element.id) { index, item in
                        todoRow(item, palette: p)
                        if index < dayItems.count - 1 {
                            Rectangle().fill(p.line).frame(height: 1).padding(.leading, 52)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
            }

            Button {
                Task { await writeTodosToCalendar() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.plus").font(.system(size: 14, weight: .semibold))
                    Text("批量写入日历").font(MistType.control.weight(.semibold))
                }
                .foregroundStyle(p.accent)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Capsule().fill(p.panel))
                .overlay(Capsule().strokeBorder(p.rim, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .accessibilityLabel("把带截止时间的待办批量写入系统日历")
        }
    }

    private static func weekdayShort(_ date: Date) -> String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let weekday = Calendar.current.component(.weekday, from: date)
        return "周" + names[(weekday - 1 + 7) % 7]
    }

    private func todoRow(_ item: TodoItem, palette p: MistPalette) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                if !item.isDone { Haptics.success() }
                withAnimation(.snappy) { todos.toggle(item) }
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(item.isDone ? p.accent : p.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isDone ? "标记未完成" : "完成待办")

            Button {
                editor = .editTodo(item)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(MistType.cardTitleCompact)
                        .foregroundStyle(item.isDone ? p.textSecondary : p.textPrimary)
                        .strikethrough(item.isDone, color: p.textSecondary)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Text(timeText(item))
                            .font(MistType.meta)
                            .foregroundStyle(item.isOverdue && !item.isDone ? p.up : p.textSecondary)
                            .monospacedDigit()
                        if let rule = item.repeatRule {
                            Text(rule.title).font(MistType.meta).foregroundStyle(p.textSecondary)
                        }
                        if item.calendarEventID != nil {
                            Image(systemName: "calendar").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.accent)
                        }
                        if !item.notes.isEmpty {
                            Text(item.notes).font(MistType.meta).foregroundStyle(p.textSecondary).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("编辑") { editor = .editTodo(item) }
                Button("问鲸") {
                    dismiss()
                    var ctx = AskContext(tab: AppTab.actions.title, pageDetail: "待办周历")
                    ctx.todoTitle = item.title
                    ConversationRouter.open(.pageEntry(prompt: "这条待办该怎么安排？给我一个具体时间和步骤。", autoSend: true, context: ctx))
                }
                Button("删除", role: .destructive) { pendingDelete = .todo(item) }
            }
        }
        .padding(.vertical, 3)
    }

    private func timeText(_ item: TodoItem) -> String {
        guard let due = item.dueDate else { return "没排期" }
        let comps = calendar.dateComponents([.hour, .minute], from: due)
        let allDay = (comps.hour ?? 0) == 0 && (comps.minute ?? 0) == 0
        if allDay { return Format.zhDay(due) + " 全天" }
        return Format.zhDateTime(due)
    }

    private func writeTodosToCalendar() async {
        guard await CalendarWriter.requestAccess() else {
            calendarMessage = "没有日历权限，请在系统设置里允许「鲸」写入日历"
            return
        }
        let pending = todos.items.filter { !$0.isDone && $0.dueDate != nil }
        guard !pending.isEmpty else {
            calendarMessage = "没有带截止时间的待办"
            return
        }
        var written = 0
        var failed = 0
        for item in pending {
            do {
                let identifier = try await CalendarWriter.sync(item)
                var updated = item
                updated.calendarEventID = identifier
                todos.update(updated)
                written += 1
            } catch { failed += 1 }
        }
        calendarMessage = failed == 0 ? "已写入 \(written) 条待办" : "写入 \(written) 条，失败 \(failed) 条"
    }

    // MARK: - 日记

    private var diaryEntriesSorted: [DiaryEntry] {
        diary.entries.sorted { $0.date > $1.date }
    }

    @ViewBuilder
    private var diaryContent: some View {
        let p = Mist.palette(scheme)
        HStack {
            Text("日记").font(MistType.sectionTitle).foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            Button {
                editor = .newDiary
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                    Text("写日记").font(MistType.compactControl.weight(.semibold))
                }
                .foregroundStyle(p.accent)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("写日记")
        }

        if diaryEntriesSorted.isEmpty {
            Text("还没有日记，写下今天的一段吧。")
                .font(MistType.body)
                .foregroundStyle(p.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(24)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
        } else {
            ForEach(diaryEntriesSorted) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(Format.zhDateTime(entry.date))
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                        Spacer(minLength: 0)
                        if entry.title.isEmpty == false {
                            Text(entry.title)
                                .font(MistType.meta.weight(.semibold))
                                .foregroundStyle(p.accent)
                                .lineLimit(1)
                        }
                    }
                    Text(entry.bodyPreview.isEmpty ? entry.text : entry.bodyPreview)
                        .font(MistType.body)
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
                .contentShape(Rectangle())
                .onTapGesture { editor = .previewDiary(entry) }
                .contextMenu {
                    Button("编辑") { editor = .editDiary(entry) }
                    Button("删除", role: .destructive) { pendingDelete = .diary(entry) }
                }
            }
        }
    }

    // MARK: - 删除

    private func confirmDelete(_ pending: PendingDelete) {
        pendingDelete = nil
        switch pending {
        case .todo(let item):
            todos.remove(id: item.id)
            dismiss() // 让行动页底部的撤销收据立即可见
        case .diary(let entry):
            diary.remove(id: entry.id)
        }
    }
}

// 保持私有触觉别名
private enum HapticFeedback {
    static func selection() { Haptics.selection() }
}

/// 状态卡活动柱状图
struct MistStepChart: View {
    let values: [CGFloat]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: values.count > 12 ? 3 : 6) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(p.accent.opacity(0.82))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, geo.size.height * min(max(value, 0.05), 1)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// 分享图片卡片
struct FootprintShareCard: View {
    let title: String
    let steps: Int
    let range: String
    let story: String
    let values: [CGFloat]
    let labels: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("鲸 · 足迹")
                    .font(MistType.sans(13, weight: .semibold, relativeTo: .footnote))
                    .foregroundStyle(Mist.lightPalette.accent)
                Spacer(minLength: 0)
                Text(range)
                    .font(MistType.meta)
                    .foregroundStyle(Mist.lightPalette.textSecondary)
            }
            Text(title)
                .font(MistType.sectionTitle)
                .foregroundStyle(Mist.lightPalette.textPrimary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(steps)")
                    .font(MistType.sans(30, weight: .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Mist.lightPalette.textPrimary)
                Text("步").font(MistType.body).foregroundStyle(Mist.lightPalette.textSecondary)
            }
            MistStepChart(values: values)
                .frame(height: 80)
            HStack {
                ForEach(labels, id: \.self) { label in
                    Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(Mist.lightPalette.textSecondary)
                    if label != labels.last { Spacer(minLength: 0) }
                }
            }
            Text(story)
                .font(MistType.body)
                .foregroundStyle(Mist.lightPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Mist.lightPalette.panelOpaque)
        )
        .environment(\.colorScheme, .light)
    }
}

