import Foundation
import Observation

/// GameMate 内的精确使用统计：只按 App 内模块计时，按日落盘 usage_activity.json。
/// 旧版文件里如果还有「外部 App / 快捷指令」字段，Codable 仍能无损解码，只是不再写入、也不再展示。
@MainActor
@Observable
final class AppUsageTracker {
    static let shared = AppUsageTracker()

    private(set) var today: UsageDay
    /// 当前正在计时的模块
    private(set) var activeModule: UsageModule?

    private var moduleStartedAt: Date?
    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    /// 仅 -seedFootprintDemo 截图流程：固定演示读数，不被启动时的真实交互覆盖。
    private var screenshotDemoActive = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("usage_activity.json")
        today = Self.loadDay(at: fileURL) ?? .empty(dayKey: Self.dayKey(for: Date()))
        rollIfNeeded()
    }

    /// 仅 -seedFootprintDemo 截图使用：每次启动都重置为确定的演示使用分布与交互时间。
    /// 放在 RootView.task 最前面调用，之后启动期的 usage.enter / markInteraction 不会覆盖演示值。
    func applyScreenshotDemoIfNeeded() {
        guard ScreenshotMode.seedFootprintDemo else { return }
        let now = Date()
        rollIfNeeded(at: now)
        screenshotDemoActive = true
        today.modules = [
            UsageModule.today.rawValue: TimeInterval(47 * 60),
            UsageModule.ask.rawValue: TimeInterval(22 * 60),
            UsageModule.discover.rawValue: TimeInterval(16 * 60),
            UsageModule.footprint.rawValue: TimeInterval(9 * 60)
        ]
        // 交互都在过去 8 小时内，最近一次在 23 分钟前（启动 10 秒后截图仍为 23 分钟），
        // 保证「放下手机」非 0，且相邻交互最大间隔 55 分钟可读。
        let minutesAgo = [480, 452, 410, 365, 320, 270, 220, 165, 120, 95, 70, 48, 23]
        today.interactions = minutesAgo.map { now.addingTimeInterval(-Double($0) * 60) }
        save()
    }

    // MARK: - 模块计时

    /// 进入某个模块：先把上一个模块的时间结算掉
    func enter(_ module: UsageModule, at date: Date = Date()) {
        guard !screenshotDemoActive else { return }
        rollIfNeeded(at: date)
        if activeModule == module { return }
        finishActiveModule(at: date)
        activeModule = module
        moduleStartedAt = date
        markInteraction(at: date)
    }

    /// 离开当前模块（比如切到后台）
    func leave(at date: Date = Date()) {
        guard !screenshotDemoActive else { return }
        finishActiveModule(at: date)
        activeModule = nil
        markInteraction(at: date)
    }

    /// 点按、切页、发消息这类交互：只用来推算「已放下手机」与专注时长
    func markInteraction(at date: Date = Date()) {
        guard !screenshotDemoActive else { return }
        rollIfNeeded(at: date)
        today.interactions.append(date)
        if today.interactions.count > 1200 {
            today.interactions.removeFirst(today.interactions.count - 1200)
        }
        scheduleSave()
    }

    private func finishActiveModule(at date: Date) {
        guard let started = moduleStartedAt else { return }
        let delta = max(0, min(date.timeIntervalSince(started), 4 * 3600))
        if let module = activeModule {
            today.modules[module.rawValue] = (today.modules[module.rawValue] ?? 0) + delta
        }
        moduleStartedAt = date
        scheduleSave()
    }

    // MARK: - 读数

    /// 今日使用分布：只统计 GameMate 内部模块，按秒数降序
    var entries: [UsageEntry] {
        var result: [UsageEntry] = []
        for (name, seconds) in today.modules where seconds >= 1 {
            result.append(UsageEntry(name: name, seconds: seconds))
        }
        // 正在计时的模块也实时计入
        if let module = activeModule, let started = moduleStartedAt {
            let live = Date().timeIntervalSince(started)
            if let index = result.firstIndex(where: { $0.name == module.rawValue }) {
                result[index].seconds += live
            } else {
                result.append(UsageEntry(name: module.rawValue, seconds: live))
            }
        }
        return result.sorted { $0.seconds > $1.seconds }
    }

    var totalSeconds: TimeInterval {
        entries.reduce(0) { $0 + $1.seconds }
    }

    /// 最后一次交互时间（跨天时取今天最后一条）
    var lastInteractionAt: Date? {
        today.interactions.last
    }

    /// 今日最长「没碰手机」的空档：相邻两次交互之间的最大间隔
    var longestFocusSeconds: TimeInterval {
        let sorted = today.interactions.sorted()
        guard sorted.count >= 2 else { return 0 }
        var longest: TimeInterval = 0
        for index in 1..<sorted.count {
            let gap = sorted[index].timeIntervalSince(sorted[index - 1])
            // 超过 6 小时的多半是睡觉，不计入专注
            if gap < 6 * 3600 { longest = max(longest, gap) }
        }
        return longest
    }

    /// 当前已经多久没交互（用于「已放下手机」）
    var awayFromPhoneSeconds: TimeInterval {
        awayFromPhoneSeconds(at: Date())
    }

    /// 指定时刻距最后一次交互的时长：夹在 0…12 小时，给界面时钟刷新用
    func awayFromPhoneSeconds(at date: Date) -> TimeInterval {
        Self.awaySeconds(since: lastInteractionAt, at: date)
    }

    /// 纯函数：距最后一次交互的「放下手机」时长，夹在 0…12 小时
    nonisolated static func awaySeconds(since lastInteraction: Date?, at date: Date) -> TimeInterval {
        guard let lastInteraction else { return 0 }
        return max(0, min(date.timeIntervalSince(lastInteraction), 12 * 3600))
    }

    /// 给 AI 用的一行摘要
    func promptSummary() -> String {
        let top = entries.prefix(3)
        guard !top.isEmpty else { return "使用分布：今天还没有记录" }
        let parts = top.map { "\($0.name) \($0.minutes) 分钟" }
        return "今天在 GameMate 里： " + parts.joined(separator: "，")
    }

    // MARK: - 落盘

    private func rollIfNeeded(at date: Date = Date()) {
        let key = Self.dayKey(for: date)
        guard today.dayKey != key else { return }
        finishActiveModule(at: date)
        today = .empty(dayKey: key)
        activeModule = nil
        moduleStartedAt = nil
        save()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(today)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("使用统计保存失败：\(error.localizedDescription)")
        }
    }

    private static func loadDay(at url: URL) -> UsageDay? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UsageDay.self, from: data)
    }

    static func dayKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}