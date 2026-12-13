import Foundation
import Observation
import UserNotifications

// MARK: - 三个固定时段

enum HabitReminderSlot: String, CaseIterable, Codable, Identifiable, Hashable {
    case morning
    case midday
    case night

    var id: String { rawValue }

    /// P2a 固定时间，不开放自定义；设置页只展示，不给选择器。
    var hour: Int {
        switch self {
        case .morning: return 7
        case .midday: return 12
        case .night: return 21
        }
    }

    var minute: Int { 30 }

    var title: String {
        switch self {
        case .morning: return "早安简报"
        case .midday: return "午间状态"
        case .night: return "夜间收录"
        }
    }

    var fixedTimeText: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var notificationIdentifier: String { "habit-\(rawValue)" }

    /// 为未来某一天排程时用的 identifier：`habit-morning-2026-12-13`。
    /// 旧版固定 id（`habit-morning`）仍能解析，升级后不会留下孤儿通知。
    func notificationIdentifier(for dayKey: String) -> String {
        "habit-\(rawValue)-\(dayKey)"
    }

    var categoryIdentifier: String? {
        switch self {
        case .morning: return nil
        case .midday: return "habit.midday"
        case .night: return "habit.night"
        }
    }

    init?(notificationIdentifier: String) {
        guard notificationIdentifier.hasPrefix("habit-") else { return nil }
        let rest = notificationIdentifier.dropFirst("habit-".count)
        // 兼容 `habit-morning`（旧版，固定 id）与 `habit-morning-2026-12-13`（新版，按天排程）。
        let raw = rest.split(separator: "-").first.map(String.init) ?? ""
        guard let slot = HabitReminderSlot(rawValue: raw) else { return nil }
        self = slot
    }
}

enum HabitReminderAction {
    static let middayTired = "habit.midday.tired"
    static let middayOK = "habit.midday.ok"
    static let middayEnergetic = "habit.midday.energetic"
    static let nightArchive = "habit.night.archive"
    static let nightEdit = "habit.night.edit"
}

struct HabitReminderPreferences: Equatable {
    var morningEnabled: Bool
    var middayEnabled: Bool
    var nightEnabled: Bool

    init(morningEnabled: Bool = true, middayEnabled: Bool = true, nightEnabled: Bool = true) {
        self.morningEnabled = morningEnabled
        self.middayEnabled = middayEnabled
        self.nightEnabled = nightEnabled
    }

    @MainActor
    init(settings: SettingsStore) {
        morningEnabled = settings.morningBrief
        middayEnabled = settings.middayBrief
        nightEnabled = settings.eveningBrief
    }

    func isEnabled(_ slot: HabitReminderSlot) -> Bool {
        switch slot {
        case .morning: return morningEnabled
        case .midday: return middayEnabled
        case .night: return nightEnabled
        }
    }
}

// MARK: - 投递与降频状态

struct HabitReminderDelivery: Codable, Hashable, Identifiable {
    var id: String { "\(dayKey)|\(slot.rawValue)" }
    var slot: HabitReminderSlot
    var dayKey: String
    var scheduledAt: Date
    var deliveredAt: Date?
    var openedAt: Date?
    /// 旧版用于避免重复降频的标记；现在降频只留一套，这个字段只为旧文件解码兼容保留。
    var budgetIgnored: Bool? = nil
}

struct HabitReminderState: Codable, Equatable {
    var deliveries: [HabitReminderDelivery] = []
    /// slot.rawValue -> 暂停截止时间
    var pauseUntil: [String: Date] = [:]

    func delivery(slot: HabitReminderSlot, dayKey: String) -> HabitReminderDelivery? {
        deliveries.first { $0.slot == slot && $0.dayKey == dayKey }
    }

    func deliveryCount(on dayKey: String) -> Int {
        deliveries.filter { $0.dayKey == dayKey }.count
    }
}

// MARK: - 纯规则：时段、预算、静默、降频

/// 通知排程看到的统一预算快照。实际降频状态来自 `ProactiveBus`，
/// 规则层只做纯函数判断，单测可以注入。
struct HabitReminderBudgetPolicy: Equatable {
    var reducedUntil: Date?
    var dailyLimit: Int

    init(reducedUntil: Date? = nil, dailyLimit: Int = HabitReminderRules.dailyBudget) {
        self.reducedUntil = reducedUntil
        self.dailyLimit = dailyLimit
    }

    static let standard = HabitReminderBudgetPolicy()

    func limit(at date: Date) -> Int {
        if let reducedUntil, reducedUntil > date { return 1 }
        return dailyLimit
    }
}

enum HabitReminderRules {
    static let dailyBudget = 3
    /// 投递后 2 小时内没点开，算一次「被无视」
    static let ignoredWindow: TimeInterval = 2 * 60 * 60
    /// 连续 3 次无视后暂停 7 天
    static let pauseDuration: TimeInterval = 7 * 24 * 60 * 60
    static let quietStartMinute = QuietHours.startMinute
    static let quietEndMinute = QuietHours.endMinute
    /// 三时段通知 id 的统一前缀（旧版 `habit-morning` 与新版 `habit-morning-2026-12-13` 都算）。
    static let identifierPrefix = "habit-"
    /// 一次 sync 预排未来 7 天：用户不开 App 也不会第二天就断联。
    static let schedulingDays = 7
    /// 历史投递只留 14 天，够判定连续无视，也不让文件无限长
    static let historyWindow: TimeInterval = 14 * 24 * 60 * 60

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        // 与全站统一静默配置共用同一个闸门：23:00–07:00。
        !NotificationGate.shouldSchedule(at: date, channel: .habitReminder, calendar: calendar)
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        ScheduledTaskRules.dayKey(date, calendar: calendar)
    }

    static func occurrence(
        _ slot: HabitReminderSlot,
        on day: Date,
        calendar: Calendar = .current
    ) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = slot.hour
        components.minute = slot.minute
        components.second = 0
        return calendar.date(from: components)
    }

    /// 下一次严格晚于 now 的时段；跨天、时区、夏令时都由传入的 calendar 决定。
    static func nextOccurrence(
        _ slot: HabitReminderSlot,
        after now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        for offset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let candidate = occurrence(slot, on: day, calendar: calendar) else {
                continue
            }
            if candidate > now { return candidate }
        }
        return nil
    }

    /// 从最近一次往回数：连续多少次「投递后 2 小时内没点开」。
    /// 只统计已经过了 2 小时判定窗口的投递；窗口内的新投递不算，也不打断旧记录。
    static func ignoredStreak(
        slot: HabitReminderSlot,
        in deliveries: [HabitReminderDelivery],
        now: Date
    ) -> Int {
        let confirmed = deliveries
            .filter {
                $0.slot == slot
                    && $0.deliveredAt != nil
                    && $0.deliveredAt!.addingTimeInterval(ignoredWindow) <= now
            }
            .sorted { $0.deliveredAt! > $1.deliveredAt! }

        var streak = 0
        for delivery in confirmed {
            let openedInTime = delivery.openedAt.map {
                $0 <= delivery.deliveredAt!.addingTimeInterval(ignoredWindow)
            } ?? false
            if openedInTime { break }
            streak += 1
        }
        return streak
    }

    /// 「两小时内没点开」不再只认点通知本身：该时段发出后 2 小时内，
    /// 用户主动从 App 图标进来用过，也算有回应（对应评测 P1-6）。
    /// 返回需要补写 `openedAt` 的投递。
    static func implicitOpens(
        in state: HabitReminderState,
        now: Date
    ) -> [HabitReminderDelivery] {
        state.deliveries.filter { delivery in
            guard delivery.openedAt == nil, let deliveredAt = delivery.deliveredAt else { return false }
            let elapsed = now.timeIntervalSince(deliveredAt)
            return elapsed >= 0 && elapsed <= ignoredWindow
        }
    }

    static func pauseDeadline(
        slot: HabitReminderSlot,
        in state: HabitReminderState,
        now: Date
    ) -> Date? {
        guard let until = state.pauseUntil[slot.rawValue], until > now else { return nil }
        return until
    }

    static func activePauses(in state: HabitReminderState, now: Date) -> [HabitReminderSlot] {
        HabitReminderSlot.allCases.filter { pauseDeadline(slot: $0, in: state, now: now) != nil }
    }

    /// 手动恢复：清掉暂停和该时段历史，避免下一次对账立刻又暂停。
    static func resumed(_ state: HabitReminderState, slot: HabitReminderSlot) -> HabitReminderState {
        var result = state
        result.pauseUntil[slot.rawValue] = nil
        result.deliveries.removeAll { $0.slot == slot }
        return result
    }

    /// App 启动 / 回前台时对账：补齐已到点的投递、自动暂停、到期恢复。
    static func reconciled(
        _ state: HabitReminderState,
        now: Date,
        authorized: Bool,
        calendar: Calendar = .current
    ) -> HabitReminderState {
        var result = state

        // 历史瘦身；未来还没到点的排程记录留着，由 store 在重排前清掉。
        result.deliveries = result.deliveries.filter {
            $0.scheduledAt > now || now.timeIntervalSince($0.scheduledAt) <= historyWindow
        }

        if authorized {
            // 本地通知没有「已送达」回调；到了排程时间就按已投递记账。
            for index in result.deliveries.indices
            where result.deliveries[index].deliveredAt == nil
                && result.deliveries[index].scheduledAt <= now {
                result.deliveries[index].deliveredAt = result.deliveries[index].scheduledAt
            }
        } else {
            // 通知权限没开，没真正投递过，不能算进「被无视」。
            result.deliveries.removeAll { $0.deliveredAt == nil }
        }

        for slot in HabitReminderSlot.allCases {
            if let until = result.pauseUntil[slot.rawValue] {
                if until <= now {
                    // 7 天到了：自动恢复，同时清掉旧历史，避免立刻再次触发暂停。
                    result.pauseUntil[slot.rawValue] = nil
                    result.deliveries.removeAll { $0.slot == slot }
                }
                continue
            }

            let streak = ignoredStreak(slot: slot, in: result.deliveries, now: now)
            guard streak >= 3 else { continue }

            let confirmed = result.deliveries
                .filter {
                    $0.slot == slot
                        && $0.deliveredAt != nil
                        && $0.deliveredAt!.addingTimeInterval(ignoredWindow) <= now
                }
                .sorted { $0.deliveredAt! > $1.deliveredAt! }
            guard let latest = confirmed.first, let deliveredAt = latest.deliveredAt else {
                continue
            }

            let ignoredAt = deliveredAt.addingTimeInterval(ignoredWindow)
            let naturalEnd = ignoredAt.addingTimeInterval(pauseDuration)
            // 如果 App 很久没开、发现时 7 天已经过去，至少从发现当刻再暂停 7 天。
            result.pauseUntil[slot.rawValue] = naturalEnd > now
                ? naturalEnd
                : now.addingTimeInterval(pauseDuration)
        }

        return result
    }

    /// 排下一次触发：每个开启且未暂停的时段最多一条，且不排到静默时段。
    /// 返回的日期都严格晚于 now；调用方负责清掉旧的待投递通知。
    static func plan(
        state: HabitReminderState,
        preferences: HabitReminderPreferences,
        now: Date,
        calendar: Calendar = .current,
        budget: HabitReminderBudgetPolicy = .standard
    ) -> [HabitReminderSlot: Date] {
        var result: [HabitReminderSlot: Date] = [:]
        var plannedByDay: [String: Int] = [:]

        for slot in HabitReminderSlot.allCases where preferences.isEnabled(slot) {
            if let until = state.pauseUntil[slot.rawValue], until > now { continue }
            guard let fire = nextOccurrence(slot, after: now, calendar: calendar) else { continue }
            // 23:00–07:00 全静默：任何落在静默时段的触发都不排。
            guard !isQuiet(fire, calendar: calendar) else { continue }

            let key = dayKey(fire, calendar: calendar)
            let used = state.deliveryCount(on: key) + (plannedByDay[key] ?? 0)
            guard used < budget.limit(at: fire) else { continue }
            guard state.delivery(slot: slot, dayKey: key) == nil else { continue }
            result[slot] = fire
            plannedByDay[key, default: 0] += 1
        }

        return result
    }

    /// 预排未来 N 天的一次触发。
    struct Occurrence: Equatable {
        var slot: HabitReminderSlot
        var fireDate: Date
        var dayKey: String
    }

    /// 一次 sync 排满未来 7 天（含今天剩下的时段）：
    /// - 每个启用且未暂停的时段，每天最多 1 条；
    /// - 每天不超过当日预算（降频期 = 1 条）；
    /// - 静默窗口内的触发一律不排；
    /// - 已经投递/排过的「时段 + 天」不重复占位。
    static func weeklyPlan(
        state: HabitReminderState,
        preferences: HabitReminderPreferences,
        now: Date,
        calendar: Calendar = .current,
        budget: HabitReminderBudgetPolicy = .standard,
        days: Int = HabitReminderRules.schedulingDays
    ) -> [Occurrence] {
        let window = max(1, days)
        var result: [Occurrence] = []
        var plannedByDay: [String: Int] = [:]
        var plannedSlots: Set<String> = []

        for offset in 0..<window {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            for slot in HabitReminderSlot.allCases where preferences.isEnabled(slot) {
                guard let fire = occurrence(slot, on: day, calendar: calendar), fire > now else { continue }
                // 暂停只压住暂停期内的触发；到期后的日子照常预排，用户不用再开一次 App。
                if let until = state.pauseUntil[slot.rawValue], until > fire { continue }
                guard !isQuiet(fire, calendar: calendar) else { continue }

                let key = dayKey(fire, calendar: calendar)
                let marker = "\(key)|\(slot.rawValue)"
                guard !plannedSlots.contains(marker) else { continue }
                guard state.delivery(slot: slot, dayKey: key) == nil else { continue }

                let used = state.deliveryCount(on: key) + (plannedByDay[key] ?? 0)
                guard used < budget.limit(at: fire) else { continue }

                result.append(Occurrence(slot: slot, fireDate: fire, dayKey: key))
                plannedSlots.insert(marker)
                plannedByDay[key, default: 0] += 1
            }
        }

        return result.sorted { $0.fireDate < $1.fireDate }
    }
}

// MARK: - 落盘状态

@MainActor
@Observable
final class HabitReminderStore {
    static let shared = HabitReminderStore()

    private(set) var state: HabitReminderState

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("habit_reminders.json")
        state = HabitReminderState()
        load()
        if ScreenshotMode.habitDegradedDemo {
            seedDemoPauses()
        }
    }

    @discardableResult
    func reconcile(now: Date = Date(), authorized: Bool) -> HabitReminderState {
        let next = HabitReminderRules.reconciled(state, now: now, authorized: authorized)
        if next != state {
            state = next
            save()
        }
        // 降频只有一套：三时段通知自己的「连续 3 次两小时内没点开 → 这个时段暂停 7 天」
        // （见 HabitReminderRules.reconciled）。同一次无视不再同时上报统一账本做全局降频，
        // 避免一次行为被罚两次（对应评测 P1-4）。
        return state
    }

    /// 图标进入也算「点开过」：把当天发出后 2 小时内、还没记 openedAt 的投递补上，
    /// 免得被误判成「两小时内没点开」而误降频（对应评测 P1-6）。
    @discardableResult
    func markImplicitlyOpened(now: Date = Date()) -> Int {
        let targets = HabitReminderRules.implicitOpens(in: state, now: now)
        guard !targets.isEmpty else { return 0 }
        var changed = false
        for target in targets {
            guard let index = state.deliveries.firstIndex(where: {
                $0.slot == target.slot && $0.dayKey == target.dayKey
            }) else { continue }
            state.deliveries[index].openedAt = now
            changed = true
        }
        if changed { save() }
        return targets.count
    }

    /// 重排前清掉还没到点的旧记录；已投递的历史保留着做降频判断。
    func resetFutureScheduled(now: Date = Date()) {
        let count = state.deliveries.count
        state.deliveries.removeAll { $0.deliveredAt == nil && $0.scheduledAt > now }
        if state.deliveries.count != count { save() }
    }

    func recordScheduled(slot: HabitReminderSlot, dayKey: String, scheduledAt: Date) {
        if let index = state.deliveries.firstIndex(where: { $0.slot == slot && $0.dayKey == dayKey }) {
            state.deliveries[index].scheduledAt = scheduledAt
            state.deliveries[index].deliveredAt = nil
            state.deliveries[index].openedAt = nil
        } else {
            state.deliveries.append(
                HabitReminderDelivery(
                    slot: slot,
                    dayKey: dayKey,
                    scheduledAt: scheduledAt,
                    deliveredAt: nil,
                    openedAt: nil
                )
            )
        }
        save()
    }

    func markDelivered(slot: HabitReminderSlot, dayKey: String?, at date: Date) {
        if let index = indexFor(slot: slot, dayKey: dayKey) {
            if state.deliveries[index].deliveredAt == nil {
                state.deliveries[index].deliveredAt = date
                save()
            }
        } else {
            state.deliveries.append(
                HabitReminderDelivery(
                    slot: slot,
                    dayKey: dayKey ?? HabitReminderRules.dayKey(date),
                    scheduledAt: date,
                    deliveredAt: date,
                    openedAt: nil
                )
            )
            save()
        }
        // 前台收到通知也立刻占住预算，避免同一时段又插一条 in-app 消息。
        ProactiveBus.shared.recordDelivered(
            ProactiveRequest(
                source: .threeSlotReminder,
                key: slot.notificationIdentifier(for: dayKey ?? HabitReminderRules.dayKey(date)),
                date: date
            )
        )
    }

    func markOpened(slot: HabitReminderSlot, dayKey: String?, at date: Date) {
        if let index = indexFor(slot: slot, dayKey: dayKey) {
            if state.deliveries[index].deliveredAt == nil {
                state.deliveries[index].deliveredAt = state.deliveries[index].scheduledAt
            }
            state.deliveries[index].openedAt = date
            save()
        } else {
            state.deliveries.append(
                HabitReminderDelivery(
                    slot: slot,
                    dayKey: dayKey ?? HabitReminderRules.dayKey(date),
                    scheduledAt: date,
                    deliveredAt: date,
                    openedAt: date
                )
            )
            save()
        }
    }

    func pauseUntil(for slot: HabitReminderSlot, now: Date = Date()) -> Date? {
        HabitReminderRules.pauseDeadline(slot: slot, in: state, now: now)
    }

    func pausedSlots(now: Date = Date()) -> [HabitReminderSlot] {
        HabitReminderRules.activePauses(in: state, now: now)
    }

    func resume(_ slot: HabitReminderSlot) {
        let next = HabitReminderRules.resumed(state, slot: slot)
        if next != state {
            state = next
            save()
        }
    }

    // MARK: - 内部

    private func indexFor(slot: HabitReminderSlot, dayKey: String?) -> Int? {
        if let dayKey {
            return state.deliveries.firstIndex { $0.slot == slot && $0.dayKey == dayKey }
        }
        return state.deliveries.lastIndex { $0.slot == slot }
    }

    private func seedDemoPauses() {
        let now = Date()
        state.pauseUntil[HabitReminderSlot.morning.rawValue] = now.addingTimeInterval(5 * 24 * 60 * 60)
        state.pauseUntil[HabitReminderSlot.night.rawValue] = now.addingTimeInterval(5 * 24 * 60 * 60)
        // 只留在内存里，不落盘：截图结束后下一次默认启动仍是全开状态。
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode(HabitReminderState.self, from: data) {
            state = decoded
        } else {
            AppLog.error("三时段提醒状态读取失败，已忽略旧文件")
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("三时段提醒状态保存失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 设置页开关的展示判据（P1-5）

/// 系统通知被拒时，三时段开关一律显示为关、且不可开：
/// 不再出现「开着却永远收不到」的假开启。
enum HabitReminderToggleVisibility {
    static func isOn(stored: Bool, status: UNAuthorizationStatus) -> Bool {
        status == .denied ? false : stored
    }

    static func isEditable(status: UNAuthorizationStatus) -> Bool {
        status != .denied
    }
}

// MARK: - 权限

@MainActor
enum HabitReminderPermission {
    private static let askedKey = "gm.habitReminder.permissionAsked.v1"

    /// 是否已经自动问过一次（答案卡动作后只问一次）。
    static var hasAsked: Bool {
        get { UserDefaults.standard.bool(forKey: askedKey) }
        set { UserDefaults.standard.set(newValue, forKey: askedKey) }
    }

    static func markAsked() {
        hasAsked = true
    }

    static func status() async -> UNAuthorizationStatus {
        let center = UNUserNotificationCenter.current()
        return await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// 只有用户主动动作（答案卡动作 / 设置开关 / 开启通知按钮）才调用。
    /// 冷启动、从通知进入都不会走到这里。
    @discardableResult
    static func request() async -> Bool {
        markAsked()
        let center = UNUserNotificationCenter.current()
        switch await status() {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return false
        }
    }
}

// MARK: - 排程与通知处理

@MainActor
enum HabitReminders {
    private static var syncing = false
    private static var needsResync = false

    /// 注册通知动作；不请求权限，可以在 App 启动时无条件调用。
    static func installCategories() {
        let midday = UNNotificationCategory(
            identifier: HabitReminderSlot.midday.categoryIdentifier ?? "habit.midday",
            actions: [
                UNNotificationAction(identifier: HabitReminderAction.middayTired, title: "累", options: []),
                UNNotificationAction(identifier: HabitReminderAction.middayOK, title: "还行", options: []),
                UNNotificationAction(identifier: HabitReminderAction.middayEnergetic, title: "有精神", options: [])
            ],
            intentIdentifiers: [],
            options: []
        )
        let night = UNNotificationCategory(
            identifier: HabitReminderSlot.night.categoryIdentifier ?? "habit.night",
            actions: [
                UNNotificationAction(identifier: HabitReminderAction.nightArchive, title: "归档", options: [.foreground]),
                UNNotificationAction(identifier: HabitReminderAction.nightEdit, title: "改一句", options: [.foreground])
            ],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([midday, night])
    }

    /// App 启动、回前台、设置变化、权限变化时调用。
    /// 只读权限状态，绝不在这里弹系统授权框。
    static func sync(todos: TodoStore, diary: DiaryStore, settings: SettingsStore) async {
        if syncing {
            needsResync = true
            return
        }
        syncing = true
        await syncOnce(todos: todos, diary: diary, settings: settings)
        syncing = false

        if needsResync {
            needsResync = false
            await sync(todos: todos, diary: diary, settings: settings)
        }
    }

    private static func syncOnce(todos: TodoStore, diary: DiaryStore, settings: SettingsStore) async {
        let center = UNUserNotificationCenter.current()

        // 先撤掉所有属于三时段的通知：包括旧版固定 id、旧版早/晚简报，
        // 以及上一次 sync 排出去的未来 7 天（`habit-<slot>-<dayKey>`），避免重复。
        let stale = await pendingIdentifiers(center).filter {
            $0.hasPrefix(HabitReminderRules.identifierPrefix)
                || $0 == "brief-morning"
                || $0 == "brief-evening"
        }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
        // 待投递通知已全部撤掉，预算占位也跟着清空，等重排后重新登记。
        ProactiveBus.shared.clearScheduled(source: .threeSlotReminder)

        // 截图 / 自动化流程不碰真实通知，避免截图被横幅或权限框打断。
        guard !ScreenshotMode.isScreenshotRun else { return }

        let now = Date()
        let calendar = Calendar.current
        HabitReminderStore.shared.resetFutureScheduled(now: now)

        let status = await authorizationStatus(center)
        let authorized = status == .authorized || status == .provisional
        _ = HabitReminderStore.shared.reconcile(now: now, authorized: authorized)
        guard authorized else { return }

        // 今天已经投递过的通知也要占住预算，避免打开 App 后又插一条 in-app 简报。
        let todayKey = HabitReminderRules.dayKey(now, calendar: calendar)
        for delivery in HabitReminderStore.shared.state.deliveries
        where delivery.dayKey == todayKey {
            guard let deliveredAt = delivery.deliveredAt else { continue }
            // 本地通知没有「已送达」回调：对账时把同一份事实写给统一闸门，
            // 避免已投递的时段又被更高优先级的请求顶掉第二条。
            ProactiveBus.shared.recordDelivered(
                ProactiveRequest(
                    source: .threeSlotReminder,
                    key: delivery.slot.notificationIdentifier(for: delivery.dayKey),
                    date: deliveredAt
                ),
                now: now,
                calendar: calendar
            )
        }

        // 「今天别打扰」同样压住三时段提醒。
        guard !ProactiveBrief.isMutedToday(now: now) else { return }

        let preferences = HabitReminderPreferences(settings: settings)
        let budgetPolicy = HabitReminderBudgetPolicy(
            reducedUntil: ProactiveBus.shared.reducedUntil
        )
        // 一次 sync 排满未来 7 天：即使用户接下来几天都不开 App，提醒也不会断。
        let plans = HabitReminderRules.weeklyPlan(
            state: HabitReminderStore.shared.state,
            preferences: preferences,
            now: now,
            calendar: calendar,
            budget: budgetPolicy
        )
        guard !plans.isEmpty else { return }

        let snapshot = makeSnapshot(todos: todos, diary: diary, settings: settings, now: now)

        for plan in plans {
            let slot = plan.slot
            let fireDate = plan.fireDate
            let request = ProactiveRequest(
                source: .threeSlotReminder,
                key: slot.notificationIdentifier(for: plan.dayKey),
                date: fireDate
            )
            // 统一闸门（唯一账本）：静默、全天 3 条（降频期 1 条）、同一天同 key 去重、
            // 同段冲突按优先级；in-app 消息与已排程通知都记在这一份账本里。
            let admission = ProactiveBus.shared.admit(request)
            guard admission.accepted else { continue }
            if !admission.evictedKeys.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: admission.evictedKeys)
                ProactiveBus.shared.evict(keys: admission.evictedKeys)
            }

            // 未来日期不能假装知道那天的步数/日记：用不含当天假数字的占位文案。
            let isFutureDay = !calendar.isDate(fireDate, inSameDayAs: now)
            guard let content = HabitReminderContentBuilder.content(
                for: slot,
                snapshot: snapshot,
                futureDay: isFutureDay
            ) else {
                continue
            }

            let mutable = UNMutableNotificationContent()
            mutable.title = content.title
            mutable.body = content.body
            mutable.sound = .default
            mutable.categoryIdentifier = slot.categoryIdentifier ?? ""

            var userInfo: [AnyHashable: Any] = [
                "habit.slot": slot.rawValue,
                "habit.dayKey": plan.dayKey
            ]
            if let draft = content.draft {
                userInfo["habit.draft"] = draft
            }
            mutable.userInfo = userInfo

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let notification = UNNotificationRequest(
                identifier: slot.notificationIdentifier(for: plan.dayKey),
                content: mutable,
                trigger: trigger
            )

            do {
                try await center.add(notification)
                HabitReminderStore.shared.recordScheduled(
                    slot: slot,
                    dayKey: plan.dayKey,
                    scheduledAt: fireDate
                )
                ProactiveBus.shared.recordScheduled(request)
            } catch {
                AppLog.error("三时段提醒排程失败：\(error.localizedDescription)")
            }
        }
    }

    private static func makeSnapshot(
        todos: TodoStore,
        diary: DiaryStore,
        settings: SettingsStore,
        now: Date
    ) -> HabitReminderSnapshot {
        let calendar = Calendar.current
        let completedToday = todos.completed.filter { item in
            guard let at = item.completedAt else { return false }
            return calendar.isDate(at, inSameDayAs: now)
        }.count

        // 只取自定义定时任务做早安摘要，避免把三时段提醒自己当成「下一件」。
        let nextTask = ProactiveMessages.items(
            settings: settings,
            tasks: ScheduledTaskStore.shared.tasks,
            now: now
        ).first { $0.kind == .task }?.title

        let topModule = AppUsageTracker.shared.entries.first
        let player = AudioPlayerService.shared
        let music = player.source == .none ? nil : player.title

        return HabitReminderSnapshot(
            overdueCount: todos.active.filter(\.isOverdue).count,
            dueTodayCount: todos.todayItems.count,
            activeTodoCount: todos.active.count,
            firstTodayTodoTitle: todos.todayItems.first?.title,
            nextProactiveTitle: nextTask,
            steps: ActivityMonitorService.shared.snapshot.steps,
            completedToday: completedToday,
            musicTitle: music,
            topModuleName: topModule?.name,
            topModuleMinutes: topModule?.minutes,
            hasDiaryToday: diary.entries.contains { calendar.isDate($0.date, inSameDayAs: now) },
            conversationLine: todayConversationLine(now: now, calendar: calendar)
        )
    }

    private static func todayConversationLine(now: Date, calendar: Calendar) -> String? {
        let store = ConversationStore.shared
        guard let id = store.currentID else { return nil }
        let text = store.messages(for: id)
            .last { $0.role == .user && calendar.isDate($0.date, inSameDayAs: now) }?
            .text
        guard let text else { return nil }
        let line = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        return ChineseTypography.truncate(line, limit: 40)
    }

    private static func authorizationStatus(_ center: UNUserNotificationCenter) async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private static func pendingIdentifiers(_ center: UNUserNotificationCenter) async -> [String] {
        let requests: [UNNotificationRequest] = await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { continuation.resume(returning: $0) }
        }
        return requests.map(\.identifier)
    }
}

// MARK: - 通知点击 / 内联动作

/// 从 `UNNotificationResponse` 里提取出的值类型，方便跨 actor 传递和测试。
struct HabitReminderResponse: Sendable {
    var identifier: String
    var actionIdentifier: String
    var dayKey: String?
    var draft: String?
}

@MainActor
enum HabitReminderHandling {
    static func handle(_ response: HabitReminderResponse) {
        guard let slot = HabitReminderSlot(notificationIdentifier: response.identifier) else { return }

        let dayKey = response.dayKey
        let draft = response.draft
        let now = Date()

        // 从通知进入也算「点开过」，不再累计无视。
        HabitReminderStore.shared.markOpened(slot: slot, dayKey: dayKey, at: now)
        // 统一账本同步记一次「有回应」，重置连续无视。
        ProactiveBus.shared.recordOpened(at: now)

        let router = AppRouter.shared
        // 从通知进来先收掉常驻 Ask 层，保证深链落到的页面/弹层看得见。
        router.closeAsk()
        switch slot {
        case .morning:
            router.tab = .home

        case .midday:
            switch response.actionIdentifier {
            case HabitReminderAction.middayTired:
                recordMidday("累", at: now)
            case HabitReminderAction.middayOK:
                recordMidday("还行", at: now)
            case HabitReminderAction.middayEnergetic:
                recordMidday("有精神", at: now)
            default:
                // 点通知本体：打开「今天」的轻记录。
                router.tab = .home
                router.pendingLightRecordOpen = true
            }

        case .night:
            switch response.actionIdentifier {
            case HabitReminderAction.nightArchive:
                if let draft { archiveNightDraft(draft, at: now) }
                router.tab = .home
            case HabitReminderAction.nightEdit:
                router.tab = .home
                router.pendingDiaryDraft = draft
            default:
                router.tab = .home
                router.pendingDiaryDraft = draft
            }
        }
    }

    private static func recordMidday(_ label: String, at date: Date) {
        var entry = DiaryEntry()
        entry.text = "午间状态：\(label)"
        entry.date = date
        DiaryStore.shared.add(entry)
        ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: "记下午间状态 · \(label)",
            payload: .removeDiary(entry.id)
        )
    }

    private static func archiveNightDraft(_ draft: String, at date: Date) {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var entry = DiaryEntry()
        entry.text = trimmed
        entry.date = date
        DiaryStore.shared.add(entry)
        ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: "把今日微日记收进足迹",
            payload: .removeDiary(entry.id)
        )
    }
}
