import XCTest
@testable import GameMate

/// 实时对话环形声波：放大约 2 倍后的几何约束（340pt 舞台、峰值不裁切、严格落在 bounds 内）。
final class RingWaveformLayoutTests: XCTestCase {
    func testSize340MatchesDesignSpec() throws {
        let metrics = try XCTUnwrap(RingWaveform.metrics(side: 340))
        // 内圆留白半径约 95–108pt
        XCTAssertGreaterThanOrEqual(metrics.baseRadius, 95)
        XCTAssertLessThanOrEqual(metrics.baseRadius, 108)
        // 基础短刻度约 10–12pt
        XCTAssertGreaterThanOrEqual(metrics.minBar, 10)
        XCTAssertLessThanOrEqual(metrics.minBar, 12)
        // 峰值向外延伸约 48–56pt
        XCTAssertGreaterThanOrEqual(metrics.maxBar, 48)
        XCTAssertLessThanOrEqual(metrics.maxBar, 56)
        // 柱宽约 3–3.5pt
        XCTAssertGreaterThanOrEqual(metrics.barWidth, 3)
        XCTAssertLessThanOrEqual(metrics.barWidth, 3.5)
    }

    func testPeakNeverClipsForAnyStageSize() {
        for side in stride(from: 160.0, through: 400.0, by: 10) {
            guard let metrics = RingWaveform.metrics(side: CGFloat(side)) else {
                return XCTFail("side=\(side) 应该能算出几何")
            }
            // 满幅峰值时外端半径 + 至少 6pt 安全边距，仍要在边长一半以内
            XCTAssertLessThanOrEqual(
                metrics.maxOuterRadius + 6,
                CGFloat(side) / 2,
                "side=\(side) 峰值会裁出舞台"
            )
            XCTAssertLessThanOrEqual(RingWaveform.maxDiameter(side: CGFloat(side)), CGFloat(side) - 12)
            XCTAssertGreaterThan(metrics.maxBar, 0)
        }
    }

    func testTinyOrInvalidStageFallsBackSafely() {
        XCTAssertNil(RingWaveform.metrics(side: 80))
        XCTAssertNil(RingWaveform.metrics(side: .nan))
        XCTAssertEqual(RingWaveform.maxDiameter(side: 80), 0)
    }

    func testLargerStageScalesMetricsProportionally() throws {
        let small = try XCTUnwrap(RingWaveform.metrics(side: 200))
        let large = try XCTUnwrap(RingWaveform.metrics(side: 340))
        XCTAssertGreaterThan(large.baseRadius, small.baseRadius)
        XCTAssertGreaterThan(large.maxBar, small.maxBar)
        XCTAssertGreaterThan(large.minBar, small.minBar)
        XCTAssertGreaterThanOrEqual(large.barWidth, small.barWidth)
    }
}