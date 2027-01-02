import XCTest
@testable import GameMate

/// 「探索页卡住、不能上下滑动」的回归防线。
///
/// 这一页曾经有两个把纵向滚动吃掉的东西：
/// 1. 每张卡外面包了一层 `SwipeActionCard`（`.simultaneousGesture(DragGesture)`），
///    整页铺满卡片级手势，手指落在卡片上时滚动直接被抢走；
/// 2. 外层 `LazyVStack` 里又嵌了一层 `LazyVStack`，嵌套惰性容器的高度测量不稳定。
///
/// 收藏是单独的阅读分段。来源筛选和卡片手势保持独立。
@MainActor
final class DiscoverUnblockScrollTests: XCTestCase {

    // MARK: - 分段入口

    func testDiscoverSourcesHaveNoFavoriteOrMuteSegment() {
        XCTAssertEqual(ReadingShelf.allCases.map(\.rawValue), ["推荐", "已订阅", "收藏", "榜单", "开源工具"])
        let rawValues = DiscoverSource.allCases.map(\.rawValue)
        XCTAssertEqual(rawValues, ["全部", "游戏", "AI 科技", "榜单·热搜", "GitHub"])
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
        XCTAssertTrue(code.contains("MistHelloGitHubCard"), "GitHub 分段要保留")
    }

    /// 三页（今天 / 探索 / 足迹）不该出现任何滚动锁死修饰器，滑动手势卡也该删干净。
    func testNoPageUsesScrollDisabledOrAliveSwipeCard() throws {
        let pages = [
            "GameMate/Views/MistHomeView.swift",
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