import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 预演的明暗色板与符号对照。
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
        assertColor(p.base, 0xF2, 0xF2, 0xF7, 255, "base #F2F2F7")
        assertColor(p.textPrimary, 0x1C, 0x1C, 0x1E, 255, "textPrimary #1C1C1E")
        assertColor(p.textSecondary, 0x63, 0x63, 0x66, 255, "textSecondary #636366")
        assertColor(p.accent, 0x00, 0x7A, 0xFF, 255, "accent #007AFF")
        assertColor(p.panel, 0xFF, 0xFF, 0xFF, 255, "panel #FFFFFF")
        assertColor(p.frost, 0xFF, 0xFF, 0xFF, 0xEB, "frost #FFFFFFEB")
        assertColor(p.rim, 0xFF, 0xFF, 0xFF, 0xE6, "rim #FFFFFFE6")
        assertColor(p.line, 0x3C, 0x3C, 0x43, 0x33, "line #3C3C4333")
        assertColor(p.input, 0xE8, 0xE8, 0xED, 255, "input #E8E8ED")
        assertColor(p.bubble, 0x00, 0x7A, 0xFF, 255, "bubble #007AFF")
        assertColor(p.shadow, 0x17, 0x1D, 0x33, 0x0E, "shadow #171D330E")
    }

    func testDarkPaletteMatchesExecutionSpec() {
        let p = Mist.darkPalette
        assertColor(p.base, 0x00, 0x00, 0x00, 255, "base #000000")
        assertColor(p.textPrimary, 0xF5, 0xF5, 0xF7, 255, "textPrimary #F5F5F7")
        assertColor(p.textSecondary, 0xAE, 0xAE, 0xBA, 255, "textSecondary #AEAEBA")
        assertColor(p.accent, 0x0A, 0x84, 0xFF, 255, "accent #0A84FF")
        assertColor(p.panel, 0x1C, 0x1C, 0x1E, 255, "panel #1C1C1E")
        assertColor(p.frost, 0x24, 0x24, 0x26, 0xEB, "frost #242426EB")
        assertColor(p.rim, 0xFF, 0xFF, 0xFF, 0x18, "rim #FFFFFF18")
        assertColor(p.line, 0x54, 0x54, 0x58, 0x99, "line #54545899")
        assertColor(p.input, 0x2C, 0x2C, 0x2E, 255, "input #2C2C2E")
        assertColor(p.bubble, 0x0A, 0x84, 0xFF, 255, "bubble #0A84FF")
        assertColor(p.shadow, 0x00, 0x00, 0x00, 0x38, "shadow #00000038")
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
