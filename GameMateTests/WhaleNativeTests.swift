import XCTest
@testable import GameMate

@MainActor
final class WhaleNativeTests: XCTestCase {
    func testDragTabOrderAndClamping() {
        XCTAssertEqual(AppTab.allCases, [.home, .discover, .whale, .actions, .notes])
        for (i, tab) in AppTab.allCases.enumerated() {
            XCTAssertEqual(CapsuleTabBar.tab(at: CGFloat(i * 60 + 30), width: 300), tab)
        }
        XCTAssertEqual(CapsuleTabBar.tab(at: -3, width: 300), .home)
        XCTAssertEqual(CapsuleTabBar.tab(at: 305, width: 300), .notes)
        XCTAssertEqual(CapsuleTabBar.tab(at: .nan, width: 0), .home)
    }

    func testEveryOfflineArticleHasAUniqueCoverAndAction() {
        XCTAssertEqual(WhaleCover.scenes.count, 4)
        XCTAssertEqual(Set(WhaleStory.collection.map(\.id)), Set(0..<4))
        for story in WhaleStory.collection {
            XCTAssertEqual(WhaleStory.story(for: story.news.title)?.id, story.id)
            XCTAssertFalse(story.action.isEmpty)
            XCTAssertFalse(story.summary.isEmpty)
            XCTAssertNil(story.news.link)
        }
    }

    func testLiveNewsKeepsItsOwnImageAndSortsByDateWithoutDuplicateLinks() throws {
        let offline = try XCTUnwrap(WhaleStory.collection.first)
        let link = try XCTUnwrap(URL(string: "https://example.org/news"))
        let image = try XCTUnwrap(URL(string: "https://example.org/news/photo.jpg"))
        let earlier = NewsItem(title: "同一新闻", summary: "", link: link, source: "旧来源",
                               publishedAt: .distantPast, imageURL: nil)
        let recent = NewsItem(title: offline.title, summary: "", link: link, source: "本站",
                              publishedAt: Date(), imageURL: image)
        let noImage = NewsItem(title: offline.title, summary: "", link: nil, source: "其他",
                               publishedAt: nil, imageURL: nil)
        let rows = DiscoverArticle.news(games: [earlier, noImage], ai: [recent])
        XCTAssertEqual(rows.map(\.item), [recent, noImage])
        XCTAssertEqual(rows.first?.item.imageURL, image)
        XCTAssertNil(rows.last?.item.imageURL)
        XCTAssertNil(WhaleStory.story(for: noImage))
        XCTAssertNil(WhaleStory.story(for: recent))
        XCTAssertEqual(WhaleStory.story(for: offline.news)?.id, offline.id)
    }

    func testArticleIdentitySurvivesSavingAndNeverMatchesByTitle() throws {
        var context = AskContext(tab: "探索", itemTitle: "海面", itemDocumentID: "entry", itemStoryID: 0)
        let source = try XCTUnwrap(context.workSource)
        let data = try JSONEncoder().encode(source)
        XCTAssertEqual(try JSONDecoder().decode(WorkSource.self, from: data), source)
        XCTAssertTrue(source.hasReadingTarget)
        XCTAssertEqual(source.offlineArticle?.id, 0)
        XCTAssertTrue(WorkSource(topic: WorkTopic(title: "海面"), storyID: 0).hasReadingTarget)
        XCTAssertTrue(WorkSource(documentID: "saved").hasReadingTarget)
        XCTAssertFalse(WorkSource(title: "海面", storyID: -1).hasReadingTarget)
        let topic = WorkTopic(title: "阅读")
        let task = TodoItem(title: "检查倒影", workLink: WorkLink(topic: topic, source: source))
        let groups = WorkGroup.collect(tasks: [task], entries: [])
        XCTAssertEqual(WorkGroup.suggested(in: groups, source: WorkSource(storyID: 0), message: nil), topic)
        XCTAssertNil(WorkGroup.suggested(in: groups, source: WorkSource(title: "海面", storyID: 3), message: nil))
        XCTAssertEqual(groups.first?.askContext(from: "今天").workSource?.documentID, "entry")
        let other = TodoItem(title: "检查倒影", workLink: WorkLink(topic: WorkTopic(title: "阅读"), source: source))
        XCTAssertNil(WorkGroup.suggested(in: WorkGroup.collect(tasks: [task, other], entries: []), source: source, message: nil))
        context.removeChip("item")
        XCTAssertNil(context.workSource)
    }

    func testPersonalConfigurationNeverOverridesDeviceOrRestoresClearedKeys() throws {
        let suite = "whale-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for name in ["deepseek", "zhipu", "tavily"] {
            let keys = [name: "bundled"]
            XCTAssertNil(ModelKeySeed.candidate(name, keys: keys, existing: "personal", defaults: defaults))
            XCTAssertEqual(ModelKeySeed.candidate(name, keys: keys, existing: nil, defaults: defaults), "bundled")
            ModelKeySeed.disableDefault(name, defaults: defaults)
            XCTAssertNil(ModelKeySeed.candidate(name, keys: keys, existing: nil, defaults: defaults))
        }
    }
}
