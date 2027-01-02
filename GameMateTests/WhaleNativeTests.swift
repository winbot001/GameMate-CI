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
