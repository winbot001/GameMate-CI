import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 用户消息气泡配色护栏（苔原绿版）。
///
/// 主人原话：「我的消息气泡是蓝色的，换个颜色，蓝色太扎眼了」。
/// 这条护栏保证：
/// 1. 用户气泡底色永远是中性绿灰（浅 #E7ECE7 / 深 #273029），不再借用强调色；
/// 2. 正文、13pt 时间 / 状态、链接在浅深两套底色上对比度都 ≥ 4.5:1（WCAG AA）；
/// 3. 助手气泡仍是不透明卡面，浅深两种外观下都能和用户气泡靠「底色深浅 + 对齐方向」区分。
final class BubbleColorTests: XCTestCase {

    private let schemes: [ColorScheme] = [.light, .dark]

    // MARK: - 颜色工具

    private func components(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), "无法解析颜色：\(color)")
        return (r, g, b, a)
    }

    private func rgb255(_ color: UIColor) -> (r: Int, g: Int, b: Int) {
        let c = components(color)
        return (
            Int((c.r * 255).rounded()),
            Int((c.g * 255).rounded()),
            Int((c.b * 255).rounded())
        )
    }

    private func luminance(_ color: UIColor) -> CGFloat {
        let c = components(color)
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    private func contrast(_ foreground: UIColor, _ background: UIColor) -> CGFloat {
        let a = luminance(foreground)
        let b = luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// 苔原绿主导：G 通道明显高于 R / B。强调绿满足，中性气泡必须不满足。
    private func isAccentDominant(_ color: UIColor) -> Bool {
        let c = rgb255(color)
        return c.g - max(c.r, c.b) >= 10
    }

    // MARK: - 底色

    func testUserBubbleFillIsNeutralTundraGray() {
        let light = rgb255(GlassSoft.bubbleUserFillUIColor(.light))
        XCTAssertEqual(light.r, 231, "#E7ECE7 的 R 通道")
        XCTAssertEqual(light.g, 236, "#E7ECE7 的 G 通道")
        XCTAssertEqual(light.b, 231, "#E7ECE7 的 B 通道")

        let dark = rgb255(GlassSoft.bubbleUserFillUIColor(.dark))
        XCTAssertEqual(dark.r, 39, "#273029 的 R 通道")
        XCTAssertEqual(dark.g, 48, "#273029 的 G 通道")
        XCTAssertEqual(dark.b, 41, "#273029 的 B 通道")

        for scheme in schemes {
            let fill = GlassSoft.bubbleUserFillUIColor(scheme)
            XCTAssertFalse(isAccentDominant(fill), "用户气泡底色不允许是强调绿系（\(scheme)）")
        }
    }

    func testUserBubbleNeverReusesAccent() {
        // 强调绿本身是绿主导：主按钮 / AI 状态 / 链接语义不变
        XCTAssertTrue(isAccentDominant(UIColor(Tundra.light.accent)))
        XCTAssertTrue(isAccentDominant(UIColor(Tundra.dark.accent)))

        for scheme in schemes {
            let fill = GlassSoft.bubbleUserFillUIColor(scheme)
            XCTAssertNotEqual(fill, UIColor(Tundra.palette(scheme).accent), "用户气泡不能再用 accent（\(scheme)）")
            XCTAssertNotEqual(fill, UIColor(Tundra.palette(scheme).accentDeep), "用户气泡不能再用 accentDeep（\(scheme)）")
        }
    }

    // MARK: - 对比度（WCAG AA）

    func testUserBubbleTextAndMetaMeetAA() {
        for scheme in schemes {
            let fill = GlassSoft.bubbleUserFillUIColor(scheme)

            let body = contrast(GlassSoft.bubbleUserTextUIColor(scheme), fill)
            XCTAssertGreaterThanOrEqual(body, 4.5, "正文在用户气泡上必须 ≥ 4.5:1（\(scheme)，实际 \(body)）")

            let meta = contrast(GlassSoft.bubbleUserMetaUIColor(scheme), fill)
            XCTAssertGreaterThanOrEqual(meta, 4.5, "13pt 时间 / 状态在气泡上必须 ≥ 4.5:1（\(scheme)，实际 \(meta)）")

            let link = contrast(GlassSoft.bubbleUserLinkUIColor(scheme), fill)
            XCTAssertGreaterThanOrEqual(link, 4.5, "链接色在气泡上必须 ≥ 4.5:1（\(scheme)，实际 \(link)）")
        }
    }

    func testUserBubbleColorsMatchDesignSpec() {
        let lightText = rgb255(GlassSoft.bubbleUserTextUIColor(.light))
        XCTAssertEqual(lightText.r, 26)
        XCTAssertEqual(lightText.g, 31)
        XCTAssertEqual(lightText.b, 27)

        let darkText = rgb255(GlassSoft.bubbleUserTextUIColor(.dark))
        XCTAssertEqual(darkText.r, 236)
        XCTAssertEqual(darkText.g, 241)
        XCTAssertEqual(darkText.b, 237)
    }

    /// 时间 / 状态必须是 13pt meta 层级，不能缩小到 11pt 徽章
    func testUserBubbleMetaUsesMetaTypeScale() {
        XCTAssertEqual(GMType.baseSize(.meta), 13)
        XCTAssertEqual(GMType.Role.meta.weight, .regular)
    }

    // MARK: - 助手气泡

    func testAssistantBubbleStaysOpaqueAndDistinct() {
        for scheme in schemes {
            let assistant = GlassSoft.surfaceUIColor(scheme)
            XCTAssertEqual(components(assistant).a, 1, "助手气泡必须是不透明 surface（\(scheme)）")

            let userFill = GlassSoft.bubbleUserFillUIColor(scheme)
            XCTAssertNotEqual(userFill, assistant, "浅深两套外观里用户气泡都不能和助手卡面同色（\(scheme)）")

            let userLuma = luminance(userFill)
            let assistantLuma = luminance(assistant)
            XCTAssertGreaterThan(
                abs(userLuma - assistantLuma),
                0.01,
                "用户气泡与助手卡面必须有肉眼可辨的深浅差（\(scheme)）"
            )
        }
    }
}