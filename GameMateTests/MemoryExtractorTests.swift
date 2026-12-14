import XCTest
@testable import GameMate

/// 记忆提炼的偏好层冲突覆盖：稳定 key 才合并，非法/缺失 key 退化为不合并。
@MainActor
final class MemoryExtractorTests: XCTestCase {
    private var urls: [URL] = []
    private var hub: MemoryHub!

    override func setUp() {
        super.setUp()
        AssistantMemory.clear()

        let rules = UserRuleStore(fileURL: tempURL("rules"))
        let loops = OpenLoopStore(fileURL: tempURL("loops"))
        hub = MemoryHub(fileURL: tempURL("hub"), rules: rules, openLoops: loops)
    }

    override func tearDown() {
        AssistantMemory.clear()
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
        urls.removeAll()
        super.tearDown()
    }

    private func tempURL(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString).json")
        urls.append(url)
        return url
    }

    private func preference(_ text: String, key: String) -> MemoryExtractor.Draft {
        MemoryExtractor.Draft(layer: "longTerm", text: text, kind: "preference", key: key)
    }

    // MARK: - 同 key 覆盖

    func testSamePreferenceKeyOverwritesOldTextAndBumpsUpdatedAt() throws {
        let now = Date()
        let first = try XCTUnwrap(
            MemoryExtractor.write(preference("喜欢喝美式", key: "preference.coffee"), to: hub, now: now)
        )
        let second = try XCTUnwrap(
            MemoryExtractor.write(
                preference("喜欢喝拿铁", key: "preference.coffee"),
                to: hub,
                now: now.addingTimeInterval(60)
            )
        )

        let facts = hub.facts(layers: [.profile], includeHidden: true, now: now)
        XCTAssertEqual(facts.count, 1, "同 key 只保留一条")
        XCTAssertEqual(facts.first?.id, first.id, "更新落在同一条事实")
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(facts.first?.text, "喜欢喝拿铁")
        XCTAssertFalse(
            facts.contains(where: { $0.text == "喜欢喝美式" }),
            "旧内容不再出现"
        )
        XCTAssertGreaterThan(facts.first!.updatedAt, first.updatedAt, "updatedAt 应更新")
    }

    func testDifferentPreferenceKeysCoexist() {
        _ = MemoryExtractor.write(preference("喜欢喝美式", key: "preference.coffee"), to: hub)
        _ = MemoryExtractor.write(preference("喜欢喝茶", key: "preference.tea"), to: hub)

        let facts = hub.facts(layers: [.profile])
        XCTAssertEqual(facts.count, 2)
        XCTAssertEqual(Set(facts.map(\.text)), ["喜欢喝美式", "喜欢喝茶"])
    }

    // MARK: - 非法 key 不合并

    func testValidatedPreferenceKeyAcceptsOnlyStableSlugs() {
        XCTAssertEqual(
            MemoryExtractor.validatedPreferenceKey("preference.coffee_1"),
            "preference.coffee_1"
        )
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey(nil))
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey(""))
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey("coffee"))
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey("Preference.Coffee"))
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey("preference.咖啡"))

        let maxKey = "preference." + String(repeating: "a", count: 37)
        XCTAssertEqual(maxKey.count, 48)
        XCTAssertEqual(MemoryExtractor.validatedPreferenceKey(maxKey), maxKey)
        XCTAssertNil(MemoryExtractor.validatedPreferenceKey(maxKey + "a"), "超过 48 字符不合法")
    }

    func testInvalidPreferenceKeyDoesNotMerge() {
        _ = MemoryExtractor.write(preference("喜欢喝美式", key: "Coffee"), to: hub)
        _ = MemoryExtractor.write(preference("喜欢喝拿铁", key: "Coffee"), to: hub)

        let facts = hub.facts(layers: [.profile])
        XCTAssertEqual(facts.count, 2, "非法 key 按 nil 处理，不能误合并")
    }

    func testNonPreferenceKindIgnoresKey() {
        let draft = MemoryExtractor.Draft(
            layer: "recentFocus",
            text: "在准备面试",
            kind: "event",
            key: "preference.interview"
        )
        var changed = draft
        changed.text = "在准备二面"

        _ = MemoryExtractor.write(draft, to: hub)
        _ = MemoryExtractor.write(changed, to: hub)

        XCTAssertEqual(hub.facts(layers: [.recent]).count, 2, "只有偏好层才使用 key")
    }

    // MARK: - 提示词

    func testSystemPromptIncludesExistingPreferenceKeys() {
        let prompt = MemoryExtractor.systemPrompt(
            existingPreferenceKeys: ["preference.coffee", "preference.tea", "preference.coffee"]
        )
        XCTAssertTrue(prompt.contains("已有偏好 key"))
        XCTAssertTrue(prompt.contains("preference.coffee"))
        XCTAssertTrue(prompt.contains("preference.tea"))
        XCTAssertTrue(prompt.contains("preference.<英文小写 slug>"))
        XCTAssertEqual(
            prompt.components(separatedBy: "preference.coffee").count - 1,
            1,
            "已有 key 去重后只出现一次"
        )
    }
}