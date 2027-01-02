import XCTest
@testable import GameMate

/// 实时语音环形声波：频谱特征（音量 / 声调 / 频带）与 64 根柱的映射。
final class AudioSpectrumTests: XCTestCase {
    private func sine(_ hz: Double, sampleRate: Double = 16_000, amplitude: Double = 0.4, seconds: Double = 0.064) -> [Float] {
        let count = Int(sampleRate * seconds)
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            Float(sin(2 * Double.pi * hz * Double(index) / sampleRate) * amplitude)
        }
    }

    /// 空帧与纯静音必须完全安全：不产生 NaN / 越界频带
    func testSilenceIsSafe() {
        let empty = AudioSpectrum.analyze(samples: [], sampleRate: 16_000)
        XCTAssertEqual(empty.level, 0)
        XCTAssertEqual(empty.pitch, 0.5)
        XCTAssertEqual(empty.bands.count, AudioSpectrum.bandCount)
        XCTAssertTrue(empty.bands.allSatisfy { $0 == 0 })

        let zeros = AudioSpectrum.analyze(samples: [Float](repeating: 0, count: 512), sampleRate: 16_000)
        XCTAssertEqual(zeros.level, 0, accuracy: 0.000_1)
        XCTAssertEqual(zeros.pitch, 0.5, accuracy: 0.000_1)
        XCTAssertEqual(zeros.bands.count, AudioSpectrum.bandCount)
        XCTAssertTrue(zeros.bands.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    /// 非法的采样率 / 非有限采样值都要降级为静音，而不是崩
    func testInvalidInputFallsBackToSilent() {
        let badRate = AudioSpectrum.analyze(samples: sine(440), sampleRate: 0)
        XCTAssertEqual(badRate.level, 0)
        XCTAssertEqual(badRate.bands.count, AudioSpectrum.bandCount)

        let badSample = AudioSpectrum.analyze(samples: [.nan, .infinity, 0], sampleRate: 16_000)
        XCTAssertEqual(badSample.level, 0)
    }

    /// 声调：低频靠近 0，高频靠近 1
    func testPitchTracksTone() {
        let low = AudioSpectrum.analyze(samples: sine(120), sampleRate: 16_000)
        let high = AudioSpectrum.analyze(samples: sine(1_500), sampleRate: 16_000)

        XCTAssertLessThan(low.pitch, 0.4)
        XCTAssertGreaterThan(high.pitch, 0.8)
        XCTAssertGreaterThan(low.level, 0.05)
        XCTAssertGreaterThan(high.level, 0.05)
    }

    /// 频带能量：1kHz 正弦的峰值应落在 800Hz / 1150Hz 两个中心频带之一
    func testBandEnergyPeaksNearTone() {
        let frame = AudioSpectrum.analyze(samples: sine(1_000), sampleRate: 16_000)
        guard let peak = frame.bands.enumerated().max(by: { $0.element < $1.element })?.offset else {
            return XCTFail("没有频带数据")
        }
        XCTAssertTrue((6...7).contains(peak), "peak=\(peak) bands=\(frame.bands)")
        XCTAssertTrue(frame.bands.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    /// 平滑：上升快、回落慢
    func testSmoothAttackIsFasterThanRelease() {
        let rising = AudioSpectrum.smooth(previous: [0, 0], next: [1, 1])
        XCTAssertEqual(rising[0], 0.55, accuracy: 0.001)

        let falling = AudioSpectrum.smooth(previous: [1, 1], next: [0, 0])
        XCTAssertEqual(falling[0], 0.82, accuracy: 0.001)
    }

    /// 环形几何：64 根柱、空闲时不伸长、任何非法输入都不产生 NaN
    func testRingGeometryIsSafe() {
        XCTAssertEqual(RingWaveform.barCount, 64)
        XCTAssertEqual(RingWaveform.lengthRatio(bar: 0, level: 0, pitch: 0.5, bands: [], active: false), 0)
        XCTAssertEqual(RingWaveform.lengthRatio(bar: 7, level: 0.9, pitch: 0.5, bands: [1, 1, 1], active: false), 0)

        let bands = [Double](repeating: 0.8, count: AudioSpectrum.bandCount)
        for bar in -3...70 {
            let ratio = RingWaveform.lengthRatio(
                bar: bar,
                level: .nan,
                pitch: .infinity,
                bands: bands,
                active: true
            )
            XCTAssertTrue(ratio.isFinite)
            XCTAssertGreaterThanOrEqual(ratio, 0)
            XCTAssertLessThanOrEqual(ratio, 1)
        }
    }

    /// 频带能量越大，柱子越长
    func testLouderBandMakesLongerBar() {
        var quietBands = [Double](repeating: 0, count: AudioSpectrum.bandCount)
        var loudBands = quietBands
        loudBands[0] = 1
        quietBands[0] = 0

        let loud = RingWaveform.lengthRatio(bar: 0, level: 1, pitch: 0, bands: loudBands, active: true)
        let quiet = RingWaveform.lengthRatio(bar: 0, level: 1, pitch: 0, bands: quietBands, active: true)
        XCTAssertGreaterThan(loud, quiet)
    }

    /// 弧段插值 + 越界夹紧
    func testBandValueInterpolatesAndClamps() {
        XCTAssertEqual(RingWaveform.bandValue(at: 0, bands: [0.2, 0.8]), 0.2, accuracy: 0.000_1)
        XCTAssertEqual(RingWaveform.bandValue(at: 1, bands: [0.2, 0.8]), 0.8, accuracy: 0.000_1)
        XCTAssertEqual(RingWaveform.bandValue(at: 0.5, bands: [0, 1]), 0.5, accuracy: 0.000_1)
        XCTAssertEqual(RingWaveform.bandValue(at: .nan, bands: [0, 1]), 0, accuracy: 0.000_1)
        XCTAssertEqual(RingWaveform.bandValue(at: 0.5, bands: []), 0, accuracy: 0.000_1)
        XCTAssertEqual(RingWaveform.bandValue(at: 2, bands: [0, 1]), 1, accuracy: 0.000_1)
    }
}
