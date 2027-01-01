import SwiftUI
import UIKit

// MARK: - 雾光（Mist）主题
//
// 颜色、字号、材质和远山背景的唯一入口。与旧苔原绿 Tundra / GlassSoft 并存：
// 旧页面在 Phase 1 先挂雾光背景与新底栏，Phase 2 起再逐页迁移语义色。
// 色值来源：GameMate-Mist-Execution-154.md §2.1（最终 HTML 计算值）。

struct MistPalette {
    let base: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let panel: Color
    let frost: Color
    let rim: Color
    let line: Color
    let input: Color
    let bubble: Color
    let shadow: Color

    // 派生语义色
    let panelOpaque: Color
    let frostOpaque: Color
    let selectedPill: Color
    let selectedText: Color
    let onAccent: Color
    let unread: Color
    let up: Color
    let down: Color
}

enum Mist {
    static func alphaByte(_ byte: UInt32) -> CGFloat {
        CGFloat(Double(byte) / 255.0)
    }

    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> Color {
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return Color(red: red, green: green, blue: blue, opacity: Double(alpha))
    }

    static let lightPalette = MistPalette(
        base: hex(0xCEE1EB),                 // #CEE1EB
        textPrimary: hex(0x132B3A),          // #132B3A
        textSecondary: hex(0x456073),        // #456073
        accent: hex(0x065C87),               // #065C87
        panel: hex(0xFFFFFF, alpha: alphaByte(0xBC)),
        frost: hex(0xF4FBFF, alpha: alphaByte(0x85)),
        rim: hex(0xFFFFFF, alpha: alphaByte(0xCE)),
        line: hex(0x486578, alpha: alphaByte(0x24)),
        input: hex(0xE3EDF3, alpha: alphaByte(0xDE)),
        bubble: hex(0xC7E1F1),               // #C7E1F1
        shadow: hex(0x335678, alpha: alphaByte(0x1A)),
        panelOpaque: hex(0xF7FBFD),
        frostOpaque: hex(0xF4FBFF),
        selectedPill: hex(0xFFFFFF, alpha: alphaByte(0xAD)),
        selectedText: hex(0x005B86),
        onAccent: hex(0xFFFFFF),
        unread: hex(0xD33745),
        up: hex(0xD33745),
        down: hex(0x1C8A5A)
    )

    static let darkPalette = MistPalette(
        base: hex(0x102233),                 // #102233
        textPrimary: hex(0xF5F9FC),          // #F5F9FC
        textSecondary: hex(0xBFD1DF),        // #BFD1DF
        accent: hex(0x98D8FF),               // #98D8FF
        panel: hex(0x172938, alpha: alphaByte(0xD9)),
        frost: hex(0x23394D, alpha: alphaByte(0xB3)),
        rim: hex(0xEFFAFF, alpha: alphaByte(0x40)),
        line: hex(0xBFDCF4, alpha: alphaByte(0x26)),
        input: hex(0x1A3246, alpha: alphaByte(0xDE)),
        bubble: hex(0x304E65),               // #304E65
        shadow: hex(0x001024, alpha: alphaByte(0x47)),
        panelOpaque: hex(0x172938),
        frostOpaque: hex(0x23394D),
        selectedPill: hex(0xE7F8FF, alpha: alphaByte(0x24)),
        selectedText: hex(0xB2E2FF),
        onAccent: hex(0x0B2233),
        unread: hex(0xD33745),
        up: hex(0xFF8A8A),
        down: hex(0x7DE0B0)
    )

    static func palette(_ scheme: ColorScheme) -> MistPalette {
        scheme == .dark ? darkPalette : lightPalette
    }

    private static func dynamic(_ light: Color, _ dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    // 公共动态语义色：动态跟随系统外观，给不方便读 colorScheme 的旧视图用
    static let base = dynamic(lightPalette.base, darkPalette.base)
    static let textPrimary = dynamic(lightPalette.textPrimary, darkPalette.textPrimary)
    static let textSecondary = dynamic(lightPalette.textSecondary, darkPalette.textSecondary)
    static let accent = dynamic(lightPalette.accent, darkPalette.accent)
    static let panel = dynamic(lightPalette.panel, darkPalette.panel)
    static let frost = dynamic(lightPalette.frost, darkPalette.frost)
    static let rim = dynamic(lightPalette.rim, darkPalette.rim)
    static let line = dynamic(lightPalette.line, darkPalette.line)
    static let input = dynamic(lightPalette.input, darkPalette.input)
    static let bubble = dynamic(lightPalette.bubble, darkPalette.bubble)
    static let shadow = dynamic(lightPalette.shadow, darkPalette.shadow)
}

// MARK: - 字号标尺（按系统动态字体缩放）

enum MistType {
    private static func scaled(_ base: CGFloat, relativeTo style: UIFont.TextStyle) -> CGFloat {
        UIFontMetrics(forTextStyle: style).scaledValue(for: base).rounded()
    }

    static func sans(
        _ base: CGFloat,
        weight: Font.Weight = .regular,
        relativeTo style: UIFont.TextStyle = .body
    ) -> Font {
        .system(size: scaled(base, relativeTo: style), weight: weight)
    }

    static func serif(_ base: CGFloat) -> Font {
        let size = scaled(base, relativeTo: .title2)
        return .custom("Songti SC", size: size).weight(.semibold)
    }

    /// 页面主标题 29pt（规格 29–32）
    static var pageTitle: Font { sans(29, weight: .bold, relativeTo: .largeTitle) }
    /// 分区标题 18pt（规格 18–19）
    static var sectionTitle: Font { sans(18, weight: .semibold, relativeTo: .headline) }
    static var sectionTitleLarge: Font { sans(19, weight: .semibold, relativeTo: .headline) }
    /// 卡标题 17pt（规格 16–17）
    static var cardTitle: Font { sans(17, weight: .semibold, relativeTo: .headline) }
    static var cardTitleCompact: Font { sans(16, weight: .semibold, relativeTo: .headline) }
    /// 正文 15–16pt
    static var body: Font { sans(15, weight: .regular, relativeTo: .body) }
    static var bodyLarge: Font { sans(16, weight: .regular, relativeTo: .body) }
    /// 辅助文字 13pt
    static var meta: Font { sans(13, weight: .regular, relativeTo: .footnote) }
    static var control: Font { sans(14, weight: .medium, relativeTo: .subheadline) }
    static var compactControl: Font { sans(13, weight: .medium, relativeTo: .footnote) }
    static var tabLabel: Font { sans(11, weight: .medium, relativeTo: .caption1) }
    static var microBadge: Font { sans(11, weight: .semibold, relativeTo: .caption2) }
    static var navTitle: Font { sans(16, weight: .semibold, relativeTo: .headline) }
    static var kpi: Font { sans(27, weight: .bold, relativeTo: .title2).monospacedDigit() }
    /// 名句：常规 27pt / 紧凑 23pt，系统宋体
    static var heroQuote: Font { serif(27) }
    static var heroQuoteCompact: Font { serif(23) }
    /// 黑胶页曲名 27pt
    static var deckTitle: Font { sans(27, weight: .bold, relativeTo: .title2) }
    /// 等宽时间
    static var timecode: Font { sans(12, weight: .medium, relativeTo: .caption1).monospacedDigit() }
}

// MARK: - 间距与尺寸

enum MistMetric {
    static let hPadding: CGFloat = 16
    static let cardPadding: CGFloat = 16
    static let cardRadius: CGFloat = 22
    static let panelRadius: CGFloat = 24
    static let musicRadius: CGFloat = 24
    static let hit: CGFloat = 44
    static let dockHeight: CGFloat = 92
    static let dockCompactHeight: CGFloat = 78
    static let dockDisc: CGFloat = 67
    static let dockDiscCompact: CGFloat = 60
    static let miniHeight: CGFloat = 58
    static let miniDisc: CGFloat = 44
    static let tabBarPadding: CGFloat = 5
    static let tabBarMargin: CGFloat = 15
    static let tabItemMinHeight: CGFloat = 48
    static let turntableMax: CGFloat = 365
    static let turntableDiscRatio: CGFloat = 0.91
}

// MARK: - 材质：内容面板与玻璃控件

private struct MistPanelModifier: ViewModifier {
    let corner: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let p = Mist.palette(scheme)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background {
                ZStack {
                    if reduceTransparency {
                        shape.fill(p.panelOpaque)
                    } else {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(p.panel)
                    }
                }
            }
            .overlay {
                shape.strokeBorder(p.rim, lineWidth: 0.75)
            }
            .shadow(color: p.shadow, radius: 16, x: 0, y: 4)
    }
}

private struct MistGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let p = Mist.palette(scheme)
        content
            .background {
                ZStack {
                    if reduceTransparency {
                        shape.fill(p.frostOpaque)
                    } else {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(p.frost)
                    }
                }
            }
            .overlay {
                shape.strokeBorder(p.rim, lineWidth: 1)
            }
            .shadow(color: p.shadow, radius: 18, x: 0, y: 5)
    }
}

extension View {
    /// 内容面板：提高不透明度 + 系统材质 + 高光边缘，圆角 19–24pt
    func mistPanel(cornerRadius: CGFloat = MistMetric.panelRadius) -> some View {
        modifier(MistPanelModifier(corner: cornerRadius))
    }

    /// 浮层玻璃：导航胶囊、输入栏、音乐组件、底栏
    func mistGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(MistGlassModifier(shape: shape))
    }

    func mistGlass(cornerRadius: CGFloat = MistMetric.musicRadius) -> some View {
        mistGlass(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// 圆形玻璃图标按钮：44pt 热区 + VoiceOver
struct MistCircleIconButton: View {
    let systemName: String
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 19
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let p = Mist.palette(scheme)
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(reduceTransparency ? p.frostOpaque : p.frost)
                }
                .overlay {
                    Circle().strokeBorder(p.rim, lineWidth: 1)
                }
                .frame(width: max(size, MistMetric.hit), height: max(size, MistMetric.hit))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 雾光背景（远山 / 日光 / 雾气 / 湖面反光）

enum MistBackdropStyle {
    case front   // 今天页：全幅山景 + 名句局部渐暗
    case soft    // 探索 / 足迹 / 鲸：同背景柔焦 + 雾面
    case deck    // 黑胶页：深色沉浸

    var key: String {
        switch self {
        case .front: return "front"
        case .soft: return "soft"
        case .deck: return "deck"
        }
    }
}

enum MistBackdropRenderer {
    private static var cache: [String: UIImage] = [:]

    private static func ui(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        let red = CGFloat(Double((hex >> 16) & 0xFF) / 255.0)
        let green = CGFloat(Double((hex >> 8) & 0xFF) / 255.0)
        let blue = CGFloat(Double(hex & 0xFF) / 255.0)
        return UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func drawLinearGradient(
        _ cg: CGContext,
        colors: [UIColor],
        locations: [CGFloat],
        start: CGPoint,
        end: CGPoint,
        options: CGGradientDrawingOptions = []
    ) {
        var stops = locations
        let cfColors = colors.map { $0.cgColor } as CFArray
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: cfColors,
            locations: &stops
        ) else { return }
        cg.drawLinearGradient(gradient, start: start, end: end, options: options)
    }

    static func image(style: MistBackdropStyle, dark: Bool, period: TodayPeriod? = nil) -> UIImage {
        // 只有「今天」页（.front）随时段变化；其余页面沿用原配色，避免全站背景跟着变。
        let activePeriod: TodayPeriod?
        switch style {
        case .front: activePeriod = period
        case .soft, .deck: activePeriod = nil
        }
        let key = "\(style.key)-\(dark ? "d" : "l")-\(activePeriod?.rawValue ?? "base")"
        if let hit = cache[key] { return hit }

        let finalSize = CGSize(width: 804, height: 1748)
        let result: UIImage
        if style == .soft {
            // 柔焦：低分辨率渲染后高插值放大，再叠雾面；和滚动解耦，只算一次
            let small = renderLandscape(size: CGSize(width: 134, height: 292), dark: dark, includeDepth: false)
            let softFormat = UIGraphicsImageRendererFormat()
            softFormat.opaque = true
            softFormat.scale = 1
            result = UIGraphicsImageRenderer(size: finalSize, format: softFormat).image { context in
                let cg = context.cgContext
                cg.interpolationQuality = .high
                small.draw(in: CGRect(origin: .zero, size: finalSize))
                cg.saveGState()
                cg.scaleBy(x: finalSize.width / 1000, y: finalSize.height / 2000)
                if dark {
                    cg.setFillColor(ui(0x071729, 0.75).cgColor)
                    cg.fill(CGRect(x: 0, y: 0, width: 1000, height: 2000))
                } else {
                    drawLinearGradient(
                        cg,
                        colors: [
                            ui(0xD3E6F2, Mist.alphaByte(0x7A)),
                            ui(0xF7FCFF, Mist.alphaByte(0xDD)),
                            ui(0xCADDF0, Mist.alphaByte(0xB0))
                        ],
                        locations: [0, 0.54, 1],
                        start: CGPoint(x: 150, y: 0),
                        end: CGPoint(x: 850, y: 2000),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                }
                cg.restoreGState()
            }
        } else {
            result = renderLandscape(size: finalSize, dark: dark, includeDepth: true, period: activePeriod)
        }
        cache[key] = result
        return result
    }

    private static func renderLandscape(
        size: CGSize,
        dark: Bool,
        includeDepth: Bool,
        period: TodayPeriod? = nil
    ) -> UIImage {
        // 没有多时段整图素材时的降级方案：沿用同一套远山 / 湖面结构，
        // 按清晨 / 白天 / 傍晚·夜晚替换天空、日光与湖面配色，并叠一层时段色调遮罩。
        let tone = TodayBackdropTone.tone(for: period, dark: dark)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.saveGState()
            cg.scaleBy(x: size.width / 1000, y: size.height / 2000)

            // 天空：按时段换色（未传 period 时与原配色完全一致）
            drawLinearGradient(
                cg,
                colors: tone.sky,
                locations: TodayBackdropTone.skyLocations,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: 820),
                options: [.drawsAfterEndLocation]
            )

            // 日光：位置随清晨到傍晚变化（中午最高、清晨与傍晚较低）
            let sunX = tone.sunCenter.x
            let sunY = tone.sunCenter.y
            var glowStops: [CGFloat] = [0, 1]
            if let glow = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    tone.sunGlow.withAlphaComponent(0.85).cgColor,
                    tone.sunGlow.withAlphaComponent(0).cgColor
                ] as CFArray,
                locations: &glowStops
            ) {
                cg.drawRadialGradient(
                    glow,
                    startCenter: CGPoint(x: sunX, y: sunY),
                    startRadius: tone.sunRadius * 0.45,
                    endCenter: CGPoint(x: sunX, y: sunY),
                    endRadius: tone.sunGlowRadius,
                    options: []
                )
            }
            cg.setFillColor(tone.sunColor.cgColor)
            cg.fillEllipse(in: CGRect(
                x: sunX - tone.sunRadius,
                y: sunY - tone.sunRadius,
                width: tone.sunRadius * 2,
                height: tone.sunRadius * 2
            ))

            // 远山：固定种子，每次绘制一致
            var seed = 98171
            func noise() -> CGFloat {
                seed = seed * 16807 % 2147483647
                return CGFloat(seed) / 2147483647
            }

            let ridgeTop: [UInt32] = [0x456480, 0x31556D, 0x25465E, 0x123456, 0x15334B, 0x0C2E46]
            let ridgeBottom: [UInt32] = [0xE4B8A0, 0xBE9D97, 0x64939C, 0x588196, 0x376784, 0x23485C]
            for band in 0..<6 {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: 850))
                var jag: CGFloat = 0
                var i = 0
                while i <= 1000 {
                    jag = jag * 0.93 + 5 * (noise() - 0.5)
                    let x = CGFloat(i)
                    let b = CGFloat(band)
                    let rise = sin(x / 114 + b * 2.1) * 32 + cos(x / 58 + b) * 10 + sin(x / 21) * 4
                    let level = 280 + b * 88 + min(1, x / 730) * (225 - 36 * b) + rise + jag
                    path.addLine(to: CGPoint(x: x, y: level))
                    i += 2
                }
                path.addLine(to: CGPoint(x: 1000, y: 850))
                path.closeSubpath()

                cg.saveGState()
                cg.addPath(path)
                cg.clip()
                drawLinearGradient(
                    cg,
                    colors: [ui(ridgeTop[band]), ui(ridgeBottom[band])],
                    locations: [0, 1],
                    start: CGPoint(x: 0, y: 250),
                    end: CGPoint(x: 0, y: 790)
                )
                cg.restoreGState()
            }

            // 湖面
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: 755, width: 1000, height: 1245))
            drawLinearGradient(
                cg,
                colors: tone.lake,
                locations: [0, 0.26, 1],
                start: CGPoint(x: 0, y: 755),
                end: CGPoint(x: 0, y: 2000)
            )
            cg.restoreGState()

            // 湖面反光
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: 755, width: 1000, height: 1245))
            for _ in 0..<700 {
                let d = noise() * noise() * 600
                let alpha = noise() * 0.46
                cg.setFillColor(tone.reflection.withAlphaComponent(alpha).cgColor)
                let rx = sunX + (noise() - 0.5) * (140 + d)
                let rw = 3 + noise() * 35
                let rh = noise() * 2
                cg.fill(CGRect(x: rx, y: 755 + d, width: rw, height: rh))
            }
            cg.restoreGState()

            // 左侧山体压暗
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: 230, width: 750, height: 510))
            drawLinearGradient(
                cg,
                colors: [ui(0x122E47, 0.58), ui(0x173752, 0)],
                locations: [0, 1],
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 750, y: 0)
            )
            cg.restoreGState()

            // 名句区域局部渐暗遮罩
            if includeDepth {
                drawLinearGradient(
                    cg,
                    colors: [
                        ui(0x162638, 0),
                        ui(0x162638, 0.24),
                        ui(0x122F4C, 0.62),
                        ui(0x162638, 0)
                    ],
                    locations: [0, 0.22, 0.65, 1],
                    start: CGPoint(x: 0, y: 180),
                    end: CGPoint(x: 0, y: 1250),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            if dark {
                cg.setFillColor(ui(0x061828, Mist.alphaByte(0x44)).cgColor)
                cg.fill(CGRect(x: 0, y: 0, width: 1000, height: 2000))
            }

            // 时段色调遮罩：只在指定了时段时叠加，不影响其他页面的背景
            if period != nil {
                drawLinearGradient(
                    cg,
                    colors: [tone.washTop, tone.washBottom],
                    locations: [0, 1],
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: 2000),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            cg.restoreGState()
        }
    }
}

/// 稳定背景：只渲染并缓存一次，滚动 / 刷新不重绘整幅山景
struct MistBackdrop: View {
    let style: MistBackdropStyle
    /// 仅「今天」页传入：按设备本地时间在清晨 / 白天 / 傍晚·夜晚之间切换背景
    var period: TodayPeriod? = nil
    var alwaysDark: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: resolvedImage(dark: alwaysDark || scheme == .dark))
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// 优先用资源目录里的多时段整图（TodayMorning / TodayNoon / TodayEvening），
    /// 缺图时回退到程序化山景 + 时段配色 / 渐变遮罩。
    private func resolvedImage(dark: Bool) -> UIImage {
        if case .front = style,
           let period,
           let asset = TodayPeriodAsset.image(for: period, dark: dark) {
            return asset
        }
        return MistBackdropRenderer.image(style: style, dark: dark, period: period)
    }
}
