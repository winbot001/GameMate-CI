import XCTest
@testable import GameMate

/// 设置页命中区域契约：导航行与普通按钮行必须整行可点、行高 ≥ 44pt，不再使用零尺寸透明 NavigationLink。
@MainActor
final class SettingsHitTargetContractTests: XCTestCase {

    private func code() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("GameMate/Views/SettingsView.swift"),
            encoding: .utf8
        )
        return source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }

    func testNavRowUsesWholeRowNavigationLinkLabel() throws {
        let source = try code()
        XCTAssertFalse(source.contains("Color.clear"), "导航行不应再使用透明 Color.clear 覆盖层")
        XCTAssertFalse(source.contains("opacity(0.011)"), "不应再用 0.011 透明按钮做假命中")
        XCTAssertTrue(source.contains("NavigationLink(value: page) {\nrowLabel("))
        XCTAssertTrue(source.contains(".navigationDestination(for: Page.self)"))
        XCTAssertTrue(source.contains(".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)"))
        XCTAssertTrue(source.contains(".contentShape(Rectangle())"))
    }

    func testOpeningSettingsDefersServicesAndDeviceResources() throws {
        let source = try code()
        let destination = try XCTUnwrap(source.range(of: "private func destination(for page: Page)"))
        let root = source[..<destination.lowerBound]
        for call in ["SpeechSpeaker()", "LocationProvider()", "SpeechEnginePlan.current",
                     "loadVolcano()", "refreshAssistantKeyState()", "refreshNotificationStatus()",
                     "currentTavilyKey", "IFlytekCredentials.load()", "VolcanoConfig.", "KeychainStore."] {
            XCTAssertFalse(root.contains(call), "设置首页不应提前调用 \(call)")
        }
        XCTAssertTrue(source.contains("case .services: ServiceStatusPage()"))
        XCTAssertTrue(source.contains("case .voice: VoiceSettingsPage()"))
        XCTAssertTrue(source.contains("case .place: PlaceSettingsPage()"))
        XCTAssertTrue(source.contains("ForEach(services)"))
        XCTAssertFalse(source.contains("services[index]"))
    }

    func testActionRowsExpandToFullWidthAndHeight() throws {
        let source = try code()
        for title in ["记忆与规则", "简报与订阅", "提醒与自动化", "资料库", "助手动作"] {
            XCTAssertTrue(source.contains("rowLabel(\"\(title)\""), "缺少普通按钮行 \(title)")
        }
        // rowLabel 只有一个 chevron.right，NavigationLink 使用自定义 label，不会叠加系统 chevron。
        XCTAssertEqual(source.components(separatedBy: "chevron.right").count - 1, 1)
    }
}
