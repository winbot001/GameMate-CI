import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 雾光主题 token 护栏：直接对照执行单 §2.1 的设计表。
final class MistThemeTests: XCTestCase {
    private func components(_ color: Color) -> (r: Int, g: Int, b: Int, a: Int) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a))
        return (
            Int((r * 255).rounded()),
            Int((g * 255).rounded()),
            Int((b * 255).rounded()),
            Int((a * 255).rounded())
        )
    }

    private func assertColor(_ color: Color, _ r: Int, _ g: Int, _ b: Int, _ a: Int, _ message: String) {
        let value = components(color)
        XCTAssertEqual(value.r, r, "\(message) R")
        XCTAssertEqual(value.g, g, "\(message) G")
        XCTAssertEqual(value.b, b, "\(message) B")
        XCTAssertEqual(value.a, a, "\(message) A")
    }

    func testLightPaletteMatchesExecutionSpec() {
        let p = Mist.lightPalette
        assertColor(p.base, 0xCE, 0xE1, 0xEB, 255, "基底 #CEE1EB")
        assertColor(p.textPrimary, 0x13, 0x2B, 0x3A, 255, "主文字 #132B3A")
        assertColor(p.textSecondary, 0x45, 0x60, 0x73, 255, "辅助文字 #456073")
        assertColor(p.accent, 0x06, 0x5C, 0x87, 255, "可操作文字 #065C87")
        assertColor(p.panel, 0xFF, 0xFF, 0xFF, 0xBC, "内容面板 #FFFFFFBC")
        assertColor(p.frost, 0xF4, 0xFB, 0xFF, 0x85, "玻璃 #F4FBFF85")
        assertColor(p.rim, 0xFF, 0xFF, 0xFF, 0xCE, "高光边缘 #FFFFFFCE")
        assertColor(p.line, 0x48, 0x65, 0x78, 0x24, "分隔线 #48657824")
        assertColor(p.input, 0xE3, 0xED, 0xF3, 0xDE, "输入区域 #E3EDF3DE")
        assertColor(p.bubble, 0xC7, 0xE1, 0xF1, 255, "气泡 #C7E1F1")
        assertColor(p.shadow, 0x33, 0x56, 0x78, 0x1A, "阴影 #3356781A")
    }

    func testDarkPaletteMatchesExecutionSpec() {
        let p = Mist.darkPalette
        assertColor(p.base, 0x10, 0x22, 0x33, 255, "基底 #102233")
        assertColor(p.textPrimary, 0xF5, 0xF9, 0xFC, 255, "主文字 #F5F9FC")
        assertColor(p.textSecondary, 0xBF, 0xD1, 0xDF, 255, "辅助文字 #BFD1DF")
        assertColor(p.accent, 0x98, 0xD8, 0xFF, 255, "可操作文字 #98D8FF")
        assertColor(p.panel, 0x17, 0x29, 0x38, 0xD9, "内容面板 #172938D9")
        assertColor(p.frost, 0x23, 0x39, 0x4D, 0xB3, "玻璃 #23394DB3")
        assertColor(p.rim, 0xEF, 0xFA, 0xFF, 0x40, "高光边缘 #EFFAFF40")
        assertColor(p.line, 0xBF, 0xDC, 0xF4, 0x26, "分隔线 #BFDCF426")
        assertColor(p.input, 0x1A, 0x32, 0x46, 0xDE, "输入区域 #1A3246DE")
        assertColor(p.bubble, 0x30, 0x4E, 0x65, 255, "气泡 #304E65")
        assertColor(p.shadow, 0x00, 0x10, 0x24, 0x47, "阴影 #00102447")
    }

    func testFivePrimaryTabsHaveDistinctSymbols() {
        XCTAssertEqual(AppTab.allCases.map(\.title), ["今天", "探索", "问鲸", "行动", "足迹"])
        XCTAssertEqual(Set(AppTab.allCases.map(\.icon)).count, 5)
        XCTAssertEqual(Set(AppTab.allCases.map(\.selectedIcon)).count, 5)
        XCTAssertEqual(AppTab(title: "鲸"), .whale)
        XCTAssertEqual(AppTab(title: "问鲸"), .whale)
    }

    @MainActor
    func testMistHomeUsesRealQuoteSource() {
        XCTAssertFalse(DailyPassages.passage().text.isEmpty)
        XCTAssertFalse(MistDemoData.stockQuote.name.isEmpty)
    }
}
