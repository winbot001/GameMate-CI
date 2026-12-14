import XCTest
@testable import GameMate

/// 探索页已经没有任何「收藏 / 已收藏」入口，这里只覆盖数据层的两件事：
/// 1. 旧收藏 JSON 必须能无损读出来（老用户升级不崩、不丢数据）；
/// 2. 旧收据里的收藏回滚数据仍能解码，撤销路径不解体。
@MainActor
final class DiscoverFavoriteStoreTests: XCTestCase {
    private func makeStore() -> (store: DiscoverFavoriteStore, url: URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("discover-favorites-\(UUID().uuidString).json")
        return (DiscoverFavoriteStore(fileURL: url), url)
    }

    func testAddIsIdempotentAndRemoveReturnsSnapshot() {
        let (store, url) = makeStore()
        defer { try? FileManager.default.removeItem(at: url) }

        let item = DiscoverFavorite(
            id: "news:swiftui",
            title: "SwiftUI 新特性",
            subtitle: "摘要",
            source: "Apple",
            kind: "news",
            link: "https://developer.apple.com"
        )

        XCTAssertTrue(store.add(item))
        XCTAssertFalse(store.add(item))
        XCTAssertTrue(store.isFavorite(item.id))
        XCTAssertEqual(store.items.count, 1)

        XCTAssertEqual(store.remove(id: item.id), item)
        XCTAssertFalse(store.isFavorite(item.id))
        XCTAssertNil(store.remove(id: item.id))
    }

    func testRestoreAndPersistence() {
        let (store, url) = makeStore()
        defer { try? FileManager.default.removeItem(at: url) }

        let item = DiscoverFavorite(
            id: "github:rust-lang/rust",
            title: "rust-lang/rust",
            subtitle: nil,
            source: "GitHub",
            kind: "github",
            link: "https://github.com/rust-lang/rust"
        )

        store.add(item)
        let removed = store.remove(id: item.id)
        XCTAssertNotNil(removed)
        store.restore(item)
        store.restore(item)

        XCTAssertEqual(store.items.count, 1)

        let reloaded = DiscoverFavoriteStore(fileURL: url)
        XCTAssertTrue(reloaded.isFavorite(item.id))
        XCTAssertEqual(reloaded.items.first?.title, "rust-lang/rust")
    }

    func testCardFactoriesUseStableIDs() {
        let news = NewsCard(
            title: "标题",
            source: "来源",
            summary: nil,
            imageURL: nil,
            link: URL(string: "https://example.com/a"),
            publishedAt: nil,
            kind: "games"
        )
        XCTAssertEqual(DiscoverFavorite.news(news).id, "news:https://example.com/a")

        let github = GitHubCard(
            title: "GitHub 每日涨星 Top 10",
            rows: [GitHubCardRow(fullName: "apple/swift", link: URL(string: "https://github.com/apple/swift"))],
            footnote: nil
        )
        XCTAssertEqual(DiscoverFavorite.github(github).id, "github:apple/swift")

        let ranking = RankingCard(
            title: "畅销榜",
            kind: "appGrossing",
            rows: [RankingCardRow(rank: 1, name: "示例 App")],
            footnote: nil
        )
        XCTAssertEqual(DiscoverFavorite.ranking(ranking).id, "ranking:appGrossing:示例 App")
    }

    // MARK: - 旧数据兼容（探索页不再有收藏 UI，但老文件必须还能读）

    /// 早期版本写下的收藏 JSON 缺 savedAt / subtitle / link；
    /// 以前整份数组会解码失败、收藏静默清零，现在缺字段补默认值。
    func testLegacyFavoriteFileWithoutOptionalFieldsStillLoads() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-discover-favorites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let legacy = """
        [
          {"id":"news:https://example.com/old","title":"老收藏","source":"Apple","kind":"news"},
          {"id":"github:apple/swift","title":"apple/swift","subtitle":null,"unknown_future_field":"忽略我"}
        ]
        """
        try Data(legacy.utf8).write(to: url)

        let store = DiscoverFavoriteStore(fileURL: url)
        XCTAssertEqual(store.items.count, 2, "缺字段的旧条目也要能读出来，不能被整份丢掉")
        XCTAssertEqual(store.items.first?.id, "news:https://example.com/old")
        XCTAssertEqual(store.items.first?.kind, "news")
        XCTAssertNil(store.items.first?.subtitle)
        XCTAssertEqual(store.items.first?.savedAt, Date(timeIntervalSince1970: 0))
        XCTAssertEqual(store.items.last?.id, "github:apple/swift")
        XCTAssertNil(store.items.last?.subtitle)
    }

    /// 脏条目（缺 id / 缺标题）直接跳过，不污染任何列表。
    func testDirtyLegacyEntriesAreSkipped() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dirty-discover-favorites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let legacy = """
        [
          {"id":"","title":"缺 id"},
          {"id":"news:keep","title":""},
          {"id":"news:ok","title":"正常条目","kind":"news"}
        ]
        """
        try Data(legacy.utf8).write(to: url)

        let store = DiscoverFavoriteStore(fileURL: url)
        XCTAssertEqual(store.items.map(\.id), ["news:ok"])
    }

    /// 老收据里可能挂着「取消收藏」的回滚快照：升级后这些收据仍要能解码、能撤销。
    func testReceiptWithFavoritePayloadStillRoundTrips() throws {
        let favorite = DiscoverFavorite(id: "news:legacy", title: "老收藏", kind: "news")
        let receipt = ActionReceipt(
            action: "discover.unfavorite",
            target: favorite.title,
            summary: "取消收藏「老收藏」",
            undoable: true,
            payload: .restoreFavorite(favorite)
        )

        let data = try JSONEncoder().encode([receipt])
        let decoded = try JSONDecoder().decode([ActionReceipt].self, from: data)

        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.action, "discover.unfavorite")
        guard case .restoreFavorite(let restored)? = decoded.first?.payload else {
            return XCTFail("老收据应保留收藏回滚数据")
        }
        XCTAssertEqual(restored, favorite)
    }
}