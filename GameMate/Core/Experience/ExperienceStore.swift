import Foundation
import Observation

enum ReplacementDecision: Equatable {
    case allowed
    case refused
}

/// 本地生活记录：只读写 `Application Support/alive_experience.json`。
/// 保留旧文件字段的容错解码；答案卡 / 仪式 / 第一次 / 怪事册 / 每日玩等旧链路已下线。
@MainActor
@Observable
final class ExperienceStore {
    static let shared = ExperienceStore()

    private(set) var data: ExperienceData
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL? = nil) {
        let url: URL
        if let fileURL {
            url = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            url = base.appendingPathComponent("alive_experience.json")
        }
        self.fileURL = url

        if let loaded = Self.load(from: url) {
            data = loaded
        } else {
            data = ExperienceData()
            data.firstLaunchAt = Date()
            Self.preserveCorruptFileIfNeeded(at: url)
        }
    }

    // MARK: - 采集

    func capture(_ snapshot: LifeSnapshot, now: Date = Date()) {
        let key = ExperienceCalendar.dayKey(now)
        var day = data.days[key] ?? LifeDay(dayKey: key)

        // 跨天保护：只认今天的交互
        let todaysInteractions = snapshot.interactions.filter {
            ExperienceCalendar.dayKey($0) == key
        }

        day.steps = max(day.steps, snapshot.steps)
        day.focusSeconds = max(day.focusSeconds, snapshot.focusSeconds)
        day.workoutSeconds = max(day.workoutSeconds, snapshot.workoutSeconds)
        let opens = snapshot.interactions.isEmpty
            ? max(0, snapshot.opens)
            : FootprintStoryEngine.sessionCount(todaysInteractions)
        day.opens = max(day.opens, opens)
        day.completedTodos = max(day.completedTodos, snapshot.completedTodos)
        day.diaryWritten = day.diaryWritten || snapshot.diaryTodayCount > 0

        if let firstOpen = snapshot.firstOpenAt,
           ExperienceCalendar.dayKey(firstOpen) == key {
            let minute = ExperienceCalendar.minutesOfDay(firstOpen)
            day.firstOpenMinutes = min(day.firstOpenMinutes ?? minute, minute)
        } else {
            let minute = ExperienceCalendar.minutesOfDay(now)
            day.firstOpenMinutes = min(day.firstOpenMinutes ?? minute, minute)
        }

        if let last = todaysInteractions.last {
            day.lastInteractionAt = max(day.lastInteractionAt ?? last, last)
        }

        data.days[key] = day
        pruneDays(now: now)
        save()
    }

    /// 日记 / 待办派生：只更新每天的摘要标记；旧字段保持可解码。
    func refreshDerived(
        diary: [DiaryEntry],
        todos: [TodoItem],
        chats: [ChatEvidence],
        now: Date = Date()
    ) {
        for entry in diary {
            let key = ExperienceCalendar.dayKey(entry.date)
            var day = data.days[key] ?? LifeDay(dayKey: key)
            day.diaryWritten = true
            data.days[key] = day
        }

        let earliest = (diary.map(\.date) + todos.map(\.createdAt)).min()
        if let earliest, earliest < data.firstLaunchAt {
            data.firstLaunchAt = earliest
        }
        save()
    }

    /// 仅 -seedFootprintDemo 截图使用：给当前这一周填一组稳定的演示日数据。
    func seedScreenshotDemoIfNeeded() {
        guard ScreenshotMode.seedFootprintDemo else { return }
        let cal = Calendar.current
        let todayKey = ExperienceCalendar.dayKey(Date())
        if data.days.values.contains(where: { $0.dayKey != todayKey && $0.completedTodos > 0 }) { return }
        var weekCalendar = cal
        weekCalendar.firstWeekday = 2
        weekCalendar.minimumDaysInFirstWeek = 4
        guard let interval = weekCalendar.dateInterval(of: .weekOfYear, for: Date()) else { return }
        let steps = [4_200, 6_300, 6_482, 8_600, 7_100, 9_300, 3_600]
        let focus = [42, 55, 52, 66, 48, 72, 30]
        let workout = [22, 36, 38, 45, 30, 52, 15]
        for offset in 0..<7 {
            guard let date = weekCalendar.date(byAdding: .day, value: offset, to: interval.start) else { continue }
            let key = ExperienceCalendar.dayKey(date, timeZone: weekCalendar.timeZone)
            var day = data.days[key] ?? LifeDay(dayKey: key)
            day.steps = steps[offset]
            day.focusSeconds = TimeInterval(focus[offset] * 60)
            day.workoutSeconds = TimeInterval(workout[offset] * 60)
            day.opens = 4 + offset
            day.diaryWritten = offset % 2 == 0
            day.completedTodos = max(day.completedTodos, offset)
            if day.firstOpenMinutes == nil { day.firstOpenMinutes = 7 * 60 + offset * 5 }
            if day.lastInteractionAt == nil {
                day.lastInteractionAt = weekCalendar.date(bySettingHour: 22, minute: 20 + offset, second: 0, of: date)
            }
            data.days[key] = day
        }
        save()
    }

    // MARK: - 派生读数

    var allDays: [LifeDay] {
        data.days.values.sorted { $0.dayKey < $1.dayKey }
    }

    func day(for date: Date) -> LifeDay? {
        data.days[ExperienceCalendar.dayKey(date)]
    }

    func todayDay(now: Date = Date()) -> LifeDay {
        let key = ExperienceCalendar.dayKey(now)
        return data.days[key] ?? LifeDay(dayKey: key)
    }

    func daysKnown(now: Date = Date()) -> Int {
        let start = Calendar.current.startOfDay(for: data.firstLaunchAt)
        let today = Calendar.current.startOfDay(for: now)
        let days = Calendar.current.dateComponents([.day], from: start, to: today).day ?? 0
        return max(1, days + 1)
    }

    func markBackground(now: Date = Date()) {
        data.lastBackgroundAt = now
        data.lastActiveAt = now
        save()
    }

    func markActive(now: Date = Date()) {
        data.lastActiveAt = now
        save()
    }

    /// 旧字段兼容：不再有晚间收束
    func isTodayClosed(now: Date = Date()) -> Bool {
        false
    }

    // MARK: - 探索换一批：每天最多主动换 3 次

    func registerReplacement(now: Date = Date()) -> ReplacementDecision {
        let today = ExperienceCalendar.dayKey(now)
        if data.refreshRefusedDay == today { return .refused }
        if data.refreshTapDay != today {
            data.refreshTapDay = today
            data.refreshTapCount = 0
        }
        data.refreshTapCount += 1
        if data.refreshTapCount >= 3 {
            data.refreshRefusedDay = today
            save()
            return .refused
        }
        save()
        return .allowed
    }

    func replacementRefused(now: Date = Date()) -> Bool {
        data.refreshRefusedDay == ExperienceCalendar.dayKey(now)
    }

    // MARK: - 下拉求真

    func nextRefreshTruth(now: Date = Date()) -> String {
        let context = refreshTruthContext(now: now)
        data.refreshTruthIndex = RefreshTruths.nextIndex(
            after: data.refreshTruthIndex,
            context: context
        )
        save()
        return RefreshTruths.line(at: data.refreshTruthIndex, context: context)
    }

    private func refreshTruthContext(now: Date) -> RefreshTruthContext {
        let calendar = Calendar.current
        let todayKey = ExperienceCalendar.dayKey(now)
        let weekStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let recentDays = data.days.values
            .filter { day in
                guard day.dayKey <= todayKey,
                      let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else {
                    return false
                }
                return date >= weekStart
            }
            .sorted { $0.dayKey < $1.dayKey }

        return RefreshTruthContext(
            now: now,
            calendar: calendar,
            recentDays: recentDays,
            today: data.days[todayKey],
            knownDays: daysKnown(now: now),
            diaryCount: DiaryStore.shared.entries.count,
            openLoopCount: OpenLoopStore.shared.openCount(),
            pendingTodoCount: TodoStore.shared.active.count
        )
    }

    // MARK: - 落盘

    private func pruneDays(now: Date) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -180, to: now) ?? now
        data.days = data.days.filter { entry in
            guard let date = ExperienceCalendar.date(fromDayKey: entry.key) else { return false }
            return date >= cutoff
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .deferredToDate
            let raw = try encoder.encode(data)
            try raw.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("活人感状态保存失败：\(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> ExperienceData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ExperienceData.self, from: raw)
    }

    private static func preserveCorruptFileIfNeeded(at url: URL) {
        guard let raw = try? Data(contentsOf: url), !raw.isEmpty else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = url.deletingLastPathComponent()
            .appendingPathComponent("alive_experience.corrupt-\(stamp).json")
        try? raw.write(to: copy)
        AppLog.error("活人感状态读取失败，已忽略旧文件并另存备份")
    }
}
