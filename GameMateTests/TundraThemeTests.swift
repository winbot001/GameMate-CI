import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 苔原绿主题 token 护栏。
///
/// 直接对照主人给的设计表：浅色 / 深色两套 8 个核心色值，
/// 并检查正文、辅助文字、收据、绿色按钮、涨星数字所在底色上的对比度 ≥ 4.5:1。
final class TundraThemeTests: XCTestCase {

    private let schemes: [ColorScheme] = [.light, .dark]

    // MARK: - 工具

    private func components(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), "无法解析颜色：\(color)")
        return (r, g, b, a)
    }

    private func rgb255(_ color: Color) -> (r: Int, g: Int, b: Int) {
        let c = components(UIColor(color))
        return (
            Int((c.r * 255).rounded()),
            Int((c.g * 255).rounded()),
            Int((c.b * 255).rounded())
        )
    }

    private func alpha255(_ color: Color) -> Int {
        Int((components(UIColor(color)).a * 255).rounded())
    }

    private func luminance(_ color: Color) -> CGFloat {
        let c = components(UIColor(color))
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    private func contrast(_ foreground: Color, _ background: Color) -> CGFloat {
        let a = luminance(foreground)
        let b = luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func assertRGB(_ color: Color, _ r: Int, _ g: Int, _ b: Int, _ message: String) {
        let value = rgb255(color)
        XCTAssertEqual(value.r, r, "\(message) R")
        XCTAssertEqual(value.g, g, "\(message) G")
        XCTAssertEqual(value.b, b, "\(message) B")
    }

    // MARK: - 设计表

    func testLightPaletteMatchesDesignSpec() {
        let p = Tundra.light
        assertRGB(p.bg, 242, 244, 241, "页面背景 #F2F4F1")
        assertRGB(p.surface, 255, 255, 255, "卡片 #FFFFFF")
        assertRGB(p.textPrimary, 26, 31, 27, "主文字 #1A1F1B")
        assertRGB(p.textSecondary, 102, 112, 106, "次文字 #66706A")
        assertRGB(p.accent, 60, 125, 94, "强调 #3C7D5E")
        assertRGB(p.accentText, 46, 107, 78, "强调文字 #2E6B4E")
        XCTAssertEqual(alpha255(p.accentSoft), 31, "强调浅底 rgba(60,125,94,0.12)")
        XCTAssertEqual(alpha255(p.hair), 26, "分隔线 rgba(26,31,27,0.10)")
        assertRGB(p.receiptBg, 26, 31, 27, "收据底 #1A1F1B")
        assertRGB(p.receiptText, 242, 244, 241, "收据文字 #F2F4F1")
        assertRGB(p.receiptUndo, 143, 211, 178, "收据撤销 #8FD3B2")
        assertRGB(p.onAccent, 255, 255, 255, "浅色主按钮白字")
    }

    func testDarkPaletteMatchesDesignSpec() {
        let p = Tundra.dark
        assertRGB(p.bg, 18, 22, 20, "页面背景 #121614")
        assertRGB(p.surface, 29, 36, 32, "卡片 #1D2420")
        assertRGB(p.textPrimary, 236, 241, 237, "主文字 #ECF1ED")
        assertRGB(p.textSecondary, 154, 168, 160, "次文字 #9AA8A0")
        assertRGB(p.accent, 95, 180, 140, "强调 #5FB48C")
        assertRGB(p.accentText, 143, 211, 178, "强调文字 #8FD3B2")
        XCTAssertEqual(alpha255(p.accentSoft), 41, "强调浅底 rgba(95,180,140,0.16)")
        XCTAssertEqual(alpha255(p.hair), 31, "分隔线 rgba(236,241,237,0.12)")
        assertRGB(p.receiptBg, 236, 241, 237, "收据底 #ECF1ED")
        assertRGB(p.receiptText, 18, 22, 20, "收据文字 #121614")
        assertRGB(p.receiptUndo, 30, 107, 76, "收据撤销 #1E6B4C")
        assertRGB(p.onAccent, 15, 26, 20, "深色主按钮深字 #0F1A14")
    }

    func testPaletteFollowsScheme() {
        XCTAssertEqual(rgb255(Tundra.palette(.light).bg).r, 242)
        XCTAssertEqual(rgb255(Tundra.palette(.dark).bg).r, 18)
    }

    // MARK: - 对比度

    func testBodyAndAuxiliaryTextMeetAA() {
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            let backgrounds = [p.bg, p.surface, p.surface2]

            for background in backgrounds {
                for (name, text) in [
                    ("主文字", p.textPrimary),
                    ("次文字", p.textSecondary),
                    ("辅助文字", p.textTertiary)
                ] {
                    let value = contrast(text, background)
                    XCTAssertGreaterThanOrEqual(
                        value, 4.5,
                        "\(scheme) 下\(name)对比度不足：\(value)"
                    )
                }
            }
        }
    }

    func testPrimaryButtonForegroundMeetsAA() {
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            for fill in [p.accent, p.accentDeep] {
                let value = contrast(p.onAccent, fill)
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(scheme) 主按钮文字对比度不足：\(value)")
            }
        }
    }

    func testAccentTextMeetsAAOnSurfaces() {
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            for background in [p.bg, p.surface] {
                let value = contrast(p.accentText, background)
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(scheme) 强调文字对比度不足：\(value)")
            }
        }
    }

    func testSemanticTextMeetsAA() {
        // 完成 / 警告 / 提醒这类语义文字也要读得清
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            for (name, color) in [("success", p.success), ("warning", p.warning)] {
                for background in [p.bg, p.surface] {
                    let value = contrast(color, background)
                    XCTAssertGreaterThanOrEqual(
                        value, 4.5,
                        "\(scheme) 下 \(name) 文字对比度不足：\(value)"
                    )
                }
            }
        }
    }

    func testReceiptMeetsAA() {
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            let text = contrast(p.receiptText, p.receiptBg)
            XCTAssertGreaterThanOrEqual(text, 4.5, "\(scheme) 收据文字对比度不足：\(text)")

            let undo = contrast(p.receiptUndo, p.receiptBg)
            XCTAssertGreaterThanOrEqual(undo, 4.5, "\(scheme) 收据「撤销」对比度不足：\(undo)")
        }
    }

    func testRisingStarNumberMeetsAA() {
        // 涨星数字 / 链接走 accentText，落在卡片与画布上
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            for background in [p.bg, p.surface] {
                let value = contrast(p.accentText, background)
                XCTAssertGreaterThanOrEqual(value, 4.5, "\(scheme) 涨星数字对比度不足：\(value)")
            }
        }
    }

    // MARK: - 语义色

    func testDangerSemanticsStaySystemRed() {
        // 删除 / 危险仍用系统红；仅文字版本加深以保证 AA
        for scheme in schemes {
            let p = Tundra.palette(scheme)
            let red = rgb255(p.coral)
            XCTAssertGreaterThan(red.r, red.g, "\(scheme) 危险色必须是红色系")
            XCTAssertGreaterThan(red.r, red.b, "\(scheme) 危险色必须是红色系")

            let text = contrast(p.destructiveText, p.surface)
            XCTAssertGreaterThanOrEqual(text, 4.5, "\(scheme) 危险文字对比度不足：\(text)")
        }
    }

    // MARK: - 圆润尺度

    func testRoundedCornerScale() {
        XCTAssertEqual(GlassSoft.rLarge, 20, "卡片圆角 20pt")
        XCTAssertEqual(GlassSoft.rCard, 20, "卡片圆角 20pt")
        XCTAssertEqual(GlassSoft.rMedium, 14, "内层元素 14pt")
        XCTAssertEqual(GlassSoft.rSmall, 14, "内层元素 14pt")
        XCTAssertEqual(GlassSoft.rSheet, 30, "浮层顶部 30pt")
    }

    func testPhaseTwoTypeScaleIsUntouched() {
        // 圆润主题只换 font design，不动字号标尺
        XCTAssertEqual(GMType.baseSize(.pageTitle), 30)
        XCTAssertEqual(GMType.baseSize(.sectionTitle), 17)
        XCTAssertEqual(GMType.baseSize(.cardTitle), 16)
        XCTAssertEqual(GMType.baseSize(.body), 15)
        XCTAssertEqual(GMType.baseSize(.control), 14)
        XCTAssertEqual(GMType.baseSize(.meta), 13)
        XCTAssertEqual(GMType.baseSize(.microBadge), 11)
    }
}