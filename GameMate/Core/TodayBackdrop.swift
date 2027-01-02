import UIKit
import CoreGraphics

/// 今天页整屏背景素材解析：优先使用资源目录里的多时段整图。
///
/// 三套 imageset 位于 `GameMate/Assets.xcassets/TodayMorning|TodayNoon|TodayEvening.imageset`，
/// 每个都带 Any（浅色）与 Dark（深色）两套 1206 × 2622 px 整图，由
/// `tools/render_today_backdrops.py` 生成；缺图时返回 nil，走 `TodayBackdropTone` 程序化降级。
enum TodayPeriodAsset {
    static func image(for period: TodayPeriod, dark: Bool, bundle: Bundle = .main) -> UIImage? {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        return UIImage(named: period.assetName, in: bundle, compatibleWith: traits)
    }
}

/// 程序化降级背景的时段配色（与 `MistBackdropRenderer` 的远山 / 湖面结构配套）。
/// 正常运行时今天页会优先命中上面的整图素材；只有资源缺失时才用这里的
/// 天空 / 日光 / 湖面配色 + 时段色调遮罩兜底。
struct TodayBackdropTone {
    let sky: [UIColor]
    let lake: [UIColor]
    let sunColor: UIColor
    let sunGlow: UIColor
    let reflection: UIColor
    /// 1000 × 2000 舞台坐标里的太阳位置
    let sunCenter: CGPoint
    let sunRadius: CGFloat
    let sunGlowRadius: CGFloat
    /// 时段色调遮罩（从上到下）
    let washTop: UIColor
    let washBottom: UIColor

    static let skyLocations: [CGFloat] = [0, 0.5, 1]

    static func tone(for period: TodayPeriod?, dark: Bool) -> TodayBackdropTone {
        guard let period else { return legacy(dark: dark) }
        switch (period, dark) {
        case (.morning, false):
            return TodayBackdropTone(
                sky: [c(0xB7DDEC), c(0xFFE5C6), c(0xF7B795)],
                lake: [c(0x7BA1B3), c(0xCBE0E2), c(0x7CA0B2)],
                sunColor: c(0xFFF6DD),
                sunGlow: c(0xFFD29A),
                reflection: c(0xFFE8C2),
                sunCenter: CGPoint(x: 744, y: 536),
                sunRadius: 50,
                sunGlowRadius: 340,
                washTop: c(0xFFEBD1, 0.16),
                washBottom: c(0xFFD4B3, 0.08)
            )
        case (.morning, true):
            return TodayBackdropTone(
                sky: [c(0x0F2543), c(0x3A5F86), c(0xB88CA8)],
                lake: [c(0x65879B), c(0xAFC9D2), c(0x618298)],
                sunColor: c(0xFFF4DE),
                sunGlow: c(0xFFC9A0),
                reflection: c(0xFFE3C4),
                sunCenter: CGPoint(x: 744, y: 536),
                sunRadius: 50,
                sunGlowRadius: 340,
                washTop: c(0xFFB9A6, 0.10),
                washBottom: c(0x14264A, 0.10)
            )
        case (.noon, false):
            return TodayBackdropTone(
                sky: [c(0x9DD3EE), c(0xDAEDF8), c(0xF1F6EA)],
                lake: [c(0x77AEC8), c(0xD0E7EE), c(0x7BA7BE)],
                sunColor: c(0xFFFFFF),
                sunGlow: c(0xFFF6CC),
                reflection: c(0xFFFFFF),
                sunCenter: CGPoint(x: 766, y: 356),
                sunRadius: 44,
                sunGlowRadius: 300,
                washTop: c(0xD2EFFF, 0.18),
                washBottom: c(0xFFFFFF, 0.05)
            )
        case (.noon, true):
            return TodayBackdropTone(
                sky: [c(0x123A62), c(0x2C6A9A), c(0x8BC2DE)],
                lake: [c(0x3A7194), c(0x8BC0D2), c(0x386A88)],
                sunColor: c(0xFFFEF8),
                sunGlow: c(0xFFF1C4),
                reflection: c(0xFFF8E0),
                sunCenter: CGPoint(x: 766, y: 356),
                sunRadius: 44,
                sunGlowRadius: 300,
                washTop: c(0x9FE0FF, 0.10),
                washBottom: c(0x0C2846, 0.08)
            )
        case (.evening, false):
            return TodayBackdropTone(
                sky: [c(0x9AB2D8), c(0xFFD6AB), c(0xEA8864)],
                lake: [c(0x7597A9), c(0xC6D5D2), c(0x7395A9)],
                sunColor: c(0xFFF2CE),
                sunGlow: c(0xFFBE70),
                reflection: c(0xFFDDA8),
                sunCenter: CGPoint(x: 752, y: 500),
                sunRadius: 56,
                sunGlowRadius: 340,
                washTop: c(0x2D4278, 0.12),
                washBottom: c(0xFF8B5E, 0.10)
            )
        case (.evening, true):
            return TodayBackdropTone(
                sky: [c(0x0C1D38), c(0x334E7C), c(0xC8838B)],
                lake: [c(0x6889A0), c(0xB2C8D0), c(0x65869C)],
                sunColor: c(0xFFF3D6),
                sunGlow: c(0xFFC277),
                reflection: c(0xFFE7BB),
                sunCenter: CGPoint(x: 752, y: 500),
                sunRadius: 56,
                sunGlowRadius: 340,
                washTop: c(0x2A3278, 0.12),
                washBottom: c(0xFF8558, 0.08)
            )
        }
    }

    /// 未指定时段（探索 / 足迹 / 鲸 / 黑胶等页面的柔焦背景）保持原 Mist 山景配色不变。
    private static func legacy(dark: Bool) -> TodayBackdropTone {
        TodayBackdropTone(
            sky: dark
                ? [c(0x10223D), c(0x365981), c(0xCE8E93)]
                : [c(0xB5D7E5), c(0xFFDCAD), c(0xEF956D)],
            lake: [c(0x7597A9), c(0xC0D7DA), c(0x7395A9)],
            sunColor: c(dark ? 0xFFF7DE : 0xFFF8D8),
            sunGlow: c(0xFFF5C6),
            reflection: c(0xFFE7BB),
            sunCenter: CGPoint(x: 752, y: 474),
            sunRadius: 54,
            sunGlowRadius: 330,
            washTop: .clear,
            washBottom: .clear
        )
    }

    private static func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
