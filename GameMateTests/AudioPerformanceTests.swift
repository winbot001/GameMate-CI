import XCTest
@testable import GameMate

/// 真机发热治理：频谱节流 / 步长降采样 / 预计算系数表 / 窗口上限。
final class AudioPerformanceTests: XCTestCase {
    private func sine(_ hz: Double, sampleRate: Double = 48_000, amplitude: Double = 0.4, seconds: Double = 0.064) -> [Float] {
        let count = Int(sampleRate * seconds)
        return (0..<count).map { index in
            Float(sin(2 * Double.pi * hz * Double(index) / sampleRate) * amplitude)
        }
    }

    func testDownsampleCapsWindowAt256() {
        XCTAssertEqual(AudioSpectrum.analysisWindow, 256)
        XCTAssertEqual(AudioSpectrum.stride(count: 1024), 4)
        XCTAssertEqual(AudioSpectrum.stride(count: 4096), 16)
        XCTAssertEqual(AudioSpectrum.stride(count: 200), 1)

        let samples = sine(440)
        let down = AudioSpectrum.downsample(samples)
        XCTAssertLessThanOrEqual(down.count, AudioSpectrum.analysisWindow + 1)
        XCTAssertGreaterThan(down.count, 200)
        XCTAssertEqual(down.first, samples.first)
        // 降采样后仍保持正弦形状（首尾过零趋势一致）
        XCTAssertGreaterThan(down.filter { $0 > 0 }.count, 80)
    }

    func testCoefficientTablePrecomputedForCommonRates() {
        for rate in [4_000, 12_000, 16_000, 48_000] {
            let table = AudioSpectrum.coefficients(sampleRate: Double(rate))
            XCTAssertEqual(table.count, AudioSpectrum.bandCount)
            for (band, coefficient) in table.enumerated() {
                let expected = 2 * cos(2 * Double.pi * AudioSpectrum.bandFrequencies[band] / Double(rate))
                XCTAssertEqual(coefficient, expected, accuracy: 0.000_001)
            }
        }
        // 非常见采样率也必须给出有限值，绝不 NaN
        let odd = AudioSpectrum.coefficients(sampleRate: 37_777)
        XCTAssertEqual(odd.count, AudioSpectrum.bandCount)
        XCTAssertTrue(odd.allSatisfy(\.isFinite))
    }

    func testThrottleGateAllowsAtMost15Hz() {
        let gate = SpectrumThrottleGate()
        XCTAssertTrue(gate.allow(at: 100.000))
        XCTAssertFalse(gate.allow(at: 100.010))
        XCTAssertFalse(gate.allow(at: 100.060))
        XCTAssertTrue(gate.allow(at: 100.067))
        gate.reset()
        XCTAssertTrue(gate.allow(at: 100.070))
    }

    func testAnalysisOfLargeBufferStillValid() {
        // 48k / 1024 帧：降采样到 256 点、12 路频带依然有限且在 0…1
        let frame = AudioSpectrum.analyze(samples: sine(1_000), sampleRate: 48_000)
        XCTAssertTrue(frame.level.isFinite)
        XCTAssertTrue(frame.db.isFinite)
        XCTAssertTrue(frame.pitch.isFinite)
        XCTAssertEqual(frame.bands.count, AudioSpectrum.bandCount)
        XCTAssertTrue(frame.bands.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    func testSilentAnalysisSkipsWhenIdleSettledLogic() {
        // 静音帧的 level / bands 都归零，供波形视图判定「已收敛」后暂停 TimelineView
        let silent = AudioSpectrum.analyze(samples: [Float](repeating: 0, count: 1024), sampleRate: 48_000)
        XCTAssertLessThan(silent.level, 0.02)
        XCTAssertTrue(silent.bands.allSatisfy { $0 < 0.02 })
    }
}