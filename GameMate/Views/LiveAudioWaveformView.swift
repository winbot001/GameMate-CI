import SwiftUI
import UIKit

// MARK: - 实时语音波形：360° 环形放射状声波
//
// 视觉参照「黑胶外圈的放射状细长频谱刻度」：64 根纤细圆角径向短柱沿干净圆环
// 均匀 360° 向外放射，中心完全留白，只保留极淡的内环和状态词 / dB 读数。
// 没有任何黑胶盘、唱片纹、封面、唱臂或摇杆。
//
// 长度 = 频带能量 × 实时音量，并叠加「主导声调所在弧段」的拉长与高光：
// 低音在对应弧段柔和起伏，高音清亮段拉长、点成琥珀金 / macOS 蓝。
// 静音时平滑收拢成一圈整齐的短刻度。空闲态不跑 TimelineView（零 CPU/GPU）。

struct LiveAudioWaveformView: View {
    /// 0…1 的归一化实时电平
    let level: Double
    /// -60…0 的实时 dB
    var db: Double = -60
    /// 是否在采集/播放（决定是否启动动画）
    var isActive: Bool = false
    /// AI 正在说话
    var isSpeaking: Bool = false
    /// 0…1 的主导声调（低音 0，高音 1）
    var pitch: Double = 0.5
    /// 8–16 路频带能量，0…1
    var bands: [Double] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var animating: Bool {
        isActive && !reduceMotion
    }

    /// 静音待机且各柱都收敛到基线时暂停时间线：不空转刷 GPU。
    /// 一旦有新音量（气泡重新发声），视图会因 level/bands 变化重算并自动恢复刷新。
    private var isIdleSettled: Bool {
        guard animating else { return true }
        if isSpeaking { return false }
        let maxBand = bands.max() ?? 0
        return level < 0.02 && maxBand < 0.02
    }

    var body: some View {
        ZStack {
            if animating {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isIdleSettled)) { timeline in
                    ringCanvas(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                ringCanvas(time: 0)
            }

            centerReadout
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var centerReadout: some View {
        VStack(spacing: 2) {
            Text(statusWord)
                .font(.gmCompactControl)
                .foregroundStyle(Theme.secondaryText)
            Text(dbText)
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.tertiaryText)
                .monospacedDigit()
        }
        .opacity(isActive ? 1 : 0.75)
    }

    private func ringCanvas(time: Double) -> some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite else { return }
            let side = min(size.width, size.height)
            guard side > 40 else { return }

            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // 舞台尺寸决定环的直径：340pt 时内圈半径约 102、柱长 11–56、外端 158，
            // 峰值也不会裁出舞台；不再用「先占满再扣掉一小截」的小环算法。
            guard let metrics = RingWaveform.metrics(side: side) else { return }
            let baseRadius = metrics.baseRadius
            let maxBar = metrics.maxBar
            let barWidth = metrics.barWidth

            let barCount = RingWaveform.barCount

            // 内环轮廓：极轻的一道 0.5pt 圆，中心保持通透
            let innerRadius = baseRadius - metrics.minBar * 0.6
            if innerRadius > 8 {
                let ring = Path(ellipseIn: CGRect(
                    x: center.x - innerRadius,
                    y: center.y - innerRadius,
                    width: innerRadius * 2,
                    height: innerRadius * 2
                ))
                context.stroke(
                    ring,
                    with: .color(lineColor.opacity(0.55)),
                    lineWidth: 0.5
                )
            }

            let safeLevel = level.isFinite ? min(1, max(0, level)) : 0
            let safePitch = pitch.isFinite ? min(1, max(0, pitch)) : 0.5

            for index in 0..<barCount {
                let fraction = Double(index) / Double(barCount)
                let band = RingWaveform.bandValue(at: fraction, bands: bands)
                let ratio = RingWaveform.lengthRatio(
                    bar: index,
                    level: safeLevel,
                    pitch: safePitch,
                    bands: bands,
                    active: isActive
                )

                // 活跃时给每根柱子一点相位差，呼吸自然；静音时完全静止
                let shimmer: Double
                if animating && safeLevel > 0.01 {
                    shimmer = 0.92 + 0.08 * sin(time * 2.2 + Double(index) * 0.36)
                } else {
                    shimmer = 1
                }

                let baseTick = metrics.minBar
                let minimumLength = baseTick
                let length = minimumLength + CGFloat(ratio * shimmer) * maxBar

                let angle = (Double(index) / Double(barCount)) * 2 * .pi - .pi / 2
                let direction = CGPoint(x: CGFloat(cos(angle)), y: CGFloat(sin(angle)))
                let start = CGPoint(
                    x: center.x + direction.x * baseRadius,
                    y: center.y + direction.y * baseRadius
                )
                let end = CGPoint(
                    x: center.x + direction.x * (baseRadius + length),
                    y: center.y + direction.y * (baseRadius + length)
                )

                var path = Path()
                path.move(to: start)
                path.addLine(to: end)

                // 能量决定颜色：冷银灰 → 温润琥珀金 → macOS 蓝高光
                let energy = min(1, max(0, band * (0.35 + 0.65 * safeLevel) + ratio * 0.35))
                let color = barColor(energy: energy)
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: barWidth, lineCap: .round)
                )
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - 配色

    private var lineColor: Color {
        GlassSoft.lineColor(scheme)
    }

    /// 苔原绿声波：低能量中性 → 苔绿 → 深苔绿；不再混入琥珀 / 系统蓝。
    private func barColor(energy: Double) -> Color {
        let t = energy.isFinite ? min(1, max(0, energy)) : 0
        let palette = Tundra.palette(scheme)
        let silver = rgba(palette.textTertiary, alpha: scheme == .dark ? 0.44 : 0.52)
        let green = rgba(palette.accent, alpha: 0.95)
        let deep = rgba(palette.accentText, alpha: 1.00)

        if t < 0.55 {
            return mix(silver, green, t / 0.55).color
        }
        return mix(green, deep, (t - 0.55) / 0.45).color
    }

    private func rgba(_ color: Color, alpha: CGFloat) -> RGBA {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        _ = UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBA(Double(r), Double(g), Double(b), Double(a) * Double(alpha))
    }

    private func mix(_ a: RGBA, _ b: RGBA, _ t: Double) -> RGBA {
        let clamped = t.isFinite ? min(1, max(0, t)) : 0
        return RGBA(
            a.r + (b.r - a.r) * clamped,
            a.g + (b.g - a.g) * clamped,
            a.b + (b.b - a.b) * clamped,
            a.a + (b.a - a.a) * clamped
        )
    }

    // MARK: - 文案

    private var statusWord: String {
        if isSpeaking { return "鲸正在说" }
        if isActive { return "正在聆听" }
        return "待机"
    }

    private var dbText: String {
        let value = db.isFinite ? Int(db.rounded()) : -60
        if !isActive { return "— dB" }
        return "\(max(-60, min(0, value))) dB"
    }

    private var accessibilityText: String {
        if isSpeaking { return "鲸正在说话，点一下可以打断" }
        if isActive { return "正在聆听，点一下结束" }
        return "实时语音波形待机"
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
