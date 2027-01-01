import XCTest
@testable import GameMate

/// `BriefingRunner`：今日幂等去重、静默时段拦截、未配 Key 本地降级、订阅主题开关。
@MainActor
final class BriefingRunnerTests: XCTestCase {

    // MARK: - 测试替身

    @MainActor
    private final class StubProvider: BriefingDataProviding {
        var githubFacts: [BriefingFact] = []
        var stockFacts: [BriefingFact] = []
        var keywordFacts: [BriefingFact] = []
        var helloFacts: [BriefingFact] = []
        var githubCallCount = 0
        var helloCallCount = 0

        func githubTrending(limit: Int) async -> [BriefingFact] {
            githubCallCount += 1
            return Array(githubFacts.prefix(limit))
        }

        func watchlist(codes: [String]) async -> [BriefingFact] { stockFacts }

        func keywordDigest(keywords: [String]) async -> [BriefingFact] { keywordFacts }

        func helloGitHub(limit: Int) async -> [BriefingFact] {
            helloCallCount += 1
            return Array(helloFacts.prefix(limit))
        }

        var customFacts: [BriefingFact] = []
        var customCallCount = 0
        var lastCustomTopic: BriefingTopic?

        func customDigest(topic: BriefingTopic) async -> [BriefingFact] {
            customCallCount += 1
            lastCustomTopic = topic
            return customFacts
        }
    }

    @MainActor
    private final class StubSummarizer: BriefingSummarizing {
        var body: String?
        var callCount = 0

        func summarize(topic: BriefingTopic, facts: [BriefingFact]) async -> String? {
            callCount += 1
            return body
        }
    }

    // MARK: - 夹具

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    /// 每个用例开始前清掉，避免上一个用例的简报串进来
    private let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("briefing-runner-tests.json")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components) ?? Date()
    }

    private func makeInbox() -> BriefingInboxStore {
        try? FileManager.default.removeItem(at: fileURL)
        return BriefingInboxStore(fileURL: fileURL, calendar: calendar)
    }

    /// 通知单测用独立的账本，不碰 App 真实的 `ProactiveBus.shared`
    private func makeBus() -> (ProactiveBus, UserDefaults, String) {
        let suite = "BriefingRunnerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (ProactiveBus(defaults: defaults, storageKey: "test.brief.bus"), defaults, suite)
    }

    private func briefingItem(now: Date) -> BriefingItem {
        BriefingItem(
            topicId: UUID(),
            topicTitle: "每日 GitHub 涨星",
            generatedAt: now,
            dayKey: BriefingRules.dayKey(now, calendar: calendar),
            summaryLine: "一条摘要",
            markdownBody: "正文"
        )
    }

    /// 只有 GitHub 主题启用，时间设在 09:00
    private func makeTopic(_ inbox: BriefingInboxStore) -> BriefingTopic {
        var topic = inbox.topics.first { $0.kind == .githubTrending } ?? BriefingTopic(kind: .githubTrending)
        topic.hour = 9
        topic.minute = 0
        topic.isEnabled = true
        inbox.upsert(topic)
        return topic
    }

    private func facts() -> [BriefingFact] {
        [
            BriefingFact(
                title: "owner/repo",
                detail: "一个把渲染管线拆开的项目。",
                url: "https://github.com/owner/repo",
                tags: ["今天 +1,234 星", "Swift"]
            ),
            BriefingFact(
                title: "another/repo",
                detail: "另一个项目的简介。",
                url: "https://github.com/another/repo",
                tags: ["今天 +900 星"]
            )
        ]
    }

    // MARK: - 生成

    func testRunCatchUpGeneratesOneItemAfterSlot() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        XCTAssertEqual(produced.count, 1)
        XCTAssertEqual(inbox.items.count, 1)
        XCTAssertEqual(inbox.unreadCount, 1)
        XCTAssertNotNil(runner.lastRunAt)
        XCTAssertEqual(runner.lastCatchUpCount, 1)
    }

    func testBeforeSlotNothingIsGenerated() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 8, 30))
        XCTAssertTrue(produced.isEmpty)
        XCTAssertTrue(inbox.items.isEmpty)
        XCTAssertEqual(provider.githubCallCount, 0, "没到点不该发网络请求")
    }

    // MARK: - 幂等

    func testSecondRunSameDayIsSkipped() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let first = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        XCTAssertEqual(first.count, 1)
        let callsAfterFirst = provider.githubCallCount

        let second = await runner.runCatchUp(now: date(2026, 3, 10, 16))
        XCTAssertTrue(second.isEmpty, "同一天同一主题只跑一次")
        XCTAssertEqual(provider.githubCallCount, callsAfterFirst)
        XCTAssertEqual(inbox.items.count, 1)
    }

    func testNextDayRunsAgain() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        _ = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        _ = await runner.runCatchUp(now: date(2026, 3, 11, 10))
        XCTAssertEqual(inbox.items.count, 2)
    }

    // MARK: - 静默期

    func testQuietHoursBlockGeneration() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let lateNight = await runner.runCatchUp(now: date(2026, 3, 10, 23, 30))
        XCTAssertTrue(lateNight.isEmpty, "23:00–07:00 不该生成")
        let earlyMorning = await runner.runCatchUp(now: date(2026, 3, 10, 6, 30))
        XCTAssertTrue(earlyMorning.isEmpty)
        XCTAssertTrue(inbox.items.isEmpty)
        XCTAssertEqual(provider.githubCallCount, 0)
    }

    func testQuietHoursHelperMatchesGate() {
        XCTAssertTrue(BriefingRules.isQuiet(date(2026, 3, 10, 23, 30), calendar: calendar))
        XCTAssertTrue(BriefingRules.isQuiet(date(2026, 3, 10, 6, 59), calendar: calendar))
        XCTAssertFalse(BriefingRules.isQuiet(date(2026, 3, 10, 7, 0), calendar: calendar))
        XCTAssertFalse(BriefingRules.isQuiet(date(2026, 3, 10, 10, 0), calendar: calendar))
    }

    // MARK: - 通知准入（统一走 ProactiveBus）

    /// 静默时段（23:00–07:00）连通知都不该排
    func testBriefNotificationRejectedDuringQuietHours() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(2026, 3, 10, 23, 30)
        let request = BriefingNotifier.deliveryRequest(
            for: [briefingItem(now: now)],
            now: now,
            calendar: calendar
        )
        XCTAssertFalse(bus.admit(request, now: now, calendar: calendar).accepted)
    }

    /// 全天 3 条已被别的主动触达占满：简报不再加塞
    func testBriefNotificationRejectedWhenDailyBudgetIsFull() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        for (hour, key) in [(8, "habit-morning"), (13, "habit-midday"), (19, "habit-evening")] {
            bus.recordScheduled(
                ProactiveRequest(
                    source: .threeSlotReminder,
                    key: key,
                    date: date(2026, 3, 10, hour)
                ),
                now: date(2026, 3, 10, 7),
                calendar: calendar
            )
        }

        let now = date(2026, 3, 10, 10)
        let request = BriefingNotifier.deliveryRequest(
            for: [briefingItem(now: now)],
            now: now,
            calendar: calendar
        )
        XCTAssertFalse(
            bus.admit(request, now: now, calendar: calendar).accepted,
            "预算满了还发，会突破全天 3 条"
        )
    }

    /// 同一天同一批简报只发一次：重复的 key 直接被拒
    func testBriefNotificationRejectsDuplicateContent() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(2026, 3, 10, 10)
        let request = BriefingNotifier.deliveryRequest(
            for: [briefingItem(now: now)],
            now: now,
            calendar: calendar
        )
        XCTAssertTrue(bus.admit(request, now: now, calendar: calendar).accepted)
        bus.recordDelivered(request, now: now, calendar: calendar)

        XCTAssertFalse(
            bus.admit(request, now: now.addingTimeInterval(60), calendar: calendar).accepted
        )
    }

    /// 正常时段：准入通过，记账后同一份简报不能再发
    func testBriefNotificationPassesAndRecords() {
        let (bus, defaults, suite) = makeBus()
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = date(2026, 3, 10, 10)
        let request = BriefingNotifier.deliveryRequest(
            for: [briefingItem(now: now)],
            now: now,
            calendar: calendar
        )

        let admission = bus.admit(request, now: now, calendar: calendar)
        XCTAssertTrue(admission.accepted)
        XCTAssertTrue(admission.evictedKeys.isEmpty)

        bus.recordDelivered(request, now: now, calendar: calendar)
        XCTAssertFalse(
            bus.admit(request, now: now, calendar: calendar).accepted,
            "记账之后同一 key 应该被去重拒掉"
        )
    }

    // MARK: - 降级

    func testLocalDegradeWhenSummarizerReturnsNil() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let summarizer = StubSummarizer()
        summarizer.body = nil
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: summarizer,
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        let item = try? XCTUnwrap(produced.first)
        XCTAssertNotNil(item)
        let body = item?.markdownBody ?? ""
        XCTAssertFalse(body.isEmpty, "没配 Key 也要有本地结构化正文")
        XCTAssertTrue(body.contains("owner/repo"), "本地汇总必须包含真实素材")
        XCTAssertTrue(body.contains("## "), "本地汇总是结构化 Markdown")
        XCTAssertEqual(summarizer.callCount, 1, "降级也要先问一次润色器")
        XCTAssertEqual(item?.sources.count, 2, "来源要落成可点击列表")
    }

    func testModelBodyIsPreferredWhenAvailable() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let summarizer = StubSummarizer()
        summarizer.body = "## 模型写的标题\n\n模型写的正文。"
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: summarizer,
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        XCTAssertTrue(produced.first?.markdownBody.contains("模型写的正文") == true)
    }

    func testEmptyFactsSkipsAndRecordsHonestError() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = []
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        XCTAssertTrue(produced.isEmpty)
        XCTAssertTrue(inbox.items.isEmpty)
        XCTAssertNotNil(runner.lastError)
    }

    // MARK: - 订阅开关

    func testDisabledTopicNeverRuns() async {
        let inbox = makeInbox()
        var topic = makeTopic(inbox)
        topic.isEnabled = false
        inbox.upsert(topic)

        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 10))
        XCTAssertTrue(produced.isEmpty)
        XCTAssertEqual(provider.githubCallCount, 0)
    }

    func testPendingTopicCountReflectsDueTopics() async {
        let inbox = makeInbox()
        _ = makeTopic(inbox)
        let runner = BriefingRunner(
            inbox: inbox,
            provider: StubProvider(),
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        // 只有 GitHub 主题是 09:00，其余默认主题 15:30 / 21:00 还没到
        XCTAssertEqual(runner.pendingTopicCount(now: date(2026, 3, 10, 10)), 1)
        XCTAssertEqual(runner.pendingTopicCount(now: date(2026, 3, 10, 8, 30)), 0)
        XCTAssertEqual(runner.pendingTopicCount(now: date(2026, 3, 10, 23, 30)), 0, "静默期不算待生成")
    }

    // MARK: - 手动生成

    func testRunManuallyIgnoresScheduleButKeepsIdempotency() async {
        let inbox = makeInbox()
        let topic = makeTopic(inbox)
        let provider = StubProvider()
        provider.githubFacts = facts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        // 08:00 还没到 09:00，但手动可以生成
        let manual = await runner.runManually(topic: topic, now: date(2026, 3, 10, 8))
        XCTAssertNotNil(manual)
        XCTAssertEqual(inbox.items.count, 1)

        // 再点一次拿回已有的那份，不重复写
        let again = await runner.runManually(topic: topic, now: date(2026, 3, 10, 8, 30))
        XCTAssertEqual(again?.id, manual?.id)
        XCTAssertEqual(inbox.items.count, 1)
    }

    func testRunManuallyIsBlockedInQuietHours() async {
        let inbox = makeInbox()
        let topic = makeTopic(inbox)
        let runner = BriefingRunner(
            inbox: inbox,
            provider: StubProvider(),
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let result = await runner.runManually(topic: topic, now: date(2026, 3, 10, 23, 30))
        XCTAssertNil(result)
        XCTAssertTrue(inbox.items.isEmpty)
        XCTAssertTrue((runner.lastError ?? "").contains("静默"))
    }

    // MARK: - 排程

    func testNextRunDatePrefersTodaysRemainingSlot() {
        let inbox = makeInbox()
        let now = date(2026, 3, 10, 10)
        let next = BriefingRules.nextRunDate(
            topics: inbox.topics,
            now: now,
            generatedToday: [],
            calendar: calendar
        )
        XCTAssertNotNil(next)
        let hour = calendar.component(.hour, from: next ?? now)
        XCTAssertEqual(hour, 15, "10 点时最近的一班是 15:30 的自选股摘要")
    }

    func testNextRunDateIsNilWhenNothingEnabled() {
        let topics = BriefingTopic.defaults().map { topic -> BriefingTopic in
            var copy = topic
            copy.isEnabled = false
            return copy
        }
        XCTAssertNil(BriefingRules.nextRunDate(topics: topics, now: Date(), generatedToday: []))
    }

    // MARK: - 本地汇总文案

    func testLocalMarkdownKeepsEveryFact() {
        let topic = BriefingTopic(kind: .githubTrending)
        let body = BriefingComposer.localMarkdown(topic: topic, facts: facts(), generatedAt: date(2026, 3, 10, 10))
        XCTAssertTrue(body.contains("owner/repo"))
        XCTAssertTrue(body.contains("another/repo"))
        XCTAssertTrue(body.contains("https://github.com/owner/repo"))
        XCTAssertTrue(body.contains("今天 +1,234 星"))
    }

    func testSummaryLineIsShortAndHonest() {
        let topic = BriefingTopic(kind: .githubTrending)
        XCTAssertEqual(BriefingComposer.summaryLine(topic: topic, facts: []), "今天没查到新内容")
        let line = BriefingComposer.summaryLine(topic: topic, facts: facts())
        XCTAssertTrue(line.contains("等 2 条"))
        XCTAssertLessThanOrEqual(line.count, 40)
    }

    func testFirstSentenceStripsMarkdownMarks() {
        let sentence = BriefingComposer.firstSentence(of: "**加粗**的正文。下一句", limit: 40)
        XCTAssertFalse(sentence.contains("*"))
        XCTAssertTrue(sentence.hasSuffix("。"))
        XCTAssertEqual(BriefingComposer.firstSentence(of: "## 标题\n正文。", limit: 40), "标题")
    }

    func testCleanedModelBodyStripsCodeFence() {
        let cleaned = BriefingComposer.cleanedModelBody("```markdown\n## 标题\n正文\n```")
        XCTAssertEqual(cleaned, "## 标题\n正文")
    }

    func testSourcesAreDeduplicated() {
        let duplicated = [
            BriefingFact(title: "A", url: "https://example.com/a"),
            BriefingFact(title: "B", url: "https://example.com/a"),
            BriefingFact(title: "C", url: nil)
        ]
        let sources = BriefingComposer.sources(from: duplicated)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources.first?.domain, "example.com")
    }
}
