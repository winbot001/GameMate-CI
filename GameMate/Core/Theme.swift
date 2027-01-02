import SwiftUI
import UIKit

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

// MARK: - 语义字号标尺
//
// 全站唯一字号来源。规则（严格单调递减）：
//   pageTitle(30) > kpi(27) > sectionTitle(17) > cardTitle(16) > body(15)
//   > control(14) > meta(13) > microBadge(11)
//
// 约定：
// - 页面主标题永远 ≥ 30pt；区块标题永远 17pt；卡片 / 弹窗标题永远 16pt，绝不低于正文；
// - 正文（含设置说明、对话气泡、摘要）永远 15pt；
// - 元信息 13pt；只有 `#01` / `LIVE` / `TOP 1` 这类极短徽章用 11pt 等宽 semibold；
// - 核心数字（步数、分钟、温度）26–28pt 等宽数字。
// 字号用 `UIFontMetrics` 按系统「文字大小」相对缩放，改系统字号后下次布局立即生效。
enum GMType {
    enum Role: String, CaseIterable {
        case pageTitle
        case pageSubtitle
        case sectionTitle
        case cardTitle
        case body
        case control
        case compactControl
        case meta
        case microBadge
        case kpi
        /// 详情页 / 语音页那种紧凑页头，介于 sectionTitle 与 pageTitle 之间
        case compactPageTitle

        /// 设计标尺上的基准字号（pt）
        var baseSize: CGFloat {
            switch self {
            case .pageTitle: return 30
            case .pageSubtitle: return 14
            case .sectionTitle: return 17
            case .cardTitle: return 16
            case .body: return 15
            case .control: return 14
            case .compactControl: return 13
            case .meta: return 13
            case .microBadge: return 11
            case .kpi: return 27
            case .compactPageTitle: return 20
            }
        }

        var weight: Font.Weight {
            switch self {
            case .pageTitle, .kpi: return .bold
            case .sectionTitle, .cardTitle, .microBadge, .compactPageTitle: return .semibold
            case .control, .compactControl: return .medium
            case .pageSubtitle, .body, .meta: return .regular
            }
        }

        var design: Font.Design {
            self == .microBadge ? .monospaced : .default
        }

        /// Dynamic Type 的相对缩放基准
        var textStyle: UIFont.TextStyle {
            switch self {
            case .pageTitle, .kpi: return .largeTitle
            case .sectionTitle, .cardTitle, .compactPageTitle: return .headline
            case .body: return .body
            case .pageSubtitle, .control: return .subheadline
            case .compactControl, .meta: return .footnote
            case .microBadge: return .caption2
            }
        }
    }

    /// 基准字号（单测直接断言这张表，防止后续迭代把标题改小）
    static func baseSize(_ role: Role) -> CGFloat { role.baseSize }

    /// 按系统「文字大小」相对缩放后的实际字号
    static func size(_ role: Role) -> CGFloat {
        UIFontMetrics(forTextStyle: role.textStyle)
            .scaledValue(for: role.baseSize)
            .rounded()
    }

    static func font(_ role: Role, weight: Font.Weight? = nil) -> Font {
        let font = Font.system(size: size(role), weight: weight ?? role.weight, design: role.design)
        return role == .kpi ? font.monospacedDigit() : font
    }

    /// 圆润主题：标题 / 按钮 / 控件使用 SF Pro Rounded。
    /// 字号、字重、Dynamic Type 基准与 `font(_:)` 完全一致（`GMType` 标尺不动）；
    /// 中文仍回退到苹方，圆体只影响拉丁字母与数字。
    static func roundedFont(_ role: Role, weight: Font.Weight? = nil) -> Font {
        let font = Font.system(size: size(role), weight: weight ?? role.weight, design: .rounded)
        return role == .kpi ? font.monospacedDigit() : font
    }
}

extension Font {
    /// 页面主标题：30pt Bold（今天 / 探索 / 足迹）
    static var gmPageTitle: Font { GMType.roundedFont(.pageTitle) }
    /// 页头日期、天气与副标题说明：14pt Regular
    static var gmPageSubtitle: Font { GMType.font(.pageSubtitle) }
    /// 区块标题：17pt Semibold
    static var gmSection: Font { GMType.roundedFont(.sectionTitle) }
    /// 卡片 / 弹窗标题：16pt Semibold，永远 ≥ 正文
    static var gmCardTitle: Font { GMType.roundedFont(.cardTitle) }
    /// 正文、对话气泡、摘要、设置说明：15pt Regular
    static var gmBody: Font { GMType.font(.body) }
    /// 主按钮、分段控件、输入条：14pt Medium
    static var gmControl: Font { GMType.roundedFont(.control) }
    /// 卡片内紧凑短按钮：13pt Medium（绝不缩到 10–11pt）
    static var gmCompactControl: Font { GMType.roundedFont(.compactControl) }
    /// 来源、时间、次级元信息：13pt Regular
    static var gmMeta: Font { GMType.font(.meta) }
    /// 极短徽章（#01 / LIVE / TOP 1）：11pt Monospaced Semibold
    static var gmMicroBadge: Font { GMType.font(.microBadge) }
    /// KPI 数字：27pt Bold 等宽
    static var gmKPI: Font { GMType.roundedFont(.kpi) }
    /// 紧凑页头：20pt Semibold
    static var gmCompactPageTitle: Font { GMType.roundedFont(.compactPageTitle) }

    // 旧名字保留为别名，避免历史调用点零改动地跟上新标尺
    static var gmDisplay: Font { gmPageTitle }
    static var gmTitle: Font { gmCardTitle }
    /// 状态词：待机 / 聆听 / 思考 / 执行 / 说话
    static var gmStatus: Font { gmMicroBadge }

    /// 图标字形：图标不是文字，尺寸单独走这里，避免误用正文 / 标题字号
    static func gmIcon(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// 天气、股价那种大数字：默认 52pt，跟随系统文字大小一起缩放
struct ScaledHeroText: ViewModifier {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 52

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .bold, design: .rounded))
    }
}

extension View {
    func scaledHeroText() -> some View {
        modifier(ScaledHeroText())
    }

    /// 榜单名次、星数、价格、时间块统一走等宽数字
    func gmNumeric(_ size: CGFloat = 13, weight: Font.Weight = .semibold) -> some View {
        font(.gmNumeric(size, weight: weight))
    }
}

/// 外观偏好：默认跟随系统
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 苔原绿：中性绿灰画布 + 单一苔绿强调，明暗跟随系统。
/// 全部用同一组角色色派生，避免各页面自己调色。
enum Theme {
    // Theme 只做角色别名，实际色值统一维护在 Tundra / GlassSoft
    static let accent = Color(uiColor: .systemBlue)
    /// 强调文字：小号字、链接、涨星数字（在浅底 / 深底都 ≥ 4.5:1）
    static let accentText = Color(uiColor: .systemBlue)
    /// 强调浅底：选中态、徽标、胶囊底
    static let accentSoft = Color(uiColor: .systemBlue).opacity(0.1)
    /// 主按钮前景：浅色白字 / 深色 #0F1A14
    static let onAccent = Color.white
    static let accentAlt = GlassSoft.accent2
    static let accentDeep = GlassSoft.accentDeep
    static let journal = GlassSoft.journal
    static let warm = GlassSoft.journal
    /// 苔绿次级强调：图表 / 记忆分层
    static let indigo = GlassSoft.indigo
    /// 信号色：执行中 / 危险 / 删除（系统红）
    static let coral = GlassSoft.coral
    static let signal = GlassSoft.coral
    /// 危险语义文字：比系统红更深，保证正文 AA
    static let destructiveText = GlassSoft.destructiveText
    static let orange = GlassSoft.orange
    static let success = GlassSoft.success
    static let warning = GlassSoft.warning
    static let deepBlue = GlassSoft.deepBlue
    static let slate = GlassSoft.slate

    // 足迹卡片淡色（6 个低饱和 tint，按稳定哈希取用）
    static let tintMoss = GlassSoft.tintMoss
    static let tintCyan = GlassSoft.tintCyan
    static let tintMossYellow = GlassSoft.tintMossYellow
    static let tintWarmSand = GlassSoft.tintWarmSand
    static let tintMistBlue = GlassSoft.tintMistBlue
    static let tintGrayGreen = GlassSoft.tintGrayGreen

    static let bg = GlassSoft.base
    static let card = GlassSoft.cardOpaque
    static let cardHigh = GlassSoft.cardHigh
    static let stroke = GlassSoft.hair
    /// 不透明卡面（画布内容卡）
    static let surface = GlassSoft.surface
    static let surface2 = GlassSoft.surface2
    static let surface3 = GlassSoft.surface3
    static let line = GlassSoft.line

    static let textPrimary = GlassSoft.text
    static let secondaryText = GlassSoft.text2
    static let tertiaryText = GlassSoft.text3

    /// 彩色大卡 / 图片上的白字。只用于内容层（天气渐变、封面、照片蒙版），
    /// 普通页面文字一律走 textPrimary / secondaryText。
    static let onColorCard = Color.white
    static let cardShadow = GlassSoft.softShadow

    /// 用户消息气泡：中性绿灰实底（浅 #E7ECE7 / 深 #273029），强调绿不用于大面积气泡
    static let bubbleOutgoing = GlassSoft.bubbleUserFill
    static let bubbleOutgoingText = GlassSoft.bubbleUserText
    static let bubbleOutgoingMeta = GlassSoft.bubbleUserMetaText
    static let bubbleOutgoingLink = GlassSoft.bubbleUserLink
    /// 助手消息气泡：不透明卡片表面（浅 #FFFFFF / 深 #1D2420）+ 0.5pt 细描边。
    /// 用户气泡用 bubbleFill，助手用 surface，靠底色深浅 + 对齐方向区分。
    static let bubbleIncoming = GlassSoft.surface
    /// 黑胶盘面：唯一保留的「器物黑」，不参与主题色板
    static let vinyl = Color(red: 0.05, green: 0.055, blue: 0.07)

    static let surfaceWeatherTop = GlassSoft.weatherSurfaceTop
    static let surfaceWeatherBottom = GlassSoft.weatherSurfaceBottom
    static let surfaceStockTop = GlassSoft.stockSurfaceTop
    static let surfaceStockBottom = GlassSoft.stockSurfaceBottom

    // MARK: 收据 / 遮罩
    static let receiptBg = GlassSoft.receiptBg
    static let receiptText = GlassSoft.receiptText
    static let receiptUndo = GlassSoft.receiptUndo
    static let scrim = GlassSoft.scrim
    /// 用户自定义聊天背景图上的一层极淡压暗，只为保证文字可读；
    /// 这是内容层（照片）不是主题色板，故保持黑色半透明。
    static let photoScrim = Color.black.opacity(0.12)

    /// 主按钮渐变：苔绿深实底；浅色白字 ≥ 4.9:1，深色深字 ≥ 7.1:1
    static var gradient: LinearGradient { GlassSoft.selectionGradient }

    /// 选中 chip / 分段控件选中块
    static var selectionGradient: LinearGradient { GlassSoft.selectionGradient }

    /// 彩色大卡：苔绿 → 深苔绿，白字保持 AA
    static var cardGradient: LinearGradient {
        LinearGradient(
            colors: [accentAlt, accentDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// 足迹卡片底色：按卡片 id / 标题的稳定哈希取一个低饱和 tint。
/// FNV-1a 跨进程稳定，不依赖 Swift Hasher 的随机种子；不使用随机数或打乱。
enum FootprintTint {
    private static let tokens: [Color] = [
        Theme.tintMoss,
        Theme.tintCyan,
        Theme.tintMossYellow,
        Theme.tintWarmSand,
        Theme.tintMistBlue,
        Theme.tintGrayGreen
    ]

    static func index(for id: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int(hash % UInt64(tokens.count))
    }

    static func color(for id: String) -> Color {
        color(at: index(for: id))
    }

    static func color(at index: Int) -> Color {
        let count = tokens.count
        let normalized = ((index % count) + count) % count
        return tokens[normalized]
    }
}

struct AppBackground: View {
    var body: some View {
        Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
    }
}

struct CardStyle: ViewModifier {
    var padding: CGFloat
    var fill: Color
    var tint: Color? = nil
    var footprintTint: Color? = nil

    func body(content: Content) -> some View {
        // macOS：内容卡一律不透明、圆角收敛到 14；fill 保留在签名里以便旧调用点零改动
        content.opaqueCard(
            corner: GlassSoft.rLarge,
            padding: padding,
            tint: tint,
            footprintTint: footprintTint
        )
    }
}

/// 给卡片按钮一点按压反馈，滑动和点击更接近系统手感
struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .brightness(configuration.isPressed ? -0.02 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func card(
        padding: CGFloat = 16,
        tint: Color? = nil,
        footprintTint: Color? = nil
    ) -> some View {
        modifier(CardStyle(
            padding: padding,
            fill: Theme.card,
            tint: tint,
            footprintTint: footprintTint
        ))
    }

    func cardHigh(padding: CGFloat = 16) -> some View {
        modifier(CardStyle(padding: padding, fill: Theme.cardHigh))
    }
}