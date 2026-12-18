import Foundation
import CoreMotion
import Observation

/// 手机活动与运动状态：CoreMotion（CMMotionActivityManager + CMPedometer）原生读取，
/// 自签 IPA 也能用；权限未授 / 模拟器时优雅降级为空态 + 授权引导，绝不崩。
@MainActor
@Observable
final class ActivityMonitorService {
    static let shared = ActivityMonitorService()

    enum Authorization: Equatable {
        case unknown
        case denied
        case restricted
        case authorized
        case unavailable

        var title: String {
            switch self {
            case .unknown: return "未询问"
            case .denied: return "未授权"
            case .restricted: return "受限制"
            case .authorized: return "已授权"
            case .unavailable: return "设备不支持"
            }
        }
    }

    private(set) var authorization: Authorization = .unknown
    private(set) var available: Bool
    private(set) var currentKind: ActivityKind = .unknown
    private(set) var currentSince: Date?
    private(set) var snapshot: DailyActivitySnapshot
    private(set) var lastError: String?
    private(set) var isRefreshing = false

    private let pedometer = CMPedometer()
    private let activityManager = CMMotionActivityManager()
    private let fileURL: URL
    private var started = false
    private var isScreenshotDemo = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("activity_daily.json")
        available = CMMotionActivityManager.isActivityAvailable()
        let key = AppUsageTracker.dayKey(for: Date())
        snapshot = Self.loadSnapshot(at: fileURL, dayKey: key) ?? .empty(dayKey: key)
    }

    /// 仅 -seedFootprintDemo 截图使用：稳定的演示活动快照，不触碰传感器。
    func applyScreenshotDemoIfNeeded() {
        guard ScreenshotMode.seedFootprintDemo, snapshot.steps == 0 else { return }
        isScreenshotDemo = true
        available = true
        authorization = .authorized
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: Date())
        var demo = DailyActivitySnapshot(dayKey: AppUsageTracker.dayKey(for: Date()))
        demo.steps = 6_482
        demo.distanceMeters = 4_820
        demo.walkingSeconds = 34 * 60
        demo.runningSeconds = 4 * 60
        demo.cyclingSeconds = 0
        demo.stationarySeconds = 6 * 3600
        demo.longestFocusSeconds = 52 * 60
        let hourlySteps = [0, 0, 0, 0, 0, 0, 120, 260, 640, 480, 520, 390, 710, 460, 680, 520, 430, 420, 380, 220, 120, 60, 30, 20]
        demo.hourly = hourlySteps.enumerated().map { hour, steps in
            HourlyActivity(hour: hour, kind: steps > 0 ? .walking : .stationary, steps: steps)
        }
        demo.segments = [
            ActivitySegment(start: dayStart.addingTimeInterval(8 * 3600), end: dayStart.addingTimeInterval(8 * 3600 + 22 * 60), kind: .walking),
            ActivitySegment(start: dayStart.addingTimeInterval(18 * 3600), end: dayStart.addingTimeInterval(18 * 3600 + 12 * 60), kind: .running)
        ]
        demo.updatedAt = Date()
        snapshot = demo
    }

    // MARK: - 启动与授权

    func start() {
        guard !isScreenshotDemo, !ScreenshotMode.isScreenshotRun else { return }
        guard available else {
            authorization = .unavailable
            return
        }
        authorization = Self.map(CMMotionActivityManager.authorizationStatus())
        // 启动时不主动弹权限框：只有已授权才开采集，用户点「开启活动权限」再请求
        guard authorization == .authorized else { return }
        guard !started else { return }
        started = true
        beginPedometer()
        beginActivityUpdates()
        Task { await loadTodayHistory() }
    }

    /// 用户进入「足迹 › 状态」时调用：首次访问拉起系统授权框；
    /// 已授权则直接开采集并补今日历史，用户拒绝 / 受限则不重复弹窗。
    func requestAuthorization() {
        guard !isScreenshotDemo, !ScreenshotMode.isScreenshotRun else { return }
        guard available else {
            authorization = .unavailable
            return
        }
        authorization = Self.map(CMMotionActivityManager.authorizationStatus())
        switch authorization {
        case .authorized:
            start()
        case .unknown:
            // 主动触发一次活动更新，系统会弹 NSMotionUsageDescription 授权框；
            // 用户允许后由 applyLiveActivity 检测授权变化并接上计步与今日历史。
            beginActivityUpdates()
        case .denied, .restricted, .unavailable:
            break
        }
    }
    func stop() {
        // 没真正启动过就不碰 CoreMotion（未授权 / 截图流程 / 首帧 scenePhase 未 active 时
        // 调用 stopActivityUpdates 也会触达运动权限，不能白白弹系统框）
        guard started else { return }
        pedometer.stopUpdates()
        activityManager.stopActivityUpdates()
        started = false
    }

    // MARK: - 实时采集

    private func beginPedometer() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        let start = Calendar.current.startOfDay(for: Date())
        pedometer.startUpdates(from: start) { [weak self] data, _ in
            guard let data else { return }
            Task { @MainActor in
                self?.applyPedometer(steps: data.numberOfSteps.intValue, distance: data.distance?.doubleValue ?? 0)
            }
        }
    }

    private func beginActivityUpdates() {
        guard available else { return }
        // 重复 startActivityUpdates 会叠加回调（同一次采样触发多次状态切换），先停再开
        activityManager.stopActivityUpdates()
        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity else { return }
            Task { @MainActor in
                self?.applyLiveActivity(activity)
            }
        }
    }

    private func applyLiveActivity(_ activity: CMMotionActivity) {
        let previous = authorization
        authorization = Self.map(CMMotionActivityManager.authorizationStatus())
        // 首次授权回调：start() 在未授权时不会启动采集，这里补上计步并载入今日历史。
        if authorization == .authorized, (previous != .authorized || !started) {
            if !started {
                started = true
                beginPedometer()
            }
            if previous != .authorized {
                Task { await loadTodayHistory() }
            }
        }
        let like = CMMotionActivityLike(
            running: activity.running,
            cycling: activity.cycling,
            walking: activity.walking,
            automotive: activity.automotive,
            stationary: activity.stationary,
            confidence: Self.confidenceValue(activity.confidence)
        )
        let kind = ActivityKind(activity: like)
        if kind != currentKind || currentSince == nil {
            currentKind = kind
            currentSince = activity.startDate
        }
    }

    private func applyPedometer(steps: Int, distance: Double) {
        let key = AppUsageTracker.dayKey(for: Date())
        if snapshot.dayKey != key {
            snapshot = .empty(dayKey: key)
        }
        snapshot.steps = max(snapshot.steps, max(0, steps))
        if distance.isFinite, distance >= 0 {
            snapshot.distanceMeters = max(snapshot.distanceMeters, distance)
        }
        snapshot.updatedAt = Date()
        scheduleSave()
    }

    // MARK: - 今日历史

    func loadTodayHistory() async {
        guard !isScreenshotDemo else { return }
        guard available else { return }
        guard authorization == .authorized else { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let now = Date()
        let key = AppUsageTracker.dayKey(for: now)
        if snapshot.dayKey != key {
            snapshot = .empty(dayKey: key)
        }

        var hourlySteps: [Int: Int] = [:]
        if CMPedometer.isStepCountingAvailable() {
            if let data = await queryPedometer(from: start, to: now) {
                snapshot.steps = max(snapshot.steps, max(0, data.numberOfSteps.intValue))
                if let distance = data.distance?.doubleValue, distance.isFinite {
                    snapshot.distanceMeters = max(snapshot.distanceMeters, distance)
                }
            }
            hourlySteps = await queryHourlySteps(dayStart: start, now: now, calendar: calendar)
        }

        if let activities = await queryActivities(from: start, to: now) {
            let segments = Self.segments(from: Self.samples(from: activities), until: now)
            if !segments.isEmpty {
                snapshot.segments = segments
                snapshot.hourly = Self.hourly(from: segments, day: start, calendar: calendar)
                let totals = Self.totals(from: segments)
                snapshot.walkingSeconds = totals.walking
                snapshot.runningSeconds = totals.running
                snapshot.cyclingSeconds = totals.cycling
                snapshot.automotiveSeconds = totals.automotive
                snapshot.stationarySeconds = totals.stationary
            }
        }

        // 按小时步数：优先挂在已有小时主状态上；拿不到活动分段时也照常出柱状图
        if !hourlySteps.isEmpty {
            if snapshot.hourly.isEmpty {
                snapshot.hourly = Self.hourlyFromSteps(hourlySteps, day: start, calendar: calendar, now: now)
            } else {
                snapshot.hourly = Self.mergingStepCounts(hourlySteps, into: snapshot.hourly)
            }
        }

        authorization = Self.map(CMMotionActivityManager.authorizationStatus())
        snapshot.longestFocusSeconds = AppUsageTracker.shared.longestFocusSeconds
        snapshot.updatedAt = now
        scheduleSave()
    }

    private func queryPedometer(from: Date, to: Date) async -> CMPedometerData? {
        await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: from, to: to) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private func queryActivities(from: Date, to: Date) async -> [CMMotionActivity]? {
        await withCheckedContinuation { continuation in
            activityManager.queryActivityStarting(from: from, to: to, to: .main) { activities, error in
                if error != nil {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: activities)
                }
            }
        }
    }

    /// 逐小时查步数，给「你这一天」柱状图真实分布；单小时失败直接跳过，不影响总数。
    private func queryHourlySteps(dayStart: Date, now: Date, calendar: Calendar) async -> [Int: Int] {
        let currentHour = calendar.component(.hour, from: now)
        var result: [Int: Int] = [:]
        for hour in 0...currentHour {
            guard let hourStart = calendar.date(byAdding: .hour, value: hour, to: dayStart) else { continue }
            let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? now
            let upper = min(hourEnd, now)
            guard upper > hourStart else { continue }
            if let data = await queryPedometer(from: hourStart, to: upper) {
                let steps = max(0, data.numberOfSteps.intValue)
                if steps > 0 { result[hour] = steps }
            }
        }
        return result
    }

    // MARK: - 派生读数

    /// 「已放下手机」：最后一次交互到现在；运动中没有交互时同样算放下
    var awayFromPhoneSeconds: TimeInterval {
        AppUsageTracker.shared.awayFromPhoneSeconds
    }

    func awayFromPhoneSeconds(at date: Date) -> TimeInterval {
        AppUsageTracker.shared.awayFromPhoneSeconds(at: date)
    }

    var longestFocusSeconds: TimeInterval {
        max(snapshot.longestFocusSeconds, AppUsageTracker.shared.longestFocusSeconds)
    }

    var currentStateTitle: String {
        switch currentKind {
        case .unknown:
            return authorization == .authorized ? "等待识别" : "未开启活动权限"
        case .stationary:
            return awayFromPhoneSeconds > 300 ? "静止 · 已放下手机" : "静止"
        default:
            return currentKind.title
        }
    }

    var currentStateSymbol: String {
        currentKind.symbol
    }

    /// 今日活动快照，给 AI 与看板共用
    func promptSummary() -> String {
        var lines: [String] = []
        lines.append("今日步数：\(snapshot.steps) 步")
        lines.append("运动状态：\(currentStateTitle)")
        let workout = snapshot.workoutSeconds
        if workout > 0 {
            lines.append("今日运动：跑步 \(minutes(snapshot.runningSeconds)) 分钟、骑行 \(minutes(snapshot.cyclingSeconds)) 分钟")
        }
        lines.append("已放下手机：\(minutes(awayFromPhoneSeconds)) 分钟")
        lines.append("今日最长专注：\(minutes(longestFocusSeconds)) 分钟")
        lines.append(AppUsageTracker.shared.promptSummary())
        return lines.joined(separator: "\n")
    }

    func minutes(_ seconds: TimeInterval) -> Int {
        ActivityDashboardMath.minutes(seconds)
    }

    // MARK: - 纯函数（可单测）

    /// CoreMotion 采样 → 纯数据（方便单测）
    nonisolated static func samples(from activities: [CMMotionActivity]) -> [MotionSample] {
        activities.map { activity in
            MotionSample(
                start: activity.startDate,
                like: CMMotionActivityLike(
                    running: activity.running,
                    cycling: activity.cycling,
                    walking: activity.walking,
                    automotive: activity.automotive,
                    stationary: activity.stationary,
                    confidence: confidenceValue(activity.confidence)
                )
            )
        }
    }

    nonisolated static func segments(from samples: [MotionSample], until now: Date) -> [ActivitySegment] {
        let sorted = samples.sorted { $0.start < $1.start }
        var result: [ActivitySegment] = []
        for (index, sample) in sorted.enumerated() {
            let end = index + 1 < sorted.count ? min(sorted[index + 1].start, now) : now
            guard end > sample.start else { continue }
            let kind = ActivityKind(activity: sample.like)
            if let last = result.last, last.kind == kind, last.end >= sample.start.addingTimeInterval(-120) {
                result[result.count - 1].end = end
            } else {
                result.append(ActivitySegment(
                    start: sample.start,
                    end: end,
                    kind: kind,
                    confidence: sample.like.confidence
                ))
            }
        }
        // 限制段数，避免长时间使用后数组过大
        return Array(result.suffix(500))
    }

    nonisolated static func totals(from segments: [ActivitySegment]) -> (
        walking: TimeInterval,
        running: TimeInterval,
        cycling: TimeInterval,
        automotive: TimeInterval,
        stationary: TimeInterval
    ) {
        var walking: TimeInterval = 0
        var running: TimeInterval = 0
        var cycling: TimeInterval = 0
        var automotive: TimeInterval = 0
        var stationary: TimeInterval = 0
        for segment in segments {
            switch segment.kind {
            case .walking: walking += segment.duration
            case .running: running += segment.duration
            case .cycling: cycling += segment.duration
            case .automotive: automotive += segment.duration
            case .stationary: stationary += segment.duration
            case .unknown: break
            }
        }
        return (walking, running, cycling, automotive, stationary)
    }

    nonisolated static func hourly(from segments: [ActivitySegment], day: Date, calendar: Calendar) -> [HourlyActivity] {
        var result: [HourlyActivity] = []
        for hour in 0..<24 {
            guard let hourStart = calendar.date(byAdding: .hour, value: hour, to: day),
                  let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart) else { continue }
            guard hourStart <= Date() else { break }

            var weights: [ActivityKind: TimeInterval] = [:]
            for segment in segments {
                guard let clamped = segment.clamped(to: hourStart...hourEnd) else { continue }
                weights[clamped.kind, default: 0] += clamped.duration
            }
            let dominant = weights.max { $0.value < $1.value }?.key ?? .stationary
            result.append(HourlyActivity(hour: hour, kind: dominant))
        }
        return result
    }

    /// 只有按小时步数、没有活动分段时的柱状图小时桶
    nonisolated static func hourlyFromSteps(
        _ stepsByHour: [Int: Int],
        day: Date,
        calendar: Calendar,
        now: Date = Date()
    ) -> [HourlyActivity] {
        var result: [HourlyActivity] = []
        for hour in 0..<24 {
            guard let hourStart = calendar.date(byAdding: .hour, value: hour, to: day) else { continue }
            guard hourStart <= now else { break }
            result.append(HourlyActivity(
                hour: hour,
                kind: .unknown,
                steps: max(0, stepsByHour[hour] ?? 0)
            ))
        }
        return result
    }

    /// 把逐小时步数合并进已有小时主状态
    nonisolated static func mergingStepCounts(
        _ stepsByHour: [Int: Int],
        into hourly: [HourlyActivity]
    ) -> [HourlyActivity] {
        hourly.map { item in
            var next = item
            next.steps = max(0, stepsByHour[item.hour] ?? 0)
            return next
        }
    }

    /// 时间轴：把今天 08:00 到现在按 5 分钟归成四态（步行 / 运动 / 看手机 / 放下静置）
    nonisolated static func timelineBuckets(
        segments: [ActivitySegment],
        interactions: [Date],
        from start: Date,
        to now: Date,
        bucketSeconds: TimeInterval = 300
    ) -> [ActivityTimelineKind] {
        guard now > start else { return [] }
        let count = ActivityDashboardMath.timelineBucketCount(
            from: start,
            to: now,
            bucketSeconds: bucketSeconds
        )
        guard count > 0 else { return [] }
        var buckets = [ActivityTimelineKind?](repeating: nil, count: count)

        for segment in segments {
            guard let clamped = segment.clamped(to: start...now) else { continue }
            guard let span = bucketSpan(
                from: clamped.start,
                to: clamped.end,
                start: start,
                bucketSeconds: bucketSeconds,
                count: count
            ) else { continue }
            for index in span {
                if clamped.kind.isWorkout {
                    buckets[index] = .workout
                } else if clamped.kind == .walking, buckets[index] == nil {
                    buckets[index] = .walking
                }
            }
        }

        // 交互后约 10 分钟内算「看手机」
        for interaction in interactions {
            guard interaction >= start, interaction <= now else { continue }
            // 关键：尾巴上不满一个桶的区间（比如「刚刚」这次交互）会算出 count，
            // 必须夹到 0…count-1，否则 lower...upper 变成 count...count-1 直接
            // Fatal error: Range requires lowerBound <= upperBound（进程级 SIGABRT）。
            guard let span = bucketSpan(
                from: interaction,
                to: interaction.addingTimeInterval(bucketSeconds),
                start: start,
                bucketSeconds: bucketSeconds,
                count: count
            ) else { continue }
            for index in span {
                buckets[index] = .phone
            }
        }

        return buckets.map { $0 ?? .rest }
    }

    /// 把一段时间夹进 `0…count-1` 的合法桶下标区间。
    ///
    /// 时间轴最后一个桶经常是不满 5 分钟的尾巴：`Int(时间差 / 桶宽)` 会算出 `count`，
    /// 直接拿去做 `lower...upper` 会触发 Swift 的范围前置条件崩溃
    /// （`Fatal error: Range requires lowerBound <= upperBound`，SIGABRT，无法 catch）。
    /// 所有分桶下标都必须经过这里，永不越界。
    nonisolated static func bucketSpan(
        from lowerDate: Date,
        to upperDate: Date,
        start: Date,
        bucketSeconds: TimeInterval,
        count: Int
    ) -> ClosedRange<Int>? {
        guard count > 0, bucketSeconds.isFinite, bucketSeconds > 0 else { return nil }
        let rawLower = bucketIndex(lowerDate, start: start, bucketSeconds: bucketSeconds)
        let rawUpper = bucketIndex(upperDate, start: start, bucketSeconds: bucketSeconds)
        let lower = min(count - 1, max(0, rawLower))
        let upper = min(count - 1, max(0, rawUpper))
        guard upper >= lower else { return nil }
        return lower...upper
    }

    /// 秒差 → 桶下标；NaN / ∞ / 超大连除都退化成 0，避免 `Int(Double)` 直接崩
    private nonisolated static func bucketIndex(_ date: Date, start: Date, bucketSeconds: TimeInterval) -> Int {
        let raw = date.timeIntervalSince(start) / bucketSeconds
        guard raw.isFinite else { return 0 }
        let clamped = min(Double(Int32.max), max(Double(Int32.min), raw))
        return Int(clamped.rounded(.down))
    }

    nonisolated static func map(_ status: CMAuthorizationStatus) -> Authorization {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .unknown
        @unknown default: return .unknown
        }
    }

    nonisolated static func confidenceValue(_ confidence: CMMotionActivityConfidence) -> Int {
        switch confidence {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        @unknown default: return 1
        }
    }

    // MARK: - 落盘

    private func scheduleSave() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        var all = Self.loadAll(at: fileURL)
        all.removeAll { $0.dayKey == snapshot.dayKey }
        all.append(snapshot)
        all = Array(all.suffix(14))
        do {
            let data = try JSONEncoder().encode(all)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            lastError = "活动数据保存失败"
            AppLog.error("活动数据保存失败：\(error.localizedDescription)")
        }
    }

    private static func loadSnapshot(at url: URL, dayKey: String) -> DailyActivitySnapshot? {
        loadAll(at: url).first { $0.dayKey == dayKey }
    }

    private static func loadAll(at url: URL) -> [DailyActivitySnapshot] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([DailyActivitySnapshot].self, from: data)) ?? []
    }
}