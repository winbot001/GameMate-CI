import XCTest
@testable import GameMate

/// 雾光 Phase 2–4 契约：探索阅读分段、榜单来源、活动工具合并、鲸加号四项、组件新字段兼容。
@MainActor
final class MistPhase2Tests: XCTestCase {

    func testDiscoverSegmentsAndRankHotSources() {
        XCTAssertEqual(
            DiscoverSource.allCases.map(\.rawValue),
            ["全部", "游戏", "AI 科技", "榜单·热搜", "GitHub"]
        )
        XCTAssertEqual(
            DiscoverRankHotSource.allCases.map(\.rawValue),
            ["App 畅销", "App 免费", "Steam", "微博"]
        )
        XCTAssertTrue(DiscoverRankHotSource.weibo.isHot)
        XCTAssertNil(DiscoverRankHotSource(rawValue: "知乎"))
        XCTAssertFalse(DiscoverRankHotSource.steam.isHot)
    }

    func testActivityStatusMergesFootprintSummaryAndExposesRecentDays() throws {
        let spec = try XCTUnwrap(AssistantToolbox.all.first { $0.name == "get_activity_status" })
        let function = try XCTUnwrap(spec.spec["function"] as? [String: Any])
        let parameters = try XCTUnwrap(function["parameters"] as? [String: Any])
        let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
        let days = try XCTUnwrap(properties["days"] as? [String: Any])
        XCTAssertEqual(days["type"] as? String, "integer")
        XCTAssertEqual(days["minimum"] as? Int, 0)
        XCTAssertEqual(days["maximum"] as? Int, 30)

        XCTAssertNil(WhaleToolRegistry.tool(named: "get_footprint_summary"))
        XCTAssertNil(WhaleToolRegistry.tool(named: "get_stock_quote"))
        XCTAssertNil(WhaleToolRegistry.tool(named: "manage_diary"))
        // HelloGitHub 月刊接入新增 hellogithub_periodical：7 → 8，对外 27 → 28
        XCTAssertEqual(WhaleToolRegistry.all.count, 8)
        XCTAssertEqual(WhaleToolRegistry.mergedSpecs(AssistantToolbox.specs).count, 28)
    }

    func testAddPanelHasExactlyFourEntries() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("GameMate/Views/MistChatChrome.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        let code = source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
        XCTAssertEqual(code.components(separatedBy: "row(\"").count - 1, 4, "加号面板必须严格四项")
        for label in ["相册", "拍照", "文件", "深度研究"] {
            XCTAssertTrue(code.contains("row(\"\(label)\""), "缺少 \(label)")
        }
        XCTAssertFalse(code.contains("QuickSkill"))
    }

    func testWidgetSnapshotCompatibilityWithQuoteAndUnreadFields() throws {
        let oldJSON = #"{"oneThingTitle":"写周报","todaySteps":1234}"#.data(using: .utf8)!
        let old = try JSONDecoder().decode(WidgetSnapshot.self, from: oldJSON)
        XCTAssertEqual(old.oneThingTitle, "写周报")
        XCTAssertEqual(old.quoteText, "")
        XCTAssertEqual(old.quoteSource, "")
        XCTAssertEqual(old.unreadBriefingCount, 0)

        let fresh = WidgetSnapshot(quoteText: "行到水穷处", quoteSource: "王维", unreadBriefingCount: 2)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: try JSONEncoder().encode(fresh))
        XCTAssertEqual(decoded.quoteText, "行到水穷处")
        XCTAssertEqual(decoded.unreadBriefingCount, 2)
        XCTAssertEqual(GameMateWidgetKind.now, "WhaleNowWidget")
        XCTAssertEqual(GameMateWidgetKind.lockScreen, "WhaleLockScreenWidget")
    }
}
