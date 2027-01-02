import SwiftUI
import UIKit

// MARK: - 黑胶盘面（纹理缓存 + 固定环境高光 + 山景中心标签 + 金属轴心）

struct MistVinylTint {
    let ink1: Color
    let ink2: Color

    static let dusk = MistVinylTint(ink1: Mist.hex(0xFB8859), ink2: Mist.hex(0xFFDAA0))
    static let pine = MistVinylTint(ink1: Mist.hex(0x69C1C8), ink2: Mist.hex(0xD7DA95))
    static let blue = MistVinylTint(ink1: Mist.hex(0x8076CF), ink2: Mist.hex(0xF9BBA3))

    /// 按曲名稳定取一套标签色，同一首歌不乱跳
    static func forTitle(_ title: String) -> MistVinylTint {
        let scalar = title.unicodeScalars.first?.value ?? 0
        switch scalar % 3 {
        case 0: return .dusk
        case 1: return .pine
        default: return .blue
        }
    }
}

enum MistVinylTexture {
    private static var cache: [String: UIImage] = [:]

    /// 同心细槽 + 分区沟纹：按直径缓存，只在尺寸变化时绘制一次
    static func image(diameter: CGFloat) -> UIImage {
        let side = max(diameter, 1)
        let key = "disc-\(Int(side.rounded()))"
        if let hit = cache[key] { return hit }

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 3
        let size = CGSize(width: side, height: side)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let d = side
            let center = CGPoint(x: d / 2, y: d / 2)
            let rect = CGRect(x: 0, y: 0, width: d, height: d)

            cg.saveGState()
            cg.addEllipse(in: rect)
            cg.clip()

            // 盘面底色：中心略亮、边缘沉下去
            var baseStops: [CGFloat] = [0, 0.62, 1]
            let baseColors = [
                UIColor(red: 0.075, green: 0.085, blue: 0.11, alpha: 1).cgColor,
                UIColor(red: 0.040, green: 0.045, blue: 0.062, alpha: 1).cgColor,
                UIColor(red: 0.025, green: 0.028, blue: 0.040, alpha: 1).cgColor
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: baseColors,
                locations: &baseStops
            ) {
                cg.drawRadialGradient(
                    gradient,
                    startCenter: center,
                    startRadius: d * 0.05,
                    endCenter: center,
                    endRadius: d * 0.5,
                    options: []
                )
            }

            // 同心细槽
            var radius = d * 0.065
            var index = 0
            while radius < d * 0.492 {
                let bright = index % 2 == 0
                if bright {
                    cg.setStrokeColor(UIColor(white: 0.62, alpha: 0.16).cgColor)
                    cg.setLineWidth(max(0.6, d * 0.0016))
                } else {
                    cg.setStrokeColor(UIColor(white: 0.01, alpha: 0.78).cgColor)
                    cg.setLineWidth(max(0.8, d * 0.0026))
                }
                cg.strokeEllipse(in: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                radius += max(1.4, d * 0.0115)
                index += 1
            }

            // 分区沟纹
            for ratio in [0.438, 0.392, 0.332] as [CGFloat] {
                let ringRadius = d * ratio
                cg.setStrokeColor(UIColor.black.withAlphaComponent(0.62).cgColor)
                cg.setLineWidth(max(1, d * 0.005))
                cg.strokeEllipse(in: CGRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                ))
                let hi = ringRadius + d * 0.006
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.10).cgColor)
                cg.setLineWidth(max(0.6, d * 0.002))
                cg.strokeEllipse(in: CGRect(
                    x: center.x - hi,
                    y: center.y - hi,
                    width: hi * 2,
                    height: hi * 2
                ))
            }
            cg.restoreGState()

            // 外圈细高光
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.16).cgColor)
            cg.setLineWidth(max(0.8, d * 0.005))
            cg.strokeEllipse(in: rect.insetBy(dx: d * 0.012, dy: d * 0.012))
        }
        cache[key] = image
        return image
    }
}

struct MistLabelArt: View {
    let tint: MistVinylTint

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(
                    colors: [tint.ink1, tint.ink2],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(red: 1, green: 0.96, blue: 0.77).opacity(0.95))
                    .frame(width: w * 0.20, height: w * 0.20)
                    .position(x: w * 0.66, y: h * 0.29)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.30))
                    path.addLine(to: CGPoint(x: w * 0.22, y: h * 0.10))
                    path.addLine(to: CGPoint(x: w * 0.45, y: h * 0.48))
                    path.addLine(to: CGPoint(x: w * 0.64, y: h * 0.24))
                    path.addLine(to: CGPoint(x: w * 0.79, y: h * 0.38))
                    path.addLine(to: CGPoint(x: w, y: 0))
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.addLine(to: CGPoint(x: 0, y: h))
                    path.closeSubpath()
                }
                .fill(Color(red: 0.086, green: 0.184, blue: 0.275).opacity(0.92))
                .frame(width: w, height: h)
            }
        }
    }
}

struct MistVinylDisc: View {
    let diameter: CGFloat
    var angle: Double = 0
    var artwork: UIImage? = nil
    var tint: MistVinylTint = .dusk
    var showsShadow: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(uiImage: MistVinylTexture.image(diameter: diameter))
                .resizable()
                .interpolation(.high)
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())

            // 固定环境高光（不随标签旋转）
            AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: Color.clear, location: 0.00),
                    .init(color: Color(red: 0.64, green: 0.80, blue: 0.90).opacity(0.22), location: 0.09),
                    .init(color: Color.clear, location: 0.15),
                    .init(color: Color.black.opacity(0.26), location: 0.25),
                    .init(color: Color.clear, location: 0.45),
                    .init(color: Color(red: 0.99, green: 0.89, blue: 0.78).opacity(0.18), location: 0.60),
                    .init(color: Color.clear, location: 0.78),
                    .init(color: Color(red: 0.78, green: 0.90, blue: 1.0).opacity(0.16), location: 0.86),
                    .init(color: Color.clear, location: 1.00)
                ]),
                center: .center,
                angle: .degrees(5)
            )
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
            .allowsHitTesting(false)

            label

            hub
        }
        .frame(width: diameter, height: diameter)
        .shadow(
            color: showsShadow ? Color.black.opacity(0.42) : .clear,
            radius: showsShadow ? diameter * 0.065 : 0,
            x: 0,
            y: showsShadow ? diameter * 0.045 : 0
        )
        .accessibilityHidden(true)
    }

    private var labelDiameter: CGFloat { diameter * 0.38 }

    @ViewBuilder
    private var label: some View {
        ZStack {
            if let artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: labelDiameter, height: labelDiameter)
                    .clipShape(Circle())
            } else {
                MistLabelArt(tint: tint)
                    .frame(width: labelDiameter, height: labelDiameter)
                    .clipShape(Circle())
            }
        }
        .frame(width: labelDiameter, height: labelDiameter)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(Color.black.opacity(0.85), lineWidth: max(1.4, diameter * 0.006))
        }
        .rotationEffect(reduceMotion ? .zero : .degrees(angle))
    }

    private var hub: some View {
        Circle()
            .fill(LinearGradient(
                colors: [
                    Color.white,
                    Color(white: 0.62),
                    Color(white: 0.28)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .frame(width: max(2, diameter * 0.048), height: max(2, diameter * 0.048))
            .overlay {
                Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
    }
}

/// 右上唱臂：暂停抬起 -7°，播放落针 19°；减少动态效果时不做过渡动画
struct MistTonearm: View {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .top) {
                // 唱臂杆
                RoundedRectangle(cornerRadius: max(2, w * 0.06), style: .continuous)
                    .fill(LinearGradient(
                        colors: [
                            Color(red: 0.42, green: 0.44, blue: 0.45),
                            Color(red: 0.91, green: 0.86, blue: 0.79),
                            Color(red: 0.99, green: 0.98, blue: 0.96),
                            Color(red: 0.67, green: 0.65, blue: 0.61),
                            Color(red: 0.38, green: 0.39, blue: 0.37)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(width: max(3, w * 0.16), height: h * 0.70)
                    .offset(y: h * 0.09)

                // 唱头
                RoundedRectangle(cornerRadius: max(2, w * 0.10), style: .continuous)
                    .fill(LinearGradient(
                        colors: [
                            Color(red: 0.70, green: 0.72, blue: 0.75),
                            Color(red: 0.13, green: 0.11, blue: 0.14)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(width: max(4, w * 0.30), height: h * 0.21)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color(red: 0.97, green: 0.56, blue: 0.35))
                            .frame(height: max(2.5, h * 0.018))
                            .clipShape(RoundedRectangle(cornerRadius: 1.5, style: .continuous))
                    }
                    .rotationEffect(.degrees(22), anchor: .top)
                    .offset(x: w * 0.10, y: h * 0.75)

                // 支点
                ZStack {
                    Circle().fill(Color(red: 0.70, green: 0.66, blue: 0.58))
                    Circle()
                        .fill(Color(red: 0.20, green: 0.16, blue: 0.20))
                        .padding(max(1, w * 0.10))
                    Circle()
                        .fill(Color(red: 0.55, green: 0.58, blue: 0.55))
                        .padding(max(2, w * 0.26))
                    Circle()
                        .fill(Color(red: 0.12, green: 0.17, blue: 0.22))
                        .padding(max(3, w * 0.32))
                }
                .frame(width: max(8, w * 0.82), height: max(8, w * 0.82))
                .overlay {
                    Circle().strokeBorder(Color(red: 0.07, green: 0.11, blue: 0.16), lineWidth: 2)
                }
            }
            .frame(width: w, height: h, alignment: .top)
            .rotationEffect(.degrees(isPlaying ? 19 : -7), anchor: UnitPoint(x: 0.5, y: 0.12))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: isPlaying)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 首页常驻黑胶组件（标准 92pt / 唱片 67pt；紧凑 78pt / 唱片 60pt）

struct MistMusicDock: View {
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var compact: Bool = false
    let openPlayer: () -> Void

    private var hasTrack: Bool { player.source != .none }

    var body: some View {
        let p = Mist.palette(scheme)
        let height = compact ? MistMetric.dockCompactHeight : MistMetric.dockHeight
        let discSize = compact ? MistMetric.dockDiscCompact : MistMetric.dockDisc
        let shape = RoundedRectangle(cornerRadius: MistMetric.musicRadius, style: .continuous)

        HStack(spacing: 5) {
            Button(action: openPlayer) {
                HStack(spacing: 13) {
                    MistVinylDisc(
                        diameter: discSize,
                        artwork: player.artwork,
                        tint: MistVinylTint.forTitle(player.title),
                        showsShadow: true
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .semibold))
                            Text(hasTrack ? "本地音乐" : "音乐")
                                .font(MistType.sans(12, weight: .medium, relativeTo: .footnote))
                        }
                        .foregroundStyle(p.textPrimary.opacity(0.92))

                        Text(hasTrack ? (player.title.isEmpty ? "未知曲目" : player.title) : "选一张专辑或导入音频")
                            .font(MistType.sans(compact ? 16 : 17, weight: .semibold, relativeTo: .headline))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasTrack ? "打开黑胶唱片页，当前曲目 \(player.title)" : "打开音乐页")

            Button {
                if hasTrack {
                    player.togglePlayPause()
                } else {
                    openPlayer()
                }
            } label: {
                Image(systemName: hasTrack && player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(scheme == .dark ? Color(red: 0.09, green: 0.17, blue: 0.24) : Color.white)
                    .frame(width: 44, height: 44)
                    .background {
                        Circle().fill(scheme == .dark
                            ? Color(red: 0.95, green: 0.98, blue: 1)
                            : Color(red: 0.075, green: 0.173, blue: 0.243))
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasTrack ? (player.isPlaying ? "暂停" : "播放") : "打开音乐页")

            Button {
                if hasTrack { player.next() }
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(p.textPrimary.opacity(hasTrack ? 0.9 : 0.35))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasTrack)
            .accessibilityLabel("下一首")
        }
        .padding(.horizontal, compact ? 12 : 15)
        .frame(minHeight: height)
        .background {
            ZStack {
                if reduceTransparency {
                    shape.fill(p.frostOpaque)
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(p.frost)
                    shape.fill(
                        LinearGradient(
                            stops: [
                                .init(color: Mist.hex(0xFFDBC4, alpha: Mist.alphaByte(0x8C)), location: 0),
                                .init(color: Mist.hex(0xFFFFFF, alpha: Mist.alphaByte(0x22)), location: 0.48),
                                .init(color: Mist.hex(0x97D7FC, alpha: Mist.alphaByte(0x45)), location: 1)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .opacity(scheme == .dark ? 0.42 : 1)
                }
            }
        }
        .overlay {
            shape.strokeBorder(p.rim, lineWidth: 1)
        }
        .shadow(color: p.shadow, radius: 18, x: 0, y: 5)
    }
}

// MARK: - 跨页迷你条（约 58pt / 唱片约 44pt，位于底栏上方）

struct MiniMusicBar: View {
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let openPlayer: () -> Void

    var body: some View {
        let p = Mist.palette(scheme)
        let progress: CGFloat = player.duration > 0
            ? CGFloat(min(max(player.currentTime / player.duration, 0), 1))
            : 0

        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 4) {
                Button(action: openPlayer) {
                    HStack(spacing: 10) {
                        MistVinylDisc(
                            diameter: MistMetric.miniDisc,
                            artwork: player.artwork,
                            tint: MistVinylTint.forTitle(player.title),
                            showsShadow: true
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Image(systemName: "music.note")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(player.source == .none ? "音乐" : "本地音乐")
                                    .font(MistType.sans(11, weight: .medium, relativeTo: .caption1))
                            }
                            .foregroundStyle(p.textPrimary.opacity(0.82))
                            Text(player.title.isEmpty ? "正在播放" : player.title)
                                .font(MistType.sans(15, weight: .semibold, relativeTo: .subheadline))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开黑胶唱片页，当前曲目 \(player.title)")

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.textPrimary.opacity(0.85))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一首")
            }
            .padding(.horizontal, 9)
            .frame(minHeight: MistMetric.miniHeight)

            GeometryReader { geo in
                Capsule()
                    .fill(p.accent)
                    .frame(width: max(0, geo.size.width * progress), height: 3)
            }
            .frame(height: 3)
            .padding(.horizontal, 14)
            .allowsHitTesting(false)
        }
        .background {
            if reduceTransparency {
                Capsule().fill(p.frostOpaque)
            } else {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(p.frost)
                }
            }
        }
        .overlay {
            Capsule().strokeBorder(p.rim, lineWidth: 1)
        }
        .shadow(color: p.shadow, radius: 14, x: 0, y: 4)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
    }
}
