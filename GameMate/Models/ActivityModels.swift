import Foundation

// MARK: - 运动与手机活动
// 全部 Codable，按日落盘；新增字段一律给默认值，旧文件可无损解码。

enum ActivityKind: String, Codable, CaseIterable, Identifiable {
    case stationary
    case walking
    case running
    case cycling
    case automotive
    case unknown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stationary: return "静止"
        case .walking: return "步行中"
        case .running: return "跑步中"
        case .cycling: return "骑行中"
        case .automotive: return "乘车中"
        case .unknown: return "未知"
        }
    }

    var symbol: String {
        switch self {
        case .stationary: return "figure.stand"
        case .walking: return "figure.walk"
        case .running: return "figure.run"
        case .cycling: return "figure.outdoor.cycle"
        case .automotive: return "car.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    /// 时间轴四色：步行（蓝）/ 运动（绿）/ 看手机（琥珀）/ 放下静置（灰）
    var isWorkout: Bool {
        self == .running || self == .cycling
    }

    init(activity: CMMotionActivityLike) {
        if activity.running { self = .running }
        else if activity.cycling { self = .cycling }
        else if activity.walking { self = .walking }
        else if activity.automotive { self = .automotive }
        else if activity.stationary { self = .stationary }
        else { self = .unknown }
    }
}

/// 让 ActivityKind 的映射逻辑可单测：不直接依赖 CoreMotion 类型
struct CMMotionActivityLike: Hashable {
    var running: Bool = false
    var cycling: Bool = false
    var walking: Bool = false
    var automotive: Bool = false
    var stationary: Bool = false
    var confidence: Int = 1
}

/// 一条运动状态采样：把 CoreMotion 的 CMMotionActivity 拆成可单测的纯数据
struct MotionSample: Hashable {
    let start: Date
    let like: CMMotionActivityLike
}
struct ActivitySegment: Codable, Hashable, Identifiable {
    var id: String { "\(Int(start.timeIntervalSince1970))-\(kind.rawValue)" }
    var start: Date
    var end: Date
    var kind: ActivityKind
    var confidence: Int = 1

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    func clamped(to range: ClosedRange<Date>) -> ActivitySegment? {
        let lower = max(start, range.lowerBound)
        let upper = min(end, range.upperBound)
        guard upper > lower else { return nil }
        return ActivitySegment(start: lower, end: upper, kind: kind, confidence: confidence)
    }
}

/// 时间轴四态：步行 / 运动 / 看手机 / 放下静置
enum ActivityTimelineKind: String, Codable, CaseIterable {
    case walking
    case workout
    case phone
    case rest

    var title: String {
        switch self {
        case .walking: return "步行"
        case .workout: return "运动"
        case .phone: return "看手机"
        case .rest: return "放下静置"
        }
    }
}
struct HourlyActivity: Codable, Hashable, Identifiable {
    var id: Int { hour }
    var hour: Int
    var kind: ActivityKind
    var steps: Int = 0
}

struct DailyActivitySnapshot: Codable, Hashable {
    var dayKey: String
    var steps: Int = 0
    var distanceMeters: Double = 0
    var walkingSeconds: TimeInterval = 0
    var runningSeconds: TimeInterval = 0
    var cyclingSeconds: TimeInterval = 0
    var automotiveSeconds: TimeInterval = 0
    var stationarySeconds: TimeInterval = 0
    var segments: [ActivitySegment] = []
    var hourly: [HourlyActivity] = []
    var longestFocusSeconds: TimeInterval = 0
    var updatedAt: Date = Date()

    var workoutSeconds: TimeInterval { runningSeconds + cyclingSeconds }

    static func empty(dayKey: String) -> DailyActivitySnapshot {
        DailyActivitySnapshot(dayKey: dayKey)
    }
}

struct UsageDay: Codable, Hashable {
    var dayKey: String
    /// GameMate 内部模块 → 秒
    var modules: [String: TimeInterval] = [:]
    /// 旧版快捷指令同步的外部 App → 秒。仅用于解码旧文件，不再写入 / 展示。
    var external: [String: TimeInterval] = [:]
    /// 旧版正在计时的外部 App → 开始时间。仅用于解码旧文件。
    var externalOpen: [String: Date] = [:]
    /// 用户最后一次交互（用于推算「已放下手机」与专注时长）
    var interactions: [Date] = []
    var updatedAt: Date = Date()

    static func empty(dayKey: String) -> UsageDay {
        UsageDay(dayKey: dayKey)
    }

    private enum CodingKeys: String, CodingKey {
        case dayKey, modules, external, externalOpen, interactions, updatedAt
    }
}

extension UsageDay {
    /// 字段级兼容：缺 key、类型异常都退回默认值，旧版 / 新版 `usage_activity.json` 都能无损读。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = try container.decodeIfPresent(String.self, forKey: .dayKey) ?? ""
        modules = try container.decodeIfPresent([String: TimeInterval].self, forKey: .modules) ?? [:]
        external = try container.decodeIfPresent([String: TimeInterval].self, forKey: .external) ?? [:]
        externalOpen = try container.decodeIfPresent([String: Date].self, forKey: .externalOpen) ?? [:]
        interactions = try container.decodeIfPresent([Date].self, forKey: .interactions) ?? []
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

/// GameMate 内部可统计的模块
enum UsageModule: String, CaseIterable, Identifiable {
    case today = "今天"
    case discover = "探索"
    case ask = "鲸对话"
    case footprint = "足迹"
    case status = "活动状态"
    case stock = "自选行情"
    case music = "音乐"
    case settings = "设置"

    var id: String { rawValue }
}

struct UsageEntry: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var seconds: TimeInterval

    var minutes: Int { Int((seconds / 60).rounded()) }
}

/// 看板里的安全数学：除零、NaN、∞、负数一律降级成 0，
/// 绝不把非法尺寸交给 SwiftUI 的布局系统（真机 NaN 宽高会直接崩）。
enum ActivityDashboardMath {
    static func ratio(_ part: Double, of total: Double) -> Double {
        guard part.isFinite, total.isFinite, total > 0 else { return 0 }
        return min(1, max(0, part / total))
    }

    static func barWidth(ratio: Double, available: CGFloat, minimum: CGFloat = 4) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        let safe = ratio.isFinite ? min(1, max(0, ratio)) : 0
        let value = available * CGFloat(safe)
        return min(available, max(minimum, value))
    }

    /// 秒 → 分钟，负值 / 非有限值一律为 0，不会触发 Int(∞) 崩溃。
    /// 先夹到 1e15 秒（约三千万年）再转 Int：`Int(Double)` 超出可表示范围会直接 trap。
    static func minutes(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int(min(1e15, max(0, seconds) / 60).rounded())
    }

    /// 时间轴分桶数：限制上限，避免异常时间跨度一次性分配巨大数组。
    /// 先夹到 `cap` 再转 Int —— `Int(Double)` 超出可表示范围会直接 trap。
    static func timelineBucketCount(from start: Date, to now: Date, bucketSeconds: TimeInterval, cap: Int = 576) -> Int {
        guard bucketSeconds.isFinite, bucketSeconds > 0, now > start else { return 0 }
        let raw = now.timeIntervalSince(start) / bucketSeconds
        guard raw.isFinite, raw > 0 else { return 0 }
        return max(1, Int(min(Double(max(1, cap)), raw)))
    }
}