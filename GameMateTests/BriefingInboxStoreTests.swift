import XCTest
@testable import GameMate

/// `BriefingInboxStore`：编解码与旧数据兼容、按日分组、已读/入库状态、60 天与 120 条裁剪。
@MainActor
final class BriefingInboxStoreTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components) ?? Date()
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("briefing-test-" + UUID().uuidString + ".json")
    }

    private func makeInbox(_ url: URL) -> BriefingInboxStore {
        BriefingInboxStore(fileURL: url, calendar: calendar)
    }

    // MARK: - 默认主题

    func testDefaultTopicsAreActivePresets() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        XCTAssertEqual(inbox.topics.count, 2)
        XCTAssertEqual(
            Set(inbox.topics.map(\.kind)),
            [.stockWatch, .keywordDigest]
        )
        XCTAssertTrue(inbox.topics.allSatisfy(\.isEnabled))
        XCTAssertEqual(inbox.enabledTopics.count, 2)
    }

    func testRetiredSubscriptionDoesNotDropHistoryOrCustomRepositories() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let legacyID = UUID()
        let json = """
        {"topics":[
            {"id":"\(legacyID.uuidString)","kind":"githubTrending","isEnabled":true},
            {"kind":"custom","customBase":"github","prompt":"我关注的开源项目"}
        ],"items":[
            {"id":"\(UUID().uuidString)","topicId":"\(legacyID.uuidString)","topicTitle":"旧版简报",
             "generatedAt":0,"dayKey":"2001-01-01","summaryLine":"摘要","markdownBody":"旧内容"}
        ]}
        """
        try Data(json.utf8).write(to: url)
        let inbox = makeInbox(url)
        XCTAssertEqual(inbox.topics.map(\.kind), [.custom])
        XCTAssertEqual(inbox.enabledTopics.first?.customBase, .github)
        XCTAssertEqual(inbox.items.first?.markdownBody, "旧内容")
        inbox.upsert(BriefingTopic(id: legacyID, kind: .githubTrending))
        XCTAssertNil(inbox.topic(id: legacyID))
    }

    func testDefaultKeywordTopicCarriesKeywords() {
        let topic = BriefingTopic.defaults().first { $0.kind == .keywordDigest }
        XCTAssertEqual(topic?.keywords, ["AI 编程", "独立游戏"])
        XCTAssertEqual(topic?.scheduleText, "每天 21:00")
    }

    // MARK: - 简报写入

    func testAddItemUpdatesUnreadCount() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        let topic = inbox.topics[0]
        let item = BriefingItem(
            topicId: topic.id,
            topicTitle: topic.title,
            generatedAt: date(2026, 3, 10),
            markdownBody: "正文"
        )
        XCTAssertNotNil(inbox.add(item, now: date(2026, 3, 10)))
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.unreadCount, 1)
        XCTAssertFalse(inbox.isEmpty)
    }

    func testSameTopicSameDayIsIdempotent() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = inbox.topics[0]

        let first = BriefingItem(topicId: topic.id, topicTitle: topic.title, generatedAt: date(2026, 3, 10))
        XCTAssertNotNil(inbox.add(first, now: date(2026, 3, 10)))

        let second = BriefingItem(topicId: topic.id, topicTitle: topic.title, generatedAt: date(2026, 3, 10, 12))
        XCTAssertNil(inbox.add(second, now: date(2026, 3, 10)), "同主题同一天只能留一份")
        XCTAssertEqual(inbox.items.count, 1)
    }

    func testDifferentTopicOrDifferentDayIsAllowed() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let first = inbox.topics[0]
        let second = inbox.topics[1]

        XCTAssertNotNil(inbox.add(
            BriefingItem(topicId: first.id, topicTitle: first.title, generatedAt: date(2026, 3, 10)),
            now: date(2026, 3, 10)
        ))
        // 同一天换一个主题
        XCTAssertNotNil(inbox.add(
            BriefingItem(topicId: second.id, topicTitle: second.title, generatedAt: date(2026, 3, 10, 15)),
            now: date(2026, 3, 10)
        ))
        // 同一个主题换一天
        XCTAssertNotNil(inbox.add(
            BriefingItem(topicId: first.id, topicTitle: first.title, generatedAt: date(2026, 3, 11)),
            now: date(2026, 3, 11)
        ))
        XCTAssertEqual(inbox.items.count, 3)
    }

    func testGeneratedTopicIDsAndHasItem() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = inbox.topics[0]
        let now = date(2026, 3, 10)
        let key = BriefingRules.dayKey(now, calendar: calendar)

        XCTAssertFalse(inbox.hasItem(topicId: topic.id, dayKey: key))
        _ = inbox.add(BriefingItem(topicId: topic.id, topicTitle: topic.title, generatedAt: now), now: now)

        XCTAssertTrue(inbox.hasItem(topicId: topic.id, dayKey: key))
        XCTAssertEqual(inbox.generatedTopicIDs(dayKey: key), [topic.id])
        XCTAssertEqual(inbox.todayItems(now: now).count, 1)
    }

    // MARK: - 状态

    func testMarkReadAndMarkAllRead() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = inbox.topics[0]
        let item = BriefingItem(topicId: topic.id, topicTitle: topic.title, generatedAt: date(2026, 3, 10))
        _ = inbox.add(item, now: date(2026, 3, 10))

        XCTAssertEqual(inbox.unreadCount, 1)
        inbox.markRead(id: item.id)
        XCTAssertEqual(inbox.unreadCount, 0)

        inbox.markRead(id: item.id, read: false)
        XCTAssertEqual(inbox.unreadCount, 1)

        inbox.markAllRead()
        XCTAssertEqual(inbox.unreadCount, 0)
    }

    func testMarkSavedToKnowledgeBase() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = inbox.topics[0]
        let item = BriefingItem(topicId: topic.id, topicTitle: topic.title, generatedAt: date(2026, 3, 10))
        _ = inbox.add(item, now: date(2026, 3, 10))

        XCTAssertFalse(inbox.item(id: item.id)?.savedToKnowledgeBase ?? true)
        inbox.markSavedToKnowledgeBase(id: item.id)
        XCTAssertTrue(inbox.item(id: item.id)?.savedToKnowledgeBase ?? false)
    }

    func testRemoveDeletesOnlyThatItem() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let a = inbox.topics[0]
        let b = inbox.topics[1]
        let first = BriefingItem(topicId: a.id, topicTitle: a.title, generatedAt: date(2026, 3, 10))
        let second = BriefingItem(topicId: b.id, topicTitle: b.title, generatedAt: date(2026, 3, 10, 15))
        _ = inbox.add(first, now: date(2026, 3, 10))
        _ = inbox.add(second, now: date(2026, 3, 10))

        inbox.remove(id: first.id)
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.items.first?.id, second.id)
    }

    // MARK: - 裁剪

    func testItemsOlderThanSixtyDaysArePruned() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let now = date(2026, 3, 10)
        let staleDate = calendar.date(byAdding: .day, value: -61, to: now) ?? now

        // 纯规则先验一遍
        let stale = BriefingItem(topicId: UUID(), topicTitle: "太旧了", generatedAt: staleDate)
        let fresh = BriefingItem(topicId: UUID(), topicTitle: "新的", generatedAt: now)
        let pruned = BriefingRules.pruned([stale, fresh], now: now, calendar: calendar)
        XCTAssertEqual(pruned.count, 1)
        XCTAssertEqual(pruned.first?.topicTitle, "新的")

        // 落盘库里也一样：加进来就被裁掉
        XCTAssertNotNil(inbox.add(fresh, now: now))
        XCTAssertNotNil(inbox.add(stale, now: now))
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.items.first?.topicTitle, "新的")
    }

    func testItemCountIsCappedAtOneHundredTwenty() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        for index in 0..<130 {
            let topic = BriefingTopic(kind: .helloGitHub, title: "主题 \(index)")
            let stamp = date(2026, 3, 10).addingTimeInterval(TimeInterval(index))
            let item = BriefingItem(
                topicId: topic.id,
                topicTitle: topic.title,
                generatedAt: stamp
            )
            _ = inbox.add(item, now: stamp)
        }
        XCTAssertEqual(inbox.items.count, BriefingRules.maxItems)
    }

    // MARK: - 分组

    func testGroupedByDayIsNewestFirst() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let a = inbox.topics[0]
        let b = inbox.topics[1]

        _ = inbox.add(BriefingItem(topicId: a.id, topicTitle: a.title, generatedAt: date(2026, 3, 9)), now: date(2026, 3, 10))
        _ = inbox.add(BriefingItem(topicId: b.id, topicTitle: b.title, generatedAt: date(2026, 3, 10)), now: date(2026, 3, 10))

        let groups = inbox.groupedByDay
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].dayKey, BriefingRules.dayKey(date(2026, 3, 10), calendar: calendar))
        XCTAssertEqual(groups[1].dayKey, BriefingRules.dayKey(date(2026, 3, 9), calendar: calendar))
    }

    func testGroupTitleUsesChineseRelativeDays() {
        let now = date(2026, 3, 10)
        let todayKey = BriefingRules.dayKey(now, calendar: calendar)
        let yesterdayKey = BriefingRules.dayKey(date(2026, 3, 9), calendar: calendar)
        XCTAssertEqual(BriefingRules.groupTitle(forDayKey: todayKey, now: now, calendar: calendar), "今天")
        XCTAssertEqual(BriefingRules.groupTitle(forDayKey: yesterdayKey, now: now, calendar: calendar), "昨天")
        XCTAssertEqual(
            BriefingRules.groupTitle(forDayKey: "2026-03-01", now: now, calendar: calendar),
            "3月1日"
        )
    }

    // MARK: - 编解码与兼容

    func testRoundTripKeepsTopicsAndItems() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }

        let first = makeInbox(url)
        let topic = first.topics[0]
        let item = BriefingItem(
            topicId: topic.id,
            topicTitle: topic.title,
            generatedAt: date(2026, 3, 10),
            summaryLine: "一句话摘要",
            markdownBody: "## 正文\n内容",
            sources: [ChatSourceLink(title: "来源", url: "https://example.com/a")],
            isRead: true,
            savedToKnowledgeBase: true
        )
        _ = first.add(item, now: date(2026, 3, 10))

        let second = makeInbox(url)
        XCTAssertEqual(second.items.count, 1)
        XCTAssertEqual(second.items[0].summaryLine, "一句话摘要")
        XCTAssertEqual(second.items[0].markdownBody, "## 正文\n内容")
        XCTAssertEqual(second.items[0].sources.count, 1)
        XCTAssertTrue(second.items[0].isRead)
        XCTAssertTrue(second.items[0].savedToKnowledgeBase)
        XCTAssertEqual(second.topics.count, first.topics.count)
    }

    func testLegacyBareArrayFileIsAccepted() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }

        let legacy = [
            BriefingItem(
                topicId: UUID(),
                topicTitle: "旧简报",
                generatedAt: Date(),
                markdownBody: "旧正文"
            )
        ]
        let data = try JSONEncoder().encode(legacy)
        try data.write(to: url)

        let inbox = makeInbox(url)
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.items[0].topicTitle, "旧简报")
        XCTAssertEqual(inbox.topics.count, 2, "缺主题时回落到两个默认主题")
    }

    func testMissingFieldsFallBackToDefaults() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }

        // 只有最少字段的旧 item / topic
        let json = """
        {
          "topics": [{"kind": "stockWatch"}],
          "items": [{"topicTitle": "只有标题", "generatedAt": 800000000}]
        }
        """
        try XCTUnwrap(json.data(using: .utf8)).write(to: url)

        let inbox = makeInbox(url)
        XCTAssertEqual(inbox.topics.count, 1)
        XCTAssertEqual(inbox.topics[0].kind, .stockWatch)
        XCTAssertFalse(inbox.topics[0].title.isEmpty, "标题缺字段时用主题默认名兜底")
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.items[0].topicTitle, "只有标题")
        XCTAssertFalse(inbox.items[0].isRead)
        XCTAssertFalse(inbox.items[0].savedToKnowledgeBase)
        XCTAssertTrue(inbox.items[0].sources.isEmpty)
    }

    func testCorruptFileDoesNotCrash() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap("这不是 JSON".data(using: .utf8)).write(to: url)

        let inbox = makeInbox(url)
        XCTAssertTrue(inbox.items.isEmpty)
        XCTAssertEqual(inbox.topics.count, 2)
    }

    // MARK: - 主题管理

    func testTopicUpsertAndToggleAndRemove() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        var topic = inbox.topics[0]
        topic.title = "我改过名字的主题"
        topic.hour = 6
        topic.minute = 45
        inbox.upsert(topic)
        XCTAssertEqual(inbox.topic(id: topic.id)?.title, "我改过名字的主题")
        XCTAssertEqual(inbox.topic(id: topic.id)?.scheduleText, "每天 06:45")

        inbox.setEnabled(false, forTopicID: topic.id)
        XCTAssertEqual(inbox.topic(id: topic.id)?.isEnabled, false)
        XCTAssertEqual(inbox.enabledTopics.count, 1)

        inbox.removeTopic(id: topic.id)
        XCTAssertNil(inbox.topic(id: topic.id))
        XCTAssertEqual(inbox.topics.count, 1)
    }

    func testAddTopicAndResetTopics() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        let added = inbox.addTopic(kind: .helloGitHub)
        XCTAssertEqual(inbox.topics.count, 3)
        XCTAssertTrue(inbox.topics.contains { $0.id == added.id })

        inbox.removeTopic(id: added.id)
        inbox.resetTopics()
        XCTAssertEqual(inbox.topics.count, 2)
    }

    func testKeywordCleaning() {
        XCTAssertEqual(
            BriefingTopic.cleanedKeywords(["", "  ", "AI 编程", "ai 编程", "独立游戏"]),
            ["AI 编程", "独立游戏"]
        )
        XCTAssertEqual(BriefingTopic.cleanedKeywords(Array(repeating: "词", count: 20)).count, 1)
    }

    // MARK: - dayKey

    func testDayKeyUsesLocalCalendarDay() {
        let key = BriefingRules.dayKey(date(2026, 3, 10, 23, 30), calendar: calendar)
        XCTAssertEqual(key, "2026-03-10")
        XCTAssertNotNil(BriefingRules.date(fromDayKey: key, calendar: calendar))
        XCTAssertNil(BriefingRules.date(fromDayKey: "2026-13", calendar: calendar))
    }
}