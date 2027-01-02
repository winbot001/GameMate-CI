import SwiftUI

/// 使用预演中的四组相位曲线。每帧先采样中心、扭转和波纹，再在其上插值细线。
struct LiveAudioWaveformView: View {
    let level: Double
    var db: Double = -60
    var isActive = false
    var isSpeaking = false
    var pitch: Double = 0.5
    var bands: [Double] = []
    var muted = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let colors: [[UInt32]] = [
        [0x1abaf8, 0x04d1e7, 0x0871fb, 0x724bff, 0xbea1ff],
        [0x55e2ee, 0x208cfe, 0x6351ff, 0xcd6af2, 0xfc9fd0],
        [0xb7ecff, 0x60d3f9, 0x0cc0fb, 0x0274ff, 0x81b4ff],
        [0x85f2de, 0x05dbcb, 0x10ccfc, 0x5c6bff, 0x8bc5ff]
    ]
    private static let stops: [[CGFloat]] = [
        [0, 0.24, 0.48, 0.78, 1], [0, 0.22, 0.54, 0.79, 1],
        [0, 0.25, 0.48, 0.70, 1], [0, 0.26, 0.52, 0.75, 1]
    ]

    var body: some View {
        let still = reduceMotion || (!isActive && !isSpeaking) || (muted && !isSpeaking)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { clock in
            let time = still ? 0.75 : clock.date.timeIntervalSinceReferenceDate / 1.06
            Canvas(rendersAsynchronously: true) { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let gain = level.isFinite ? min(1, max(0, level)) : 0
                let strength = isSpeaking ? 0.85 + gain * 0.25 : (muted ? 0.22 : (isActive ? 0.85 + gain * 0.26 : 0.45))
                for band in 0..<4 {
                    paint(&context, size: size, band: band, t: time, amplitude: strength)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func paint(_ context: inout GraphicsContext, size: CGSize, band: Int, t: Double, amplitude: Double) {
        let colors = Self.colors[band]
        let gradient = Gradient(stops: colors.enumerated().map { index, rgb in
            let color = Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                              blue: Double(rgb & 255) / 255)
            return Gradient.Stop(color: color, location: Self.stops[band][index])
        })
        let paint = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
        let energy = RingWaveform.bandValue(at: Double(band) / 3, bands: bands)
        let gain = amplitude * (0.96 + 0.06 * sin(0.9 * t)) * (0.99 + min(0.09, 0.09 * energy))
        let count = 145
        var samples = [(Double, Double, Double, Double)]()
        samples.reserveCapacity(count + 1)
        for x in 0...count {
            let u = Double(x) / Double(count)
            let shape = VoiceTide.sample(u, band: band, time: t)
            let scale = gain * Double(size.height) / 290
            samples.append((u * Double(size.width), Double(size.height) / 2 + shape.center * scale,
                            shape.twist * scale, shape.ripple * scale))
        }
        let steps = 36
        for i in 0...steps {
            let v = 2 * Double(i) / Double(steps) - 1
            let k = 1 - v * v
            context.opacity = (scheme == .dark ? 0.46 : 0.38) * (1 - 0.23 * k) * (band == 3 ? 0.78 : 1)
            var path = Path()
            for sample in samples {
                let point = CGPoint(x: sample.0, y: sample.1 + v * sample.2 + k * sample.3)
                if sample.0 == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: paint, lineWidth: i == 0 || i == steps ? 1.15 : 0.64)
        }
    }
}

enum VoiceTide {
    static func sample(_ u: Double, band: Int, time t: Double) -> (center: Double, twist: Double, ripple: Double) {
        let tau = Double.pi * 2
        let envelope = 0.032 + 0.968 * exp(-pow((u - 0.51) * 3.72, 2))
        let sw = sin(u * tau * 1.78 + 0.54 * sin(t * 0.63) + 0.38)
        let fade = 0.05 * sin(t * 0.48)
        let center, twist, ripple: Double
        switch band {
        case 0:
            center = -95 * cos((u - 0.39 + fade) * tau * 1.86) * (0.96 + 0.14 * sin(t * 0.73))
            twist = 47 * sin(u * tau * 1.32 - t * 0.55 + 0.8)
            ripple = 15 * sin(u * tau * 3.4 - t * 0.64)
        case 1:
            center = -68 * cos((u - 0.61 - fade) * tau * 1.95)
            twist = 42 * sin(u * tau * 1.8 + t * 0.42 - 0.3)
            ripple = 21 * cos(u * tau * 2.8 + t * 0.6)
        case 2:
            center = 63 * sin((u + 0.1) * tau * 1.9 + 0.7 * cos(t * 0.51))
            twist = 47 * cos(u * tau * 2.1 + 0.46 * sin(t * 0.75))
            ripple = -14 * sw
        default:
            center = 29 * sin((u - 0.21) * tau * 2.15 + t * 0.26) - 11
            twist = 40 * sw
            ripple = 14 * cos(u * tau * 3.1 - 0.8 * sin(t))
        }
        return (envelope * center, envelope * twist, envelope * ripple)
    }
}

// MARK: - 环形声波纯几何（可单测）

/// 64 根柱与 12 路频带之间的映射、长度约束。
/// 全部是纯函数：任何 NaN / 空数组都返回安全值，绝不产生非法宽高。
enum RingWaveform {
    static let barCount = 64

    /// 环形声波的几何尺寸（纯几何，可单测）
    struct RingMetrics: Equatable {
        /// 柱子起点到圆心的距离（内圈留白半径）
        let baseRadius: CGFloat
        /// 柱子最大长度
        let maxBar: CGFloat
        /// 静音时的基础短刻度
        let minBar: CGFloat
        /// 柱宽
        let barWidth: CGFloat

        /// 满幅峰值时外端到圆心的最大距离；必须小于 side/2 才不会被裁切
        var maxOuterRadius: CGFloat { baseRadius + maxBar }
    }

    /// 按舞台边长算环的尺寸。340pt 舞台：内圈半径 100.3、柱长 11.2–54.4、外端 154.7，
    /// 留 6pt 安全边距后峰值仍不裁切；统一用比例，iPad / 小屏都等比放大。
    static func metrics(side: CGFloat) -> RingMetrics? {
        guard side.isFinite, side >= 120 else { return nil }
        return RingMetrics(
            baseRadius: side * 0.295,
            maxBar: side * 0.160,
            minBar: max(3.5, side * 0.033),
            barWidth: min(3.5, max(2.4, side * 0.0095))
        )
    }

    /// 给定舞台宽度下的最大外径（用于布局与单测断言不裁切）
    static func maxDiameter(side: CGFloat) -> CGFloat {
        guard let metrics = metrics(side: side) else { return 0 }
        return metrics.maxOuterRadius * 2
    }

    /// 插值取第 fraction（0…1）个弧段对应的频带能量
    static func bandValue(at fraction: Double, bands: [Double]) -> Double {
        guard !bands.isEmpty else { return 0 }
        let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
        let position = clamped * Double(bands.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(bands.count - 1, lower + 1)
        let t = position - Double(lower)
        let a = sanitize(bands[lower])
        let b = sanitize(bands[upper])
        return a + (b - a) * t
    }

    /// 单根柱子的长度比例 0…1（不含最小刻度）
    static func lengthRatio(
        bar: Int,
        level: Double,
        pitch: Double,
        bands: [Double],
        active: Bool
    ) -> Double {
        let safeLevel = sanitize(level)
        guard active, safeLevel > 0.01 else { return 0 }
        let index = ((bar % barCount) + barCount) % barCount
        let fraction = Double(index) / Double(barCount)
        let band = bandValue(at: fraction, bands: bands)
        let safePitch = pitch.isFinite ? min(1, max(0, pitch)) : 0.5

        // 主导声调所在弧段拉长并点亮：越靠近 pitch 位置的柱子越突出
        let distance = min(abs(fraction - safePitch), 1 - abs(fraction - safePitch))
        let pitchBoost = max(0, 1 - distance * 3.0)
        let ratio = band * (0.35 + 0.65 * safeLevel) + pitchBoost * safeLevel * 0.25
        return min(1, max(0, ratio))
    }

    private static func sanitize(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

private struct RGBA {
    let r: Double
    let g: Double
    let b: Double
    let a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    var color: Color {
        // 分量来自 Tundra token，这里只是转回 SwiftUI Color，不引入新色值
        Color(red: r, green: g, blue: b).opacity(a)
    }
}

// MARK: - 紧凑横向电平条
// 用于 Spotlight AI Dock 右侧与 Ask 顶栏：5 根短柱，随音量起伏，可点进全屏语音。
// 空闲时是一次性绘制的静态刻度：不跑 TimelineView，不占 CPU/GPU。

struct CompactAudioBarsView: View {
    /// 0…1；nil 表示空闲
    var level: Double? = nil
    var isActive: Bool = false
    var isSpeaking: Bool = false
    var barCount: Int = 5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animating: Bool {
        isActive && !reduceMotion
    }

    var body: some View {
        Group {
            if animating {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    bars(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(time: 0)
            }
        }
        .accessibilityHidden(true)
    }

    private func bars(time: Double) -> some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 6, size.height > 6 else { return }
            let count = max(1, barCount)
            let activeLevel = isActive ? max(0.05, min(1, level ?? 0.05)) : 0.16
            let spacing = size.width / CGFloat(count)
            let barWidth = max(1.8, spacing * 0.46)
            let midY = size.height / 2
            let tint = isSpeaking ? GlassSoft.success : Theme.accent
            let weights: [Double] = [0.52, 0.86, 1.0, 0.78, 0.46]

            for index in 0..<count {
                let weight = weights[index % weights.count]
                let flutter: Double
                if animating && isActive {
                    let phase = time * 3.4 + Double(index) * 0.9
                    flutter = 0.5 + 0.5 * sin(phase)
                } else {
                    // 空闲：固定造型，不随帧变化
                    flutter = 0.68
                }
                let base = isActive ? (0.16 + activeLevel * 0.84) : 0.22
                let amplitude = min(1, base * flutter * weight)
                let height = max(2.0, CGFloat(amplitude) * (size.height - 2))
                let x = spacing * (CGFloat(index) + 0.5)
                let rect = CGRect(x: x - barWidth / 2, y: midY - height / 2, width: barWidth, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(tint.opacity(0.55 + amplitude * 0.45))
                )
            }
        }
    }
}
