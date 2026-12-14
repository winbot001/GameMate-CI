import SwiftUI
import UIKit

/// 苔原绿主题的唯一色值来源。
///
/// 规则：
/// - 只在这里写十六进制色值；视图和组件一律通过 `Theme` / `GlassSoft` 的语义名取色。
/// - 浅色 / 深色两套 token 先落成 `Palette`，再由 `dynamic(_:_:)` 包成
///   `UIColor` 动态色；系统切换外观时由 UIKit 立即解析，不重启、不重建页面。
/// - 需要按 SwiftUI `colorScheme` 显式取色的组件使用 `palette(_:)`。
enum Tundra {
    struct Palette {
        // 表面
        let bg: Color
        let surface: Color
        let surface2: Color
        let surface3: Color
        let glassFill: Color
        let glassStrong: Color
        let glassBorder: Color
        /// 语音页的轻玻璃 / 描边（比浮层玻璃更透）
        let voiceGlass: Color
        let voiceStroke: Color
        let weatherTop: Color
        let weatherBottom: Color
        let stockTop: Color
        let stockBottom: Color

        // 文字与分隔线
        let textPrimary: Color
        let textSecondary: Color
        let textTertiary: Color
        let hair: Color
        let hairStrong: Color

        // 强调
        let accent: Color
        let accentText: Color
        let accentSoft: Color
        let accentDeep: Color
        let accentAlt: Color
        let onAccent: Color

        // 收据（撤销提示）
        let receiptBg: Color
        let receiptText: Color
        let receiptUndo: Color

        // 遮罩
        let scrim: Color

        // 用户 / 助手气泡
        let bubbleFill: Color
        let bubbleText: Color
        let bubbleMeta: Color
        let bubbleLink: Color
        let bubbleStroke: Color

        // 足迹卡片底色：全部从苔原绿家族派生，低饱和；透明度由卡片组件按明暗决定。
        let tintMoss: Color
        let tintCyan: Color
        let tintMossYellow: Color
        let tintWarmSand: Color
        let tintMistBlue: Color
        let tintGrayGreen: Color

        // 语义色
        let coral: Color
        let destructiveText: Color
        let success: Color
        let warning: Color
        let orange: Color
        let indigo: Color
        let slate: Color

        // 阴影（两层，透明度 ≤ 8%）
        let shadowSoft: Color
        let shadowOuter: Color
    }

    /// 十六进制 → sRGB 颜色。`hex(0x3C7D5E, alpha: 0.12)`。
    static func hex(_ value: UInt32, alpha: Double = 1) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: alpha
        )
    }

    // MARK: - 浅色

    static let light = Palette(
        bg: hex(0xF2F4F1),
        surface: hex(0xFFFFFF),
        surface2: hex(0xEFF3EF),
        surface3: hex(0xDCE3DC),
        glassFill: hex(0xFFFFFF, alpha: 0.72),
        glassStrong: hex(0xFFFFFF, alpha: 0.86),
        glassBorder: hex(0x000000, alpha: 0.08),
        voiceGlass: hex(0x000000, alpha: 0.055),
        voiceStroke: hex(0x000000, alpha: 0.08),
        weatherTop: hex(0xEDF4F0),
        weatherBottom: hex(0xDEEBE4),
        stockTop: hex(0xF1F3F0),
        stockBottom: hex(0xE3E8E4),

        textPrimary: hex(0x1A1F1B),
        textSecondary: hex(0x66706A),
        textTertiary: hex(0x616B65),
        hair: hex(0x1A1F1B, alpha: 0.10),
        hairStrong: hex(0x1A1F1B, alpha: 0.16),

        accent: hex(0x3C7D5E),
        accentText: hex(0x2E6B4E),
        accentSoft: hex(0x3C7D5E, alpha: 0.12),
        accentDeep: hex(0x2E6B4E),
        accentAlt: hex(0x5A9B7C),
        onAccent: hex(0xFFFFFF),

        receiptBg: hex(0x1A1F1B),
        receiptText: hex(0xF2F4F1),
        receiptUndo: hex(0x8FD3B2),

        scrim: hex(0x0A0E0B, alpha: 0.30),

        bubbleFill: hex(0xE7ECE7),
        bubbleText: hex(0x1A1F1B),
        bubbleMeta: hex(0x5E6862),
        bubbleLink: hex(0x2E6B4E),
        bubbleStroke: hex(0x1A1F1B, alpha: 0.10),

        tintMoss: hex(0x6D8F74),
        tintCyan: hex(0x5F8B86),
        tintMossYellow: hex(0x8D8B5F),
        tintWarmSand: hex(0x94836B),
        tintMistBlue: hex(0x6C8490),
        tintGrayGreen: hex(0x77847C),

        coral: hex(0xFF3B30),
        destructiveText: hex(0xC1121F),
        success: hex(0x167A42),
        warning: hex(0x8A5200),
        orange: hex(0x8A5200),
        indigo: hex(0x4E8C78),
        slate: hex(0x66706A),

        shadowSoft: hex(0x1A1F1B, alpha: 0.06),
        shadowOuter: hex(0x1A1F1B, alpha: 0.08)
    )

    // MARK: - 深色

    static let dark = Palette(
        bg: hex(0x121614),
        surface: hex(0x1D2420),
        surface2: hex(0x273029),
        surface3: hex(0x33403A),
        glassFill: hex(0x1D2420, alpha: 0.72),
        glassStrong: hex(0x1D2420, alpha: 0.86),
        glassBorder: hex(0xECF1ED, alpha: 0.12),
        voiceGlass: hex(0xFFFFFF, alpha: 0.10),
        voiceStroke: hex(0xFFFFFF, alpha: 0.14),
        weatherTop: hex(0x22302A),
        weatherBottom: hex(0x1A241F),
        stockTop: hex(0x262C28),
        stockBottom: hex(0x1C221E),

        textPrimary: hex(0xECF1ED),
        textSecondary: hex(0x9AA8A0),
        textTertiary: hex(0x8C9A92),
        hair: hex(0xECF1ED, alpha: 0.12),
        hairStrong: hex(0xECF1ED, alpha: 0.20),

        accent: hex(0x5FB48C),
        accentText: hex(0x8FD3B2),
        accentSoft: hex(0x5FB48C, alpha: 0.16),
        accentDeep: hex(0x4FA57F),
        accentAlt: hex(0x8FD3B2),
        onAccent: hex(0x0F1A14),

        receiptBg: hex(0xECF1ED),
        receiptText: hex(0x121614),
        receiptUndo: hex(0x1E6B4C),

        scrim: hex(0x0A0E0B, alpha: 0.45),

        bubbleFill: hex(0x273029),
        bubbleText: hex(0xECF1ED),
        bubbleMeta: hex(0x9AA8A0),
        bubbleLink: hex(0x8FD3B2),
        bubbleStroke: hex(0xECF1ED, alpha: 0.12),

        tintMoss: hex(0x8FB397),
        tintCyan: hex(0x86B5AF),
        tintMossYellow: hex(0xB5B27E),
        tintWarmSand: hex(0xBBA88B),
        tintMistBlue: hex(0x95ADB8),
        tintGrayGreen: hex(0x9FAEA4),

        coral: hex(0xFF453A),
        destructiveText: hex(0xFF6961),
        success: hex(0x4CD964),
        warning: hex(0xF0B45A),
        orange: hex(0xF0B45A),
        indigo: hex(0x6FBFA0),
        slate: hex(0x9AA8A0),

        shadowSoft: hex(0x000000, alpha: 0.06),
        shadowOuter: hex(0x000000, alpha: 0.08)
    )

    /// 按 SwiftUI 环境里的 `colorScheme` 取整套 token。
    static func palette(_ scheme: ColorScheme) -> Palette {
        scheme == .dark ? dark : light
    }

    /// 包成 UIKit 动态色：系统外观切换时立即解析，不需要视图重建。
    static func dynamic(_ light: Color, _ dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    static func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}