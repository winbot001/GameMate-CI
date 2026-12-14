import XCTest
@testable import GameMate

/// 「探索页卡住、不能上下滑动」的回归防线。
///
/// 这一页曾经有两个把纵向滚动吃掉的东西：
/// 1. 每张卡外面包了一层 `SwipeActionCard`（`.simultaneousGesture(DragGesture)`），
///    整页铺满卡片级手势，手指落在卡片上时滚动直接被抢走；
/// 2. 外层 `LazyVStack` 里又嵌了一层 `LazyVStack`，嵌套惰性容器的高度测量不稳定。
///
/// 另外「收藏 / 少看这类」入口已经按要求整页移除。下面这些断言就是这两条契约：
/// 分段里不许再出现收藏/少看，源码里不许再出现卡片级手势与嵌套惰性容器。
@MainActor
final class DiscoverUnblockScrollTests: XCTestCase {

    // MARK: - 分段入口

    func testDiscoverSourcesHaveNoFavoriteOrMuteSegment() {
        let rawValues = DiscoverSource.allCases.map(\.rawValue)
        XCTAssertEqual(rawValues, ["全部", "游戏", "AI", "榜单", "GitHub", "热搜"])
        for value in rawValues {
            XCTAssertFalse(value.contains("收藏"), "探索页不该再有收藏分段：\(value)")
            XCTAssertFalse(value.contains("少看"), "探索页不该再有少看分段：\(value)")
            XCTAssertFalse(value.contains("减少"), "探索页不该再有减少这类分段：\(value)")
            XCTAssertFalse(value.contains("不感兴趣"), "探索页不该再不感兴趣分段：\(value)")
        }
    }

    /// 老版本把「已收藏」写进过 UserDefaults / 启动参数：升级后它不再对应任何分段，
    /// 一律回落到「全部」，不会把用户丢在一个不存在的页上。
    func testLegacySavedSourceNoLongerResolves() {
        XCTAssertNil(DiscoverSource(rawValue: "已收藏"))
        XCTAssertNil(DiscoverSource(rawValue: "saved"))
        XCTAssertEqual(DiscoverSource(rawValue: "全部")?.rawValue, "全部")
    }

    // MARK: - 源码契约（防止手势/嵌套惰性容器被重新加回来）

    func testDiscoverViewHasNoCardLevelGestureOrNestedLazyStack() throws {
        let code = try codeOnly(relativePath: "GameMate/Views/DiscoverView.swift")

        for banned in [
            "DragGesture",
            "highPriorityGesture",
            "simultaneousGesture",
            "scrollDisabled",
            "SwipeActionCard"
        ] {
            XCTAssertFalse(
                code.contains(banned),
                "探索页的滚动必须完全交给原生 ScrollView，源码里不该再出现 \(banned)"
            )
        }
        for banned in ["少看", "减少这类", "不感兴趣", "已收藏"] {
            XCTAssertFalse(code.contains(banned), "探索页不该再有「\(banned)」相关入口/文案")
        }

        // 只允许一层惰性容器：卡片要直接铺在外层 LazyVStack 上
        let lazyStacks = code.components(separatedBy: "LazyVStack(").count - 1
        XCTAssertEqual(lazyStacks, 1, "探索页只允许一层 LazyVStack，嵌套惰性容器会破坏滚动高度测量")
        XCTAssertTrue(code.contains("AliveRefreshScrollView"), "下拉刷新仍要走原生 .refreshable 封装")
        XCTAssertTrue(code.contains("GitHubCardView"), "GitHub 分段要保留")
    }

    /// 今天页的每日猜谜卡原来是整卡 `DragGesture` 右滑划掉，同理会吃掉纵向滚动；
    /// 现在改成明确的小按钮。
    func testDailyQuizCardHasNoCardLevelGesture() throws {
        let code = try codeOnly(relativePath: "GameMate/Views/Experience/DailyPlayViews.swift")
        XCTAssertFalse(code.contains("AliveSwipeCard"), "猜谜卡不该再套滑动容器")
        XCTAssertFalse(code.contains("DragGesture"), "猜谜卡不该再挂卡片级手势")
        XCTAssertTrue(code.contains("划掉"), "划掉改成按钮后仍要保留入口")
    }

    /// 三页（今天 / 探索 / 足迹）不该出现任何滚动锁死修饰器，滑动手势卡也该删干净。
    func testNoPageUsesScrollDisabledOrAliveSwipeCard() throws {
        let pages = [
            "GameMate/Views/DashboardView.swift",
            "GameMate/Views/DiscoverView.swift",
            "GameMate/Views/NotesView.swift"
        ]
        for page in pages {
            let code = try codeOnly(relativePath: page)
            XCTAssertFalse(code.contains("scrollDisabled"), "\(page) 不该关掉滚动")
            XCTAssertFalse(code.contains("AliveSwipeCard"), "\(page) 不该再套滑动卡片")
        }

        let deadCard = repoRoot().appendingPathComponent("GameMate/Core/SwipeActionCard.swift")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: deadCard.path),
            "SwipeActionCard 已在探索页下线，这个文件应该被删掉"
        )
    }

    // MARK: - 读源码

    private func repoRoot() -> URL {
        // #filePath = <repo>/GameMateTests/DiscoverUnblockScrollTests.swift
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func sourceCode(relativePath: String) throws -> String {
        let url = repoRoot().appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("源码不在预期的检出路径：\(url.path)")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// 注释里会解释「为什么不能挂手势」，只检查真正会编译的代码行。
    private func codeOnly(relativePath: String) throws -> String {
        let source = try sourceCode(relativePath: relativePath)
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
        return lines.joined(separator: "\n")
    }
}