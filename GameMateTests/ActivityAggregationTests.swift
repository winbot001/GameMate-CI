import XCTest
import CoreMotion
@testable import GameMate

/// 活动聚合：运动类型映射、分段合并、时长汇总、按小时主状态、时间轴分桶。
final class ActivityAggregationTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_790_000_000)

    private func sample(_ offset: TimeInterval, _ like: CMMotionActivityLike) -> MotionSample {
        MotionSample(start: base.addingTimeInterval(offset), like: like)
    }

    /// CoreMotion 布尔组合 → 单一标签，优先级：跑步 > 骑行 > 步行 > 乘车 > 静止
    func testActivityKindPriority() {
        let running = ActivityKind(activity: CMMotionActivityLike(running: true, walking: true, confidence: 2))
        let cycling = ActivityKind(activity: CMMotionActivityLike(cycling: true, walking: true))
        let walking = ActivityKind(activity: CMMotionActivityLike(walking: true, automotive: true))
        let automotive = ActivityKind(activity: CMMotionActivityLike(automotive: true, stationary: true))
        let stationary = ActivityKind(activity: CMMotionActivityLike(stationary: true))
        let unknown = ActivityKind(activity: CMMotionActivityLike())

        XCTAssertEqual(running, .running)
        XCTAssertEqual(cycling, .cycling)
        XCTAssertEqual(walking, .walking)
        XCTAssertEqual(automotive, .automotive)
        XCTAssertEqual(stationary, .stationary)
        XCTAssertEqual(unknown, .unknown)
    }

    /// 连续同类型采样合并成一段；类型变化切新段
    func testSegmentsMergeSameKind() {
        let now = base.addingTimeInterval(600)
        let samples = [
            sample(0, CMMotionActivityLike(walking: true)),
            sample(120, CMMotionActivityLike(walking: true)),
            sample(300, CMMotionActivityLike(stationary: true))
        ]
        let segments = ActivityMonitorService.segments(from: samples, until: now)

        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].kind, .walking)
        XCTAssertEqual(segments[0].duration, 300, accuracy: 1)
        XCTAssertEqual(segments[1].kind, .stationary)
        XCTAssertEqual(segments[1].duration, 300, accuracy: 1)
    }

    /// 时长汇总只统计对应类型
    func testTotalsSplitByKind() {
        let segments = [
            ActivitySegment(start: base, end: base.addingTimeInterval(60), kind: .walking),
            ActivitySegment(start: base.addingTimeInterval(60), end: base.addingTimeInterval(180), kind: .running),
            ActivitySegment(start: base.addingTimeInterval(180), end: base.addingTimeInterval(240), kind: .cycling),
            ActivitySegment(start: base.addingTimeInterval(240), end: base.addingTimeInterval(600), kind: .stationary)
        ]
        let totals = ActivityMonitorService.totals(from: segments)

        XCTAssertEqual(totals.walking, 60, accuracy: 0.5)
        XCTAssertEqual(totals.running, 120, accuracy: 0.5)
        XCTAssertEqual(totals.cycling, 60, accuracy: 0.5)
        XCTAssertEqual(totals.stationary, 360, accuracy: 0.5)
        XCTAssertEqual(totals.automotive, 0, accuracy: 0.5)
    }

    /// 按小时取占比重最大的状态
    func testHourlyDominantKind() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let day = calendar.startOfDay(for: base)
        guard let hour9 = calendar.date(byAdding: .hour, value: 9, to: day) else {
            return XCTFail("构造小时失败")
        }
        let segments = [
            ActivitySegment(start: hour9, end: hour9.addingTimeInterval(600), kind: .walking),
            ActivitySegment(start: hour9.addingTimeInterval(600), end: hour9.addingTimeInterval(3600), kind: .stationary)
        ]
        let hourly = ActivityMonitorService.hourly(from: segments, day: day, calendar: calendar)
        let item = hourly.first { $0.hour == 9 }

        XCTAssertNotNil(item)
        XCTAssertEqual(item?.kind, .stationary)
    }

    /// 时间轴分桶：运动覆盖步行，交互覆盖成「看手机」
    func testTimelineBuckets() {
        let start = base
        let now = base.addingTimeInterval(300 * 4)
        let segments = [
            ActivitySegment(start: start, end: base.addingTimeInterval(300), kind: .walking),
            ActivitySegment(start: base.addingTimeInterval(300), end: base.addingTimeInterval(600), kind: .running)
        ]
        let interactions = [base.addingTimeInterval(900)]
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: segments,
            interactions: interactions,
            from: start,
            to: now,
            bucketSeconds: 300
        )

        XCTAssertEqual(buckets.count, 4)
        XCTAssertEqual(buckets[0], .walking)
        XCTAssertEqual(buckets[1], .workout)
        XCTAssertEqual(buckets[3], .phone)
    }

    // MARK: - 看板安全：除零 / NaN / 越界 / 空态

    /// total 为 0、NaN、∞、负数时进度比例一律为 0，绝不把 NaN 交给布局
    func testDashboardRatioGuardsDivideByZeroAndNaN() {
        XCTAssertEqual(ActivityDashboardMath.ratio(10, of: 0), 0)
        XCTAssertEqual(ActivityDashboardMath.ratio(10, of: -1), 0)
        XCTAssertEqual(ActivityDashboardMath.ratio(.nan, of: 100), 0)
        XCTAssertEqual(ActivityDashboardMath.ratio(.infinity, of: 100), 0)
        XCTAssertEqual(ActivityDashboardMath.ratio(100, of: .infinity), 0)
        XCTAssertEqual(ActivityDashboardMath.ratio(50, of: 100), 0.5, accuracy: 0.000_1)
        XCTAssertEqual(ActivityDashboardMath.ratio(200, of: 100), 1, accuracy: 0.000_1)
    }

    /// 进度条宽度永远不越界：0 也有 4pt 可见，NaN 宽度退化为最小值
    func testDashboardBarWidthIsAlwaysSafe() {
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: .nan, available: 200), 4, accuracy: 0.001)
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: 0, available: .nan), 0, accuracy: 0.001)
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: 1, available: 200), 200, accuracy: 0.001)
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: 0.5, available: 200), 100, accuracy: 0.001)
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: 2, available: 50), 50, accuracy: 0.001)
        XCTAssertEqual(ActivityDashboardMath.barWidth(ratio: 1, available: 2, minimum: 4), 2, accuracy: 0.001)
    }

    /// 秒 → 分钟：∞ / NaN / 负数都不触发 Int(∞) 崩溃
    func testDashboardMinutesGuardInvalidValues() {
        XCTAssertEqual(ActivityDashboardMath.minutes(.infinity), 0)
        XCTAssertEqual(ActivityDashboardMath.minutes(.nan), 0)
        XCTAssertEqual(ActivityDashboardMath.minutes(-90), 0)
        XCTAssertEqual(ActivityDashboardMath.minutes(90), 2)
        XCTAssertEqual(ActivityDashboardMath.minutes(0), 0)
    }

    /// 异常时间跨度分桶有上限；空区间返回空数组
    func testTimelineBucketCountIsCapped() {
        let now = base.addingTimeInterval(365 * 24 * 3600)
        XCTAssertEqual(
            ActivityDashboardMath.timelineBucketCount(from: base, to: now, bucketSeconds: 300),
            576
        )
        XCTAssertEqual(
            ActivityDashboardMath.timelineBucketCount(from: base, to: base, bucketSeconds: 300),
            0
        )
        XCTAssertEqual(
            ActivityDashboardMath.timelineBucketCount(from: base, to: now, bucketSeconds: 0),
            0
        )
        XCTAssertTrue(
            ActivityMonitorService.timelineBuckets(
                segments: [],
                interactions: [],
                from: base,
                to: base
            ).isEmpty
        )
    }

    /// 空历史 / 未授权时看板只显示降级空态：时间轴全灰、不越界
    func testEmptyTimelineIsAllRestAndBounded() {
        let now = base.addingTimeInterval(3600 * 3)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [],
            from: base,
            to: now
        )
        XCTAssertEqual(buckets.count, 36)
        XCTAssertTrue(buckets.allSatisfy { $0 == .rest })
    }

    /// 所有时间轴分桶都是合法枚举值，且不会出现 count 越界
    func testTimelineBucketsNeverIndexOutOfRange() {
        let start = base
        let now = base.addingTimeInterval(36)
        let segments = [
            ActivitySegment(start: start.addingTimeInterval(-600), end: start.addingTimeInterval(600), kind: .running),
            ActivitySegment(start: start.addingTimeInterval(35), end: now.addingTimeInterval(600), kind: .walking)
        ]
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: segments,
            interactions: [start.addingTimeInterval(-100), now.addingTimeInterval(100)],
            from: start,
            to: now,
            bucketSeconds: 300
        )
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0], .workout)
    }

    // MARK: - usage_activity.json 向后兼容（旧版含外部 App 快捷指令记录）

    /// 旧版文件里带 external / externalOpen 字段时，解码不崩也不丢新模块数据
    func testUsageDayDecodesLegacyExternalAppFile() throws {
        let json = """
        {
          "dayKey": "2025-01-02",
          "modules": {"今天": 120, "探索": 60},
          "external": {"微信": 600, "哔哩哔哩": 120},
          "externalOpen": {"抖音": 0},
          "interactions": [0, 60],
          "updatedAt": 0
        }
        """.data(using: .utf8)!
        let day = try JSONDecoder().decode(UsageDay.self, from: json)

        XCTAssertEqual(day.dayKey, "2025-01-02")
        XCTAssertEqual(day.modules["今天"], 120)
        XCTAssertEqual(day.external["微信"], 600)
        XCTAssertEqual(day.externalOpen.count, 1)
        XCTAssertNotNil(day.externalOpen["抖音"])
        XCTAssertEqual(day.interactions.count, 2)
    }

    /// 新文件不再写外部 App 字段，缺少这些键时必须能无损解码
    func testUsageDayDecodesWithoutLegacyFields() throws {
        let json = """
        {"dayKey": "2025-01-03", "modules": {"足迹": 30}, "interactions": [], "updatedAt": 0}
        """.data(using: .utf8)!
        let day = try JSONDecoder().decode(UsageDay.self, from: json)

        XCTAssertEqual(day.modules["足迹"], 30)
        XCTAssertTrue(day.external.isEmpty)
        XCTAssertTrue(day.externalOpen.isEmpty)
    }

    /// 旧文件解码后再次编码仍然稳定，不会因为字段迁移而崩
    func testUsageDayRoundTripsLegacyPayload() throws {
        let original = UsageDay(
            dayKey: "2025-01-04",
            modules: ["音乐": 45],
            external: ["微信": 300],
            externalOpen: [:],
            interactions: [Date(timeIntervalSince1970: 1_790_000_000)],
            updatedAt: Date(timeIntervalSince1970: 1_790_000_000)
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(UsageDay.self, from: data)

        XCTAssertEqual(decoded, original)
    }

    /// 使用分布只统计 GameMate 内模块，UsageEntry 不再带「外部」标记
    func testUsageEntryHasNoExternalMarker() {
        let entry = UsageEntry(name: "今天", seconds: 90)
        XCTAssertEqual(entry.name, "今天")
        XCTAssertEqual(entry.minutes, 2)
        XCTAssertEqual(UsageDay.empty(dayKey: "2025-01-05").external.count, 0)
    }
}