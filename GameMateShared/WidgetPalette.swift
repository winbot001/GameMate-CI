import SwiftUI

/// 小组件 / 锁屏 / 灵动岛的苔原绿配色。
///
/// 与主 App `Tundra` 同一套色值，但这里不能 import UIKit / 主 App 的 Theme
/// （Widget Extension 是独立进程），所以单独维护一份只读 token。
/// 明暗跟随系统：所有取色都显式传 `ColorScheme`，不在组件里读动态 UIColor。
enum WidgetPalette {
    struct Tokens {
        let background: Color
        let surface: Color
        let surface2: Color
        let hair: Color
        let textPrimary: Color
        let textSecondary: Color
        let textTertiary: Color
        let accent: Color
        let accentText: Color
        let accentSoft: Color
        let onAccent: Color
        let quietDot: Color
        let phaseDot: Color
    }

    static func tokens(_ scheme: ColorScheme) -> Tokens {
        scheme == .dark ? dark : light
    }

    static let light = Tokens(
        background: hex(0xF2F4F1),
        surface: hex(0xFFFFFF),
        surface2: hex(0xEFF3EF),
        hair: hex(0x1A1F1B, alpha: 0.10),
        textPrimary: hex(0x1A1F1B),
        textSecondary: hex(0x66706A),
        textTertiary: hex(0x616B65),
        accent: hex(0x3C7D5E),
        accentText: hex(0x2E6B4E),
        accentSoft: hex(0x3C7D5E, alpha: 0.12),
        onAccent: hex(0xFFFFFF),
        quietDot: hex(0x8C9A92),
        phaseDot: hex(0x3C7D5E)
    )

    static let dark = Tokens(
        background: hex(0x121614),
        surface: hex(0x1D2420),
        surface2: hex(0x273029),
        hair: hex(0xECF1ED, alpha: 0.12),
        textPrimary: hex(0xECF1ED),
        textSecondary: hex(0x9AA8A0),
        textTertiary: hex(0x8C9A92),
        accent: hex(0x5FB48C),
        accentText: hex(0x8FD3B2),
        accentSoft: hex(0x5FB48C, alpha: 0.16),
        onAccent: hex(0x0F1A14),
        quietDot: hex(0x5C6A62),
        phaseDot: hex(0x5FB48C)
    )

    static func hex(_ value: UInt32, alpha: Double = 1) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// 深夜状态点：低对比、不刺眼。
    static func dotColor(_ period: WidgetTimePeriod, tokens: Tokens) -> Color {
        period.isQuiet ? tokens.quietDot : tokens.phaseDot
    }
}