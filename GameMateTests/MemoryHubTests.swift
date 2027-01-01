import XCTest
@testable import GameMate

/// MemoryHub 契约：五层聚合、迁移幂等、key 去重、冲突隐藏、删除与提示词 golden。
@MainActor
final class MemoryHubTests: XCTestCase {
    private var urls: [URL] = []
    private var hubURL: URL!
    private var hub: MemoryHub!
    private var rules: UserRuleStore!
    private var loops: OpenLoopStore!

    override func setUp() {
        super.setUp()
        AssistantMemory.clear()

        rules = UserRuleStore(fileURL: tempURL("rules"))
        loops = OpenLoopStore(fileURL: tempURL("loops"))
        hubURL = tempURL("hub")
        hub = MemoryHub(fileURL: hubURL, rules: rules, openLoops: loops)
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

    private func seed(_ facts: [AssistantMemoryFact]) {
        AssistantMemory.merge(facts)
    }

    // MARK: - 迁移

    func testMigrationImportsLegacyLayersOnceAndHidesDislike() {
        let now = Date()
        seed([
            AssistantMemoryFact(
                text: "用户常驻上海",
                kind: .preference,
                createdAt: now,
                key: "city",
                updatedAt: now,
                layer: .longTerm
            ),
            AssistantMemoryFact(
                text: "最近在准备面试",
                kind: .event,
                createdAt: now,
                key: "interview",
                updatedAt: now,
                layer: .recentFocus,
                expiresAt: now.addingTimeInterval(7 * 24 * 3600)
            ),
            AssistantMemoryFact(
                text: "用户常在晚上写代码",
                kind: .event,
                createdAt: now,
                key: "night",
                updatedAt: now,
                layer: .patterns
            ),
            AssistantMemoryFact(
                text: "少看 AI 新闻",
                kind: .event,
                createdAt: now,
                key: "dislike:ai-news",
                updatedAt: now,
                layer: .patterns
            )
        ])
        XCTAssertNotNil(rules.add("先给结论", now: now))
        XCTAssertNotNil(loops.add(
            OpenLoopCandidate(
                content: "整理房间",
                evidence: "用户说回头整理",
                strength: .strong,
                dueAt: nil,
                topicKey: "room"
            ),
            source: .conversation,
            now: now
        ))

        XCTAssertTrue(hub.migrateIfNeeded())

        let all = hub.facts(includeHidden: true, now: now)
        XCTAssertEqual(all.filter { $0.layer == .profile }.map(\.text), ["用户常驻上海"])
        XCTAssertEqual(
            Set(all.filter { $0.layer == .recent }.map(\.text)),
            ["最近在准备面试", "整理房间"]
        )
        XCTAssertEqual(
            Set(all.filter { $0.layer == .pattern }.map(\.text)),
            ["用户常在晚上写代码", "少看 AI 新闻"]
        )
        XCTAssertEqual(all.filter { $0.layer == .rule }.map(\.text), ["先给结论"])

        let dislike = all.first { $0.text == "少看 AI 新闻" }
        XCTAssertEqual(dislike?.hidden, true, "dislike: 旧事实必须标记 hidden")
        XCTAssertEqual(dislike?.key, "dislike:ai-news")
        XCTAssertEqual(dislike?.userEditable, true)

        XCTAssertFalse(hub.facts(now: now).contains { $0.text == "少看 AI 新闻" })
        XCTAssertFalse(hub.memoryPromptContext(now: now).contains("少看 AI 新闻"))
        XCTAssertFalse(hub.memoryFacts(now: now).contains { $0.text == "少看 AI 新闻" })

        let count = all.count
        XCTAssertFalse(hub.migrateIfNeeded(), "二次迁移不应重复执行")
        XCTAssertEqual(hub.facts(includeHidden: true, now: now).count, count)
    }

    // MARK: - 去重与冲突

    func testRememberUpdatesByKeyAndKeepsLatest() {
        let now = Date()
        let first = hub.remember("上海", layer: .profile, source: "test", key: "city", now: now)
        let second = hub.remember(
            "北京",
            layer: .profile,
            source: "test",
            key: "city",
            now: now.addingTimeInterval(60)
        )

        XCTAssertNotNil(first)
        XCTAssertNotNil(second)

        let city = hub.facts(layers: [.profile], now: now).filter { $0.key == "city" }
        XCTAssertEqual(city.count, 1, "同 key 只保留一条")
        XCTAssertEqual(city.first?.text, "北京")
        XCTAssertEqual(city.first?.id, first?.id, "更新应落在同一条事实")
        XCTAssertEqual(city.first?.source, "test")
    }

    func testRememberDeduplicatesSameTextWithoutKey() {
        XCTAssertNotNil(hub.remember("同一句话", layer: .profile, source: "test"))
        XCTAssertNotNil(hub.remember("同一句话", layer: .profile, source: "test"))
        XCTAssertEqual(hub.facts(layers: [.profile]).count, 1)
    }

    /// 规则正文允许换行，Hub 不能像记忆那样压成单行。
    func testRuleKeepsInternalNewlines() {
        let rule = hub.remember("第一行\n第二行", layer: .rule, source: "manual")
        XCTAssertEqual(rule?.text, "第一行\n第二行")
        XCTAssertEqual(hub.rules.first?.displayText, "第一行\n第二行")
    }

    func testRuleOverridesPatternAndPatternOverridesProfile() {
        let now = Date()
        // AssistantMemory.add 自己会按 key 跨层覆盖；同 key 跨层数据来自备份合并等旧入口，
        // 用 merge 构造出真实存在的两层同 key 事实。
        seed([
            AssistantMemoryFact(
                text: "profile text",
                kind: .preference,
                createdAt: now,
                key: "topic",
                updatedAt: now,
                layer: .longTerm
            ),
            AssistantMemoryFact(
                text: "pattern text",
                kind: .event,
                createdAt: now,
                key: "topic",
                updatedAt: now.addingTimeInterval(1),
                layer: .patterns
            )
        ])

        var sameKey = hub.facts(includeHidden: true, now: now).filter { $0.key == "topic" }
        XCTAssertEqual(sameKey.count, 2)
        XCTAssertEqual(sameKey.first { $0.layer == .profile }?.hidden, true)
        XCTAssertEqual(sameKey.first { $0.layer == .pattern }?.hidden, false)
        XCTAssertEqual(
            hub.facts(now: now).filter { $0.key == "topic" }.map(\.layer),
            [.pattern]
        )

        // 规则没有独立 key：正文就是 key，所以正文与同 key 的推断冲突。
        XCTAssertNotNil(hub.remember("topic", layer: .rule, source: "test", now: now))
        sameKey = hub.facts(includeHidden: true, now: now).filter { $0.key == "topic" }
        XCTAssertEqual(sameKey.count, 3)
        XCTAssertEqual(sameKey.first { $0.layer == .rule }?.hidden, false)
        XCTAssertTrue(sameKey.filter { $0.layer != .rule }.allSatisfy(\.hidden))
        XCTAssertEqual(
            hub.facts(now: now).filter { $0.key == "topic" }.map(\.layer),
            [.rule]
        )
        XCTAssertFalse(hub.memoryPromptContext(now: now).contains("pattern text"))
    }

    // MARK: - 删除

    func testForgetSingleAndWholeLayer() throws {
        let now = Date()
        let profile = try XCTUnwrap(hub.remember("临时偏好", layer: .profile, source: "test", key: "temp", now: now))
        let pattern = try XCTUnwrap(hub.remember("临时规律", layer: .pattern, source: "test", key: "temp2", now: now))

        XCTAssertTrue(hub.forget(id: profile.id, now: now))
        XCTAssertFalse(hub.facts(includeHidden: true, now: now).contains { $0.id == profile.id })
        XCTAssertFalse(hub.memoryPromptContext(now: now).contains(profile.text))

        XCTAssertEqual(hub.forgetAll(layer: .pattern), 1)
        XCTAssertTrue(hub.facts(layers: [.pattern], includeHidden: true, now: now).isEmpty)
        XCTAssertFalse(hub.memoryPromptContext(now: now).contains(pattern.text))

        XCTAssertNotNil(hub.remember("一条规则", layer: .rule, source: "test", now: now))
        XCTAssertEqual(hub.forgetAll(layer: .rule), 1)
        XCTAssertTrue(hub.rules.isEmpty)
    }

    func testForgetUnknownIDReturnsFalse() {
        XCTAssertFalse(hub.forget(id: UUID()))
    }

    // MARK: - 提示词 golden

    func testMemoryPromptContextMatchesLegacyGolden() {
        let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
        seed([
            AssistantMemoryFact(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                text: "用户常驻上海",
                kind: .preference,
                createdAt: base,
                key: "city",
                updatedAt: base.addingTimeInterval(10),
                layer: .longTerm,
                pinned: true
            ),
            AssistantMemoryFact(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                text: "用户喜欢 Swift",
                kind: .preference,
                createdAt: base,
                key: "swift",
                updatedAt: base,
                layer: .longTerm
            ),
            AssistantMemoryFact(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                text: "最近在准备面试",
                kind: .event,
                createdAt: base,
                key: "interview",
                updatedAt: base,
                layer: .recentFocus,
                pinned: true
            ),
            AssistantMemoryFact(
                id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
                text: "用户常在晚上写代码",
                kind: .event,
                createdAt: base,
                key: "night",
                updatedAt: base,
                layer: .patterns
            )
        ])

        let expected = """
        【长期偏好】
        - 用户常驻上海
        - 用户喜欢 Swift
        【近期惦记】
        - 最近在准备面试
        【行为规律】
        - 用户常在晚上写代码
        """

        XCTAssertEqual(AssistantMemory.promptContext(), expected)
        XCTAssertEqual(hub.memoryPromptContext(now: base), expected)
    }

    func testPromptContextKeepsRuleBlockBeforeMemoryBlock() {
        let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
        seed([
            AssistantMemoryFact(
                text: "用户常驻上海",
                kind: .preference,
                createdAt: base,
                key: "city",
                updatedAt: base,
                layer: .longTerm
            )
        ])
        XCTAssertNotNil(rules.add("先给结论", now: base))

        let memory = """
        【长期偏好】
        - 用户常驻上海
        """
        let expected = rules.promptFragment + "\n\n" + memory
        // `AssistantViewModel` 仍按「规则 → 记忆」的旧位置分段拼接。
        let composed = [hub.rulePromptFragment, hub.memoryPromptContext(now: base)]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        XCTAssertEqual(composed, expected)
    }

    func testRelevantFactsMatchesLegacyRanking() {
        let now = Date()
        seed([
            AssistantMemoryFact(text: "用户常驻上海", kind: .preference, createdAt: now, layer: .longTerm),
            AssistantMemoryFact(text: "用户喜欢 Swift", kind: .preference, createdAt: now, layer: .longTerm),
            AssistantMemoryFact(text: "最近在准备上海的工作面试", kind: .event, createdAt: now, layer: .recentFocus)
        ])

        let legacy = AssistantMemory.relevantFacts(for: "上海天气", limit: 3)
        let hubFacts = hub.relevantFacts(for: "上海天气", limit: 3, now: now)
        XCTAssertEqual(legacy.map(\.id), hubFacts.map(\.id))
    }

    // MARK: - 入口计数

    /// 设置页「鲸记得什么」与记忆中心共用 `memoryFacts()`：
    /// 隐藏项（旧 dislike、冲突被压低等）不计数，两边条数才不会打架。
    func testMemoryFactsExcludesHiddenSoEntryCountMatchesCenter() {
        let now = Date()
        seed([
            AssistantMemoryFact(
                text: "用户常驻上海",
                kind: .preference,
                createdAt: now,
                layer: .longTerm
            ),
            AssistantMemoryFact(
                text: "少看 AI 新闻",
                kind: .event,
                createdAt: now,
                key: "dislike:ai-news",
                updatedAt: now,
                layer: .patterns
            )
        ])

        let visible = hub.memoryFacts(now: now)
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(
            visible.count,
            AssistantMemory.load().filter { !$0.isLegacyDislike }.count
        )
    }

    // MARK: - 旧状态文件兼容

    /// 旧文件里的 `summaries`（含 `layer: "summary"` 与未知层）不能被当成损坏：
    /// 其它字段照常读入，摘要字段解码后丢弃，下一次保存自然消失。
    func testLegacyStateFileWithSummariesStillLoadsAndDropsThem() throws {
        let now = Date()
        let profileID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        AssistantMemory.merge([
            AssistantMemoryFact(
                id: profileID,
                text: "用户常驻上海",
                kind: .preference,
                createdAt: now,
                key: "city",
                updatedAt: now,
                layer: .longTerm
            )
        ])

        let legacy: [String: Any] = [
            "version": 1,
            "migrated": true,
            "hiddenDislikeIDs": [],
            "sourceOverrides": [profileID.uuidString: "backup"],
            "summaries": [
                [
                    "id": UUID().uuidString,
                    "layer": "summary",
                    "key": "conversation-recap",
                    "text": "第一段旧摘要",
                    "source": "conversation-recap",
                    "createdAt": 700_000_000.0,
                    "updatedAt": 700_000_000.0,
                    "confidence": 0.8,
                    "hidden": false,
                    "userEditable": false
                ],
                [
                    "id": UUID().uuidString,
                    "layer": "ancient",
                    "key": "unknown-layer",
                    "text": "未知层记录",
                    "source": "legacy",
                    "createdAt": 700_000_000.0,
                    "updatedAt": 700_000_000.0
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: hubURL)

        let reloaded = MemoryHub(
            fileURL: hubURL,
            rules: UserRuleStore(fileURL: tempURL("legacy-rules")),
            openLoops: OpenLoopStore(fileURL: tempURL("legacy-loops"))
        )

        // 迁移标记与来源覆盖都还在 → 整份文件没有被判损坏。
        XCTAssertFalse(reloaded.migrateIfNeeded())
        let facts = reloaded.facts(now: now)
        XCTAssertEqual(facts.count, 1, "摘要与未知层不进入事实列表")
        XCTAssertEqual(facts.first?.text, "用户常驻上海")
        XCTAssertEqual(facts.first?.source, "backup")

        // 下一次保存时 summaries 字段自然消失。
        XCTAssertNotNil(reloaded.remember("喜欢 Swift", layer: .profile, source: "test", key: "swift", now: now))
        let saved = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: hubURL)) as? [String: Any]
        )
        XCTAssertNil(saved["summaries"])
    }
}