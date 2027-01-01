//  GlassSoftUI.swift
//  GameMate · 玻璃 + Soft UI 参考实现
//
//  定位：可直接拖进 Xcode target 的「新增文件」，全部使用新命名，
//        不会与现有 Theme / CardStyle / AppBackground / GroupCard 冲突。
//  用法：先在 Xcode 编译通过，再按 IMPLEMENTATION.md 的 Phase 1~3
//        把现有 CardStyle、AppBackground、SegmentedBar 等改成调用这里的组件。
//
//  ⚠️ 当前环境无 Swift 工具链，本文件未经过编译验证。
//     需在 Xcode 15+ / iOS 17 真机编译并逐屏目视校准。
//  ⚠️ SwiftUI 的 Material 无法复刻 CSS 的 blur(24px) saturate(180%)
//     （模糊半径与饱和度由系统固定），本实现追求的是「视觉等效」。

import SwiftUI
import UIKit

// MARK: - 01 · 设计 Token
// 对齐 design/gamemate-ui-all.html 的 :root 与 [data-theme="dark"]

enum GlassSoft {
    /// 色板变更时递增，避免背景底图继续命中旧缓存
    static let paletteVersion = "2026-12-11-tundra-1"

    /// 仅用于底图渲染 / 白色高光这类非主题色；设计色值一律走 `Tundra`。
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    /// 动态色跟随系统外观（window / trait）。视图里的外观分支统一走
    /// `Tundra.palette(scheme)`，两条路径都指向同一套苔原绿 token。
    static func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    // MARK: 苔原绿 · 基础表面
    // 浅色 #F2F4F1 画布 + 纯白卡片；深色 #121614 画布 + #1D2420 卡片。
    // 常规画布卡片一律不透明；毛玻璃（Vibrancy）只留给浮层。

    static let base        = Tundra.dynamic(Tundra.light.bg, Tundra.dark.bg)
    /// 画布卡面
    static let surface     = Tundra.dynamic(Tundra.light.surface, Tundra.dark.surface)
    /// 次级表面：输入框、内嵌区、气泡
    static let surface2    = Tundra.dynamic(Tundra.light.surface2, Tundra.dark.surface2)
    /// 更深一层的内嵌表面：轨道、进度底
    static let surface3    = Tundra.dynamic(Tundra.light.surface3, Tundra.dark.surface3)
    /// 细描边：浅色 rgba(26,31,27,0.10)，深色 rgba(236,241,237,0.12)
    static let line        = Tundra.dynamic(Tundra.light.hair, Tundra.dark.hair)

    // 毛玻璃：只允许用在浮层（Spotlight AI Dock / 3 段 Dock / AI 简报卡 / Ask 面板 / Toast）
    static let glassFill   = Tundra.dynamic(Tundra.light.glassFill, Tundra.dark.glassFill)
    static let glassStrong = Tundra.dynamic(Tundra.light.glassStrong, Tundra.dark.glassStrong)
    static let glassBorder = Tundra.dynamic(Tundra.light.glassBorder, Tundra.dark.glassBorder)
    static let hair        = line

    /// 主按钮 / 选中块：苔原绿实底。浅色配白字 ≥ 4.9:1，
    /// 深色配 #0F1A14 深字 ≥ 7.1:1。
    static let selectionStart = Tundra.dynamic(Tundra.light.accent, Tundra.dark.accent)
    static let selectionEnd   = Tundra.dynamic(Tundra.light.accentDeep, Tundra.dark.accentDeep)
    static var selectionGradient: LinearGradient {
        LinearGradient(
            colors: [selectionStart, selectionEnd],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    // 关键组件按 SwiftUI 的 colorScheme 显式取色，避免 UIColor 动态色在窗口
    // overrideUserInterfaceStyle 切换时解析成另一套值，出现浅色页面配深色玻璃。
    static func glassFillColor(_ scheme: ColorScheme, strong: Bool = false) -> Color {
        let palette = Tundra.palette(scheme)
        return strong ? palette.glassStrong : palette.glassFill
    }

    static func glassBorderColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).glassBorder
    }

    static func cardOpaqueColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).surface
    }

    /// 不透明卡面底色：浅色纯白 / 深色 #1D2420
    static func surfaceUIColor(_ scheme: ColorScheme) -> UIColor {
        UIColor(Tundra.palette(scheme).surface)
    }

    static func surfaceColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).surface
    }

    static func surface2Color(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).surface2
    }

    static func lineColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).hair
    }

    static func textColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).textPrimary
    }

    static func text2Color(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).textSecondary
    }

    /// 语音页轻玻璃 / 描边
    static func voiceGlassColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).voiceGlass
    }

    static func voiceStrokeColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).voiceStroke
    }

    /// 「降低透明度」开启后的不透明替代色
    static let cardOpaque  = Tundra.dynamic(Tundra.light.surface, Tundra.dark.surface)
    /// 比 cardOpaque 略高一层的不透明卡片，用于输入框/占位等
    static let cardHigh   = Tundra.dynamic(Tundra.light.surface2, Tundra.dark.surface2)

    // 彩色大卡专用底色：保持不透明，只做苔原绿 / 中性区分
    static let weatherSurfaceTop    = Tundra.dynamic(Tundra.light.weatherTop, Tundra.dark.weatherTop)
    static let weatherSurfaceBottom = Tundra.dynamic(Tundra.light.weatherBottom, Tundra.dark.weatherBottom)
    static let stockSurfaceTop      = Tundra.dynamic(Tundra.light.stockTop, Tundra.dark.stockTop)
    static let stockSurfaceBottom   = Tundra.dynamic(Tundra.light.stockBottom, Tundra.dark.stockBottom)

    // 文字：主色 #1A1F1B / #ECF1ED，次级 #66706A / #9AA8A0
    static let text  = Tundra.dynamic(Tundra.light.textPrimary, Tundra.dark.textPrimary)
    static let text2 = Tundra.dynamic(Tundra.light.textSecondary, Tundra.dark.textSecondary)
    static let text3 = Tundra.dynamic(Tundra.light.textTertiary, Tundra.dark.textTertiary)

    // MARK: 用户消息气泡 · 中性绿灰
    // 主人原话：「我的消息气泡是蓝色的，换个颜色，蓝色太扎眼了」。
    // 苔原绿主题下强调色只留给「可点 / AI」，用户气泡保持中性表面：
    // 浅色 #E7ECE7 / 深色 #273029；正文、13pt meta 与链接在两种底色上全部 ≥ 4.5:1。
    static func bubbleUserFillUIColor(_ scheme: ColorScheme) -> UIColor {
        UIColor(Tundra.palette(scheme).bubbleFill)
    }

    static func bubbleUserTextUIColor(_ scheme: ColorScheme) -> UIColor {
        UIColor(Tundra.palette(scheme).bubbleText)
    }

    /// 气泡下方的时间 / 状态：灰底与画布上都 ≥ 4.5:1
    static func bubbleUserMetaUIColor(_ scheme: ColorScheme) -> UIColor {
        UIColor(Tundra.palette(scheme).bubbleMeta)
    }

    /// 灰底上的链接：跟随苔原绿强调文字色
    static func bubbleUserLinkUIColor(_ scheme: ColorScheme) -> UIColor {
        UIColor(Tundra.palette(scheme).bubbleLink)
    }

    static func bubbleUserFillColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).bubbleFill
    }

    static func bubbleUserTextColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).bubbleText
    }

    static func bubbleUserMetaColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).bubbleMeta
    }

    static func bubbleUserLinkColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).bubbleLink
    }

    /// 中性气泡的边界：只用 0.5pt 细边，不再叠渐变 / 重阴影
    static func bubbleUserStrokeColor(_ scheme: ColorScheme) -> Color {
        Tundra.palette(scheme).bubbleStroke
    }

    static let bubbleUserFill = Tundra.dynamic(Tundra.light.bubbleFill, Tundra.dark.bubbleFill)
    static let bubbleUserText = Tundra.dynamic(Tundra.light.bubbleText, Tundra.dark.bubbleText)
    static let bubbleUserMetaText = Tundra.dynamic(Tundra.light.bubbleMeta, Tundra.dark.bubbleMeta)
    static let bubbleUserLink = Tundra.dynamic(Tundra.light.bubbleLink, Tundra.dark.bubbleLink)

    // 语义色：强调只用苔原绿，删除等危险语义保持系统红
    static let accent    = Tundra.dynamic(Tundra.light.accent, Tundra.dark.accent)
    static let accent2   = Tundra.dynamic(Tundra.light.accentAlt, Tundra.dark.accentAlt)
    /// 选中态 / 渐变收口的深底色
    static let accentDeep = Tundra.dynamic(Tundra.light.accentDeep, Tundra.dark.accentDeep)
    /// 强调文字：小号字、链接、涨星数字
    static let accentText = Tundra.dynamic(Tundra.light.accentText, Tundra.dark.accentText)
    /// 强调浅底：选中态、徽标、胶囊底
    static let accentSoft = Tundra.dynamic(Tundra.light.accentSoft, Tundra.dark.accentSoft)
    /// 主按钮前景：浅色白字 / 深色 #0F1A14
    static let onAccent = Tundra.dynamic(Tundra.light.onAccent, Tundra.dark.onAccent)
    static let peach     = Tundra.dynamic(Tundra.light.warning, Tundra.dark.warning)
    static let gold      = Tundra.dynamic(Tundra.light.warning, Tundra.dark.warning)
    /// 暖色：日记 / 摘抄强调，跟随唯一强调色
    static let journal   = accentText
    /// 信号色：执行中 / 危险 / 删除（系统红）
    static let coral     = Tundra.dynamic(Tundra.light.coral, Tundra.dark.coral)
    /// 危险语义文字：系统红在浅底上不足 4.5:1，文字单独用更深的红
    static let destructiveText = Tundra.dynamic(Tundra.light.destructiveText, Tundra.dark.destructiveText)
    static let orange    = Tundra.dynamic(Tundra.light.orange, Tundra.dark.orange)
    /// 语义绿：完成 / 已保存
    static let success   = Tundra.dynamic(Tundra.light.success, Tundra.dark.success)
    /// 警告：琥珀
    static let warning   = Tundra.dynamic(Tundra.light.warning, Tundra.dark.warning)
    /// 次级强调：图表 / 记忆分层，仍在苔原绿色相内
    static let indigo    = Tundra.dynamic(Tundra.light.indigo, Tundra.dark.indigo)
    static let deepBlue  = indigo
    static let slate     = Tundra.dynamic(Tundra.light.slate, Tundra.dark.slate)
    // 足迹卡片淡色：只做底色倾向，文字 / 图标仍走原语义色。
    static let tintMoss       = Tundra.dynamic(Tundra.light.tintMoss, Tundra.dark.tintMoss)
    static let tintCyan       = Tundra.dynamic(Tundra.light.tintCyan, Tundra.dark.tintCyan)
    static let tintMossYellow = Tundra.dynamic(Tundra.light.tintMossYellow, Tundra.dark.tintMossYellow)
    static let tintWarmSand   = Tundra.dynamic(Tundra.light.tintWarmSand, Tundra.dark.tintWarmSand)
    static let tintMistBlue   = Tundra.dynamic(Tundra.light.tintMistBlue, Tundra.dark.tintMistBlue)
    static let tintGrayGreen  = Tundra.dynamic(Tundra.light.tintGrayGreen, Tundra.dark.tintGrayGreen)
    static let up        = coral     // 红涨
    static let down      = success   // 绿跌
    /// 数据语义色单独命名，避免和装饰色混用
    static let dataUp    = up
    static let dataDown  = down

    // MARK: 收据 / 撤销提示
    // 浅色深底浅字，深色反转为浅底深字；「撤销」在两种底色上都 ≥ 4.5:1。
    static let receiptBg   = Tundra.dynamic(Tundra.light.receiptBg, Tundra.dark.receiptBg)
    static let receiptText = Tundra.dynamic(Tundra.light.receiptText, Tundra.dark.receiptText)
    static let receiptUndo = Tundra.dynamic(Tundra.light.receiptUndo, Tundra.dark.receiptUndo)

    /// 半透明遮罩：Ask 层 / 图片信息层
    static let scrim = Tundra.dynamic(Tundra.light.scrim, Tundra.dark.scrim)

    // 阴影：两层叠加，颜色透明度不超过 8%
    static let outerShadow  = Tundra.dynamic(Tundra.light.shadowOuter, Tundra.dark.shadowOuter)
    static let softShadow   = Tundra.dynamic(Tundra.light.shadowSoft, Tundra.dark.shadowSoft)
    static let insetShadow  = Tundra.dynamic(Tundra.light.shadowSoft, Tundra.dark.shadowOuter)
    static let topHighlight = dynamic(rgb(255, 255, 255, 0.55), rgb(255, 255, 255, 0.08))

    // 尺度：卡片 20，内层元素 14，胶囊 / Dock 全圆角，浮层 30
    static let rSmall: CGFloat = 14
    static let rMedium: CGFloat = 14
    static let rLarge: CGFloat = 20
    static let rCard: CGFloat = 20
    static let rSheet: CGFloat = 30
    static let rBar: CGFloat = 999
    static let rDock: CGFloat = 999
    /// 0.5pt 内高光
    static let hairline: CGFloat = 0.5
}

extension Animation {
    /// 对应 CSS cubic-bezier(.22, 1, .36, 1)
    static let gmGlass: Animation = .spring(response: 0.32, dampingFraction: 0.86)
    static let gmFast: Animation = .easeOut(duration: 0.15)
}

extension Font {
    /// 设计稿的大数字用 250 字重；SwiftUI 用 thin + monospacedDigit
    static func gmHero(_ size: CGFloat = 52) -> Font {
        .system(size: size, weight: .thin, design: .rounded)
    }

    /// 诗文用宋体衬线，注意要在真机上确认字体名可用
    static func gmSerif(_ size: CGFloat = 17) -> Font {
        .custom("Songti SC", size: size)
    }

    /// 等宽数字：榜单名次、星数、时间块、价格（圆润主题下用 Rounded 数字）
    static func gmNumeric(_ size: CGFloat = 13, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    /// 等宽标签：状态词（待机 / 执行中 / 已完成）
    static func gmMono(_ size: CGFloat = 11, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - 02 · 极光底
// CSS 是 4 个「椭圆」radial-gradient；SwiftUI 的 RadialGradient 只能画正圆，
// 因此用 CGContext.scaleBy 把正圆压成椭圆，一次性预渲染成底图（滚动零开销）。

enum Aurora {
    private struct Blob {
        let color: UIColor
        let center: CGPoint      // 0...1，相对宽高
        let radius: CGSize       // 0...1，相对宽高
        let fadeAt: CGFloat      // 颜色在此处衰减到透明
    }

    private static func blob(
        _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat,
        _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ fade: CGFloat
    ) -> Blob {
        Blob(
            color: UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a),
            center: CGPoint(x: x, y: y),
            radius: CGSize(width: rx, height: ry),
            fadeAt: fade
        )
    }

    private static var cache: [String: UIImage] = [:]

    /// 背景只按这个固定尺寸渲染一次，视图尺寸变化交给 Image 缩放。
    /// 之前按 GeometryReader 的实时尺寸生成，sheet 拖动改变高度时每帧都要
    /// 重画整张位图（含 4 个径向渐变），个股弹窗上拉/下拉会明显卡顿。
    static let referenceSize = CGSize(width: 430, height: 932)

    static func image(size: CGSize, dark: Bool) -> UIImage {
        let w = max(size.width, 1), h = max(size.height, 1)
        let key = "\(Int(w))x\(Int(h))-\(dark ? "d" : "l")-\(GlassSoft.paletteVersion)"
        if let hit = cache[key] { return hit }

        // 苔原绿：画布几乎是纯色，只在顶部留一层极淡的苔绿氛围光
        let blobs: [Blob] = dark
            ? [
                blob(95, 180, 140, 0.10, 0.10, 0.02, 0.62, 0.34, 0.52),
                blob(78, 140, 110, 0.06, 0.92, 0.06, 0.42, 0.26, 0.50)
            ]
            : [
                blob(60, 125, 94, 0.08, 0.10, 0.02, 0.62, 0.34, 0.52),
                blob(78, 140, 110, 0.04, 0.92, 0.06, 0.42, 0.26, 0.50)
            ]

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: w, height: h), format: format
        ).image { context in
            let cg = context.cgContext
            let base = UIColor(dark ? Tundra.dark.bg : Tundra.light.bg)
            base.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

            for b in blobs {
                let cx = b.center.x * w, cy = b.center.y * h
                let rx = max(b.radius.width * w, 1)
                let ry = max(b.radius.height * h, 1)

                cg.saveGState()
                cg.translateBy(x: cx, y: cy)
                cg.scaleBy(x: 1, y: ry / rx)

                let colors = [
                    b.color.cgColor,
                    b.color.withAlphaComponent(0).cgColor,
                    UIColor.clear.cgColor
                ] as CFArray
                var locations: [CGFloat] = [0, b.fadeAt, 1]
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors,
                    locations: &locations
                ) {
                    cg.drawRadialGradient(
                        gradient,
                        startCenter: .zero, startRadius: 0,
                        endCenter: .zero, endRadius: rx,
                        options: [.drawsAfterEndLocation]
                    )
                }
                cg.restoreGState()
            }
        }

        cache[key] = image
        return image
    }
}

/// 替换 AppBackground 用。用法保持 `.background(AuroraBackground())` 不变。
struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: Aurora.image(size: Aurora.referenceSize, dark: scheme == .dark))
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
        .ignoresSafeArea()
    }
}

// MARK: - 03 · 材质层

/// 内阴影近似：CSS 的 inset box-shadow 在 SwiftUI 没有原生对应。
/// 做法：给 shape 描一圈粗边 → 加外投影 → clip 回 shape 内部，
/// 只剩下「向内的暗边」。真机上按卡片大小微调 lineWidth / radius。
private struct InnerShadow<S: Shape>: ViewModifier {
    let shape: S
    let color: Color
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat

    func body(content: Content) -> some View {
        content.overlay(
            shape.stroke(color, lineWidth: radius * 1.6)
                .shadow(color: color, radius: radius, x: x, y: y)
                .clipShape(shape)
                .allowsHitTesting(false)
        )
    }
}

private struct GlassBase<S: Shape>: View {
    let shape: S
    let reduceTransparency: Bool
    let scheme: ColorScheme

    var body: some View {
        Group {
            if reduceTransparency {
                shape.fill(GlassSoft.cardOpaqueColor(scheme))
            } else {
                shape.fill(GlassSoft.glassFillColor(scheme, strong: true))
            }
        }
    }
}

// MARK: - 04 · 三大组件 Modifier

/// 内容使用实色表面，滚动时只合成边框与语义色。
struct GlassCard: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var corner: CGFloat = GlassSoft.rCard
    var padding: CGFloat = 16
    var tint: Color? = nil
    /// 足迹页专用的低饱和底色倾向：浅色约 6%，深色约 12%。
    var footprintTint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(GlassSoft.cardOpaqueColor(scheme))
                    if let tint { shape.fill(tint.opacity(0.08)) }
                    if let footprintTint {
                        shape.fill(footprintTint.opacity(scheme == .dark ? 0.12 : 0.06))
                    }
                }
            }
            .overlay {
                let border = contrast == .increased
                    ? GlassSoft.textColor(scheme).opacity(0.35)
                    : (tint?.opacity(0.30) ?? GlassSoft.glassBorderColor(scheme))
                shape.strokeBorder(border, lineWidth: contrast == .increased ? 1.5 : GlassSoft.hairline)
            }
    }
}

/// 列表行用的轻量玻璃：半透明填充 + 描边 + 轻投影，不叠 Material。
/// 长列表里重复行如果用真玻璃，会成倍增加合成层，影响滚动帧率。
struct GlassRow: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var corner: CGFloat = GlassSoft.rMedium
    var padding: CGFloat = 12
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(reduceTransparency ? GlassSoft.cardOpaqueColor(scheme) : GlassSoft.glassFillColor(scheme, strong: true))
                    if let tint { shape.fill(tint.opacity(0.08)) }
                }
            }
            .overlay {
                let border = contrast == .increased
                    ? GlassSoft.textColor(scheme).opacity(0.35)
                    : (tint?.opacity(0.30) ?? GlassSoft.glassBorderColor(scheme))
                shape.strokeBorder(border, lineWidth: contrast == .increased ? 1.5 : 1)
            }
            .shadow(color: GlassSoft.softShadow, radius: 8, x: 0, y: 3)
            .shadow(color: GlassSoft.outerShadow, radius: 2, x: 0, y: 1)
    }
}

/// Soft UI 外凸控件：chip / 圆形图标按钮 / 分段控件选中块 / 主按钮
struct SoftControl<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    let shape: S

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    GlassBase(shape: shape, reduceTransparency: reduceTransparency, scheme: scheme)
                        .shadow(color: GlassSoft.softShadow, radius: 10, x: 0, y: 4)
                        .shadow(color: GlassSoft.outerShadow, radius: 4, x: 0, y: 1)
                    shape.fill(reduceTransparency ? Color.clear : GlassSoft.glassFillColor(scheme, strong: true).opacity(0.55))
                }
            }
            .overlay { shape.strokeBorder(GlassSoft.glassBorderColor(scheme), lineWidth: 1) }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [GlassSoft.topHighlight, .clear],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
    }
}

/// Soft UI 内凹控件：输入框 / 分段控件轨道 / 开关轨道 / 勾选圈
struct SoftInset<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    let shape: S

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(reduceTransparency ? GlassSoft.cardOpaqueColor(scheme) : GlassSoft.glassFillColor(scheme))
                    // 只留很轻的内凹，避免小输入框被阴影压成深灰
                    if !reduceTransparency {
                        shape.fill(Color.black.opacity(scheme == .dark ? 0.06 : 0.02))
                    }
                }
            }
            .overlay { shape.strokeBorder(GlassSoft.glassBorderColor(scheme), lineWidth: 1) }
            .modifier(
                InnerShadow(
                    shape: shape,
                    color: Color.black.opacity(scheme == .dark ? 0.06 : 0.04),
                    radius: 2.5, x: 1, y: 2
                )
            )
    }
}

/// macOS 画布卡面：不透明表面 + 0.5pt 细描边 + 顶部 0.5pt 内高光 + 很浅的投影。
/// 规则：常规内容卡一律用它；毛玻璃只留浮层（Spotlight Dock / 3 段 Dock / AI 简报 / Ask / Toast）。
struct OpaqueCard: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var corner: CGFloat = GlassSoft.rLarge
    var padding: CGFloat = 16
    var tint: Color? = nil
    /// 足迹页专用的低饱和底色倾向：浅色约 6%，深色约 12%。
    var footprintTint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(GlassSoft.surfaceColor(scheme))
                    if let tint { shape.fill(tint.opacity(0.05)) }
                    if let footprintTint {
                        shape.fill(footprintTint.opacity(scheme == .dark ? 0.12 : 0.06))
                    }
                }
            }
            .overlay {
                let border = contrast == .increased
                    ? GlassSoft.textColor(scheme).opacity(0.35)
                    : (tint?.opacity(0.22) ?? GlassSoft.lineColor(scheme))
                shape.strokeBorder(border, lineWidth: contrast == .increased ? 1.5 : GlassSoft.hairline)
            }
            .overlay {
                // 顶部 0.5pt 内高光：macOS 卡片的那道细亮边
                shape.strokeBorder(
                    LinearGradient(
                        colors: [GlassSoft.topHighlight.opacity(0.55), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: GlassSoft.hairline
                )
                .allowsHitTesting(false)
            }
            // 滚动区里的卡片只用极轻的两层投影：0.5pt 描边才是主轮廓，
            // 大半径实时阴影会让长列表在真机上掉帧。
            .shadow(color: GlassSoft.softShadow, radius: 4, x: 0, y: 1)
            .shadow(color: GlassSoft.outerShadow, radius: 12, x: 0, y: 5)
    }
}

/// 纯玻璃胶囊：不叠 Material，颜色更接近 HTML 的 --glass
struct GlassPill: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = Capsule()
        return content
            .background {
                ZStack {
                    shape.fill(reduceTransparency ? GlassSoft.cardOpaqueColor(scheme) : GlassSoft.glassFillColor(scheme))
                    if let tint { shape.fill(tint.opacity(0.08)) }
                }
            }
            .overlay {
                shape.strokeBorder(tint?.opacity(0.30) ?? GlassSoft.glassBorderColor(scheme), lineWidth: 1)
            }
            .shadow(color: GlassSoft.softShadow, radius: 6, x: 0, y: 2)
            .shadow(color: GlassSoft.outerShadow, radius: 2, x: 0, y: 1)
    }
}

extension View {
    /// 画布内容卡：不透明表面（默认）。浮层才用 glassCard。
    func opaqueCard(
        corner: CGFloat = GlassSoft.rLarge,
        padding: CGFloat = 16,
        tint: Color? = nil,
        footprintTint: Color? = nil
    ) -> some View {
        modifier(OpaqueCard(corner: corner, padding: padding, tint: tint, footprintTint: footprintTint))
    }

    func glassPill(tint: Color? = nil) -> some View {
        modifier(GlassPill(tint: tint))
    }

    func glassCard(
        corner: CGFloat = GlassSoft.rCard,
        padding: CGFloat = 18,
        tint: Color? = nil,
        footprintTint: Color? = nil
    ) -> some View {
        modifier(GlassCard(corner: corner, padding: padding, tint: tint, footprintTint: footprintTint))
    }

    func softControl<S: InsettableShape>(in shape: S) -> some View {
        modifier(SoftControl(shape: shape))
    }

    func softInset<S: InsettableShape>(in shape: S) -> some View {
        modifier(SoftInset(shape: shape))
    }

    func glassRow(
        padding: CGFloat = 12,
        corner: CGFloat = GlassSoft.rMedium,
        tint: Color? = nil
    ) -> some View {
        modifier(GlassRow(corner: corner, padding: padding, tint: tint))
    }

    func softCapsule() -> some View { softControl(in: Capsule()) }
    func insetCapsule() -> some View { softInset(in: Capsule()) }
}

/*  ──────────────────────────────────────────────────────────────
    接入示例 1 · 改 Core/Theme.swift 的 CardStyle（一处改动覆盖 39 个 .card()）

        struct CardStyle: ViewModifier {
            var padding: CGFloat
            var tint: Color? = nil
            func body(content: Content) -> some View {
                content.glassCard(padding: padding, tint: tint)
            }
        }

    接入示例 2 · 改 Core/Theme.swift 的 AppBackground

        struct AppBackground: View {
            var body: some View { AuroraBackground() }
        }

    接入示例 3 · 改 Core/DesignSystem.swift 的 SegmentedBar 轨道

        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        // 选中块改为：
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))

    ⚠️ 彩色大卡（天气、行情、六色资讯卡）不要整卡套玻璃：
       半透明叠在彩色渐变上会让白字对比度掉到 AA 以下。
       保留不透明渐变，只在卡内的小标签 / 按钮上用玻璃。
    ──────────────────────────────────────────────────────────────  */
