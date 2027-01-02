import Foundation

/// 一帧轻量音频特征：RMS 电平 / dB / 过零率声调 / 多频带能量。
/// 只做「看得见」的近似，不追求音乐分析精度；全部值都夹在安全范围内。
struct AudioSpectrumFrame: Equatable {
    var level: Double
    var db: Double
    var pitch: Double
    var bands: [Double]

    static func silent(bandCount: Int = AudioSpectrum.bandCount) -> AudioSpectrumFrame {
        AudioSpectrumFrame(
            level: 0,
            db: -60,
            pitch: 0.5,
            bands: [Double](repeating: 0, count: bandCount)
        )
    }
}

/// 语音波形用的轻量频谱分析（纯函数，可在音频线程与单测里直接调用）。
///
/// - `level`：RMS 归一化音量
/// - `pitch`：过零率估算的主导声调，70–600Hz 映射到 0…1（低音沉稳、高音清亮）
/// - `bands`：12 路 Goertzel 频带能量（80Hz–4.8kHz），归一化到 0…1
enum AudioSpectrum {
    static let bandCount = 12

    /// 每次频谱分析最多取多少个采样点：步长降采样后计算量约为原来的 1/8。
    static let analysisWindow = 256

    /// 频谱刷新上限 ~15Hz；音频 tap 回调再密也只算这么多次，避免音频线程被三角函数吃满。
    static let minimumUpdateInterval: TimeInterval = 1.0 / 15.0

    /// 对数分布的 12 个中心频率，覆盖人声主要能量区
    static let bandFrequencies: [Double] = [
        80, 120, 180, 260, 380, 550, 800, 1150, 1650, 2400, 3400, 4800
    ]

    /// 常见（降采样后）采样率下的 `2 * cos(ω)` 系数表：
    /// Goertzel 每路每帧都要用，预计算成静态常量，音频线程不再反复算 cos。
    static let coefficientTables: [Int: [Double]] = {
        var tables: [Int: [Double]] = [:]
        // 4000/12000 是 16k/48k 输入按 256 点步长降采样后的实际采样率
        for rate in [4_000, 8_000, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000] {
            tables[rate] = bandFrequencies.map { frequency in
                2 * cos(2 * Double.pi * frequency / Double(rate))
            }
        }
        return tables
    }()

    /// 取对应采样率的系数表；非常见采样率退回现算一次（已经过 15Hz 节流，开销可忽略）
    static func coefficients(sampleRate: Double) -> [Double] {
        guard sampleRate.isFinite, sampleRate > 0 else {
            return [Double](repeating: 0, count: bandCount)
        }
        let rounded = Int(sampleRate.rounded())
        if let table = coefficientTables[rounded] { return table }
        if let nearest = coefficientTables.keys.min(by: {
            abs($0 - rounded) < abs($1 - rounded)
        }), abs(nearest - rounded) <= 100, let table = coefficientTables[nearest] {
            return table
        }
        return bandFrequencies.map { frequency in
            2 * cos(2 * Double.pi * frequency / sampleRate)
        }
    }

    /// 步长降采样：最多保留 maxCount 个采样点，返回实际用的步长
    static func stride(count: Int, maxCount: Int = analysisWindow) -> Int {
        guard count > 0, maxCount > 0 else { return 1 }
        return max(1, Int(ceil(Double(count) / Double(maxCount))))
    }

    /// 步长降采样；返回的采样序列视为以 `sampleRate / stride` 采样
    static func downsample(_ samples: [Float], maxCount: Int = analysisWindow) -> [Float] {
        guard !samples.isEmpty, maxCount > 0 else { return [] }
        let step = stride(count: samples.count, maxCount: maxCount)
        guard step > 1 else { return samples }
        var result: [Float] = []
        result.reserveCapacity(maxCount + 1)
        var index = 0
        while index < samples.count {
            result.append(samples[index])
            index += step
        }
        return result
    }

    /// 单帧分析。空数组 / 非法采样率返回静音帧，绝不产生 NaN。
    static func analyze(samples: [Float], sampleRate: Double, levelGain: Double = 9) -> AudioSpectrumFrame {
        guard !samples.isEmpty, sampleRate.isFinite, sampleRate > 0 else {
            return .silent()
        }

        // 先降采样到 256 点：后面的 RMS / 过零率 / 12 路 Goertzel 都只算这些点
        let step = stride(count: samples.count)
        let windowed = downsample(samples)
        let effectiveRate = sampleRate / Double(step)
        guard !windowed.isEmpty, effectiveRate.isFinite, effectiveRate > 0 else {
            return .silent()
        }

        var sum = 0.0
        for sample in windowed {
            let value = Double(sample)
            guard value.isFinite else { return .silent() }
            sum += value * value
        }
        let meanSquare = sum / Double(windowed.count)
        guard meanSquare.isFinite, meanSquare >= 0 else { return .silent() }
        let rms = meanSquare.squareRoot()
        let level = min(1, max(0, rms * max(0, levelGain)))
        let db = max(-60, min(0, 20 * log10(max(rms, 0.000_001))))

        // 过零率 ≈ 两倍基频：安静时没有意义，固定回到 0.5
        let safePitch: Double
        if rms > 0.008 {
            let duration = Double(windowed.count) / effectiveRate
            let crossings = zeroCrossings(windowed)
            let frequency = duration > 0 ? Double(crossings) / 2 / duration : 0
            let clamped = min(600, max(70, frequency))
            safePitch = min(1, max(0, log(clamped / 70) / log(600 / 70)))
        } else {
            safePitch = 0.5
        }

        return AudioSpectrumFrame(
            level: level,
            db: db,
            pitch: safePitch.isFinite ? safePitch : 0.5,
            bands: bandEnergies(samples: windowed, sampleRate: effectiveRate, level: level)
        )
    }

    /// 12 路 Goertzel 频带能量：只在节流后的 256 个采样点上计算，音量很低时整体收拢。
    static func bandEnergies(samples: [Float], sampleRate: Double, level: Double) -> [Double] {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty else {
            return [Double](repeating: 0, count: bandCount)
        }
        let window = min(samples.count, analysisWindow)
        guard window > 8 else { return [Double](repeating: 0, count: bandCount) }

        let coefficientTable = coefficients(sampleRate: sampleRate)
        var magnitudes = [Double](repeating: 0, count: bandCount)
        for band in 0..<bandCount {
            let frequency = bandFrequencies[band]
            guard frequency > 0, frequency < sampleRate / 2 else { continue }

            let coefficient = coefficientTable[band]
            var s0 = 0.0
            var s1 = 0.0
            var s2 = 0.0
            for index in 0..<window {
                s0 = Double(samples[index]) + coefficient * s1 - s2
                s2 = s1
                s1 = s0
            }
            let power = s1 * s1 + s2 * s2 - coefficient * s1 * s2
            magnitudes[band] = power > 0 ? power.squareRoot() / Double(window) : 0
        }

        // 先按峰值归一化保留「形状」，再随整体音量缩放：静音收拢成一圈短刻度
        let peak = magnitudes.max() ?? 0
        let loudness = min(1, max(0, level) * 1.15)
        var result = [Double](repeating: 0, count: bandCount)
        for band in 0..<bandCount {
            let shape = peak > 0.000_001 ? magnitudes[band] / peak : 0
            let scaled = shape * (0.12 + 0.88 * loudness)
            result[band] = scaled.isFinite ? min(1, max(0, scaled)) : 0
        }
        return result
    }

    /// 指数惯性平滑：上升快、回落慢，64 根柱子不会闪
    static func smooth(
        previous: [Double],
        next: [Double],
        attack: Double = 0.55,
        release: Double = 0.18
    ) -> [Double] {
        guard !next.isEmpty else { return previous.isEmpty ? [] : previous }
        var result = [Double](repeating: 0, count: next.count)
        for index in 0..<next.count {
            let old = index < previous.count ? previous[index] : 0
            let raw = next[index]
            let new = raw.isFinite ? min(1, max(0, raw)) : 0
            let factor = new > old ? attack : release
            result[index] = old + (new - old) * factor
        }
        return result
    }

    private static func zeroCrossings(_ samples: [Float]) -> Int {
        guard let first = samples.first else { return 0 }
        var crossings = 0
        var previousPositive = first >= 0
        for index in 1..<samples.count {
            let positive = samples[index] >= 0
            if positive != previousPositive { crossings += 1 }
            previousPositive = positive
        }
        return crossings
    }
}

/// 音频线程用的节流闸：每个 tap / PCM 回调先问一次，只有够 15Hz 才算频谱。
/// 用锁保证 installTap 的实时线程与主线程读取互不踩踏。
final class SpectrumThrottleGate: @unchecked Sendable {
    private let lock = NSLock()
    private var lastUpdate: TimeInterval = -.greatestFiniteMagnitude

    /// now 用 CACurrentMediaTime() 或 Date().timeIntervalSinceReferenceDate 都行，只要单调
    func allow(at now: TimeInterval) -> Bool {
        guard now.isFinite else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard now - lastUpdate >= AudioSpectrum.minimumUpdateInterval else { return false }
        lastUpdate = now
        return true
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        lastUpdate = -.greatestFiniteMagnitude
    }
}
