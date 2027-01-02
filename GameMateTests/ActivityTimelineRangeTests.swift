import XCTest
@testable import GameMate

/// 「足迹 › 状态」时间轴分桶的边界回归测试。
///
/// 复现的崩溃：交互时间落在「最后一个不满一个桶宽」的尾巴区间时，
/// `lower = Int(交互时间差 / 桶宽)` 会等于 `count`，而 `upper = min(count - 1, lower + 1)`
/// 被夹到 `count - 1`，于是 `for index in lower...upper` 变成 `count...count-1`，
/// Swift 的 `...` 直接触发前置条件失败：
///   Fatal error: Range requires lowerBound <= upperBound
/// 这是进程级 SIGABRT，SwiftUI 渲染这一帧就闪退，任何 catch 都拦不住。
///
/// 真机上的触发链路：App 启动 → AppRouter 从 UserDefaults 恢复上次页签「足迹」→
/// NotesView 默认段是「状态」→ RootView.task 调 usage.markInteraction() 把「现在」
/// 写进 interactions → ActivityDashboardView 重算时间轴 → 崩在上面这一行，
/// 于是表现为「装上就启动即闪退、怎么点都打不开」。
final class ActivityTimelineRangeTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_790_000_000)

    /// 交互就在「现在」：跨度 8 小时 37 秒 → count = 96，lower = 96（越界），旧实现必崩
    func testInteractionAtNowDoesNotCrash() {
        let start = base
        let now = base.addingTimeInterval(8 * 3600 + 37)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [now],
            from: start,
            to: now
        )

        XCTAssertEqual(buckets.count, 96)
        // 尾巴桶要夹到最后一个合法桶，且必须被标成「看手机」
        XCTAssertEqual(buckets.last, .phone)
    }

    /// 跨度正好是桶宽的整数倍：count = 12，lower 同样是 12（越界），旧实现必崩
    func testInteractionAtExactBucketBoundaryDoesNotCrash() {
        let start = base
        let now = base.addingTimeInterval(3600)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [now],
            from: start,
            to: now
        )

        XCTAssertEqual(buckets.count, 12)
        XCTAssertEqual(buckets[11], .phone)
    }

    /// 同一次渲染里「刚刚的交互」+ 一条更早的交互都要安全落桶
    func testRecentAndOlderInteractionsTogether() {
        let start = base
        let now = base.addingTimeInterval(3600 * 2 + 120)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [now, now.addingTimeInterval(-3600)],
            from: start,
            to: now
        )

        XCTAssertEqual(buckets.count, 24)
        XCTAssertEqual(buckets[12], .phone)
        XCTAssertEqual(buckets[13], .phone)
        XCTAssertEqual(buckets[23], .phone)
        XCTAssertEqual(buckets[0], .rest)
    }

    /// 交互时间晚于 now（时钟/时区抖动）必须被忽略，不能算出越界下标
    func testInteractionAfterNowIsIgnored() {
        let start = base
        let now = base.addingTimeInterval(600)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [now.addingTimeInterval(300)],
            from: start,
            to: now
        )

        XCTAssertEqual(buckets.count, 2)
        XCTAssertTrue(buckets.allSatisfy { $0 == .rest })
    }

    /// 只有 1 个桶（凌晨 0:00–8:00 的降级区间）时也不能越界
    func testSingleBucketRangeDoesNotCrash() {
        let start = base
        let now = base.addingTimeInterval(30)
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: [],
            interactions: [now],
            from: start,
            to: now
        )

        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0], .phone)
    }

    /// 极端时间跨度也不能让 `Int(Double)` 溢出 trap（异常缓存 / 时钟跳变时会出现）
    func testHugeSpanStillBounded() {
        let now = base.addingTimeInterval(1e18)
        XCTAssertEqual(
            ActivityDashboardMath.timelineBucketCount(from: base, to: now, bucketSeconds: 300),
            576
        )
        XCTAssertEqual(ActivityDashboardMath.minutes(1e300), 1_000_000_000_000_000)
        XCTAssertGreaterThan(ActivityDashboardMath.minutes(1e300), 0)
        XCTAssertEqual(ActivityDashboardMath.minutes(90), 2)
    }
}