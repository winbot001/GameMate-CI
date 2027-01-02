import XCTest
@testable import GameMate

/// 自定义订阅：创建、持久化 round-trip、调度时间计算（每天 / 工作日 / 每周）与 prompt 组装。
@MainActor
final class BriefingCustomTopicTests: XCTestCase {

    // MARK: - 测试替身

    @MainActor
    private final class StubProvider: BriefingDataProviding {
        var customFacts: [BriefingFact] = []
        var customCallCount = 0
        var lastCustomTopic: BriefingTopic?

        func githubTrending(limit: Int) async -> [BriefingFact] { [] }
        func watchlist(codes: [String]) async -> [BriefingFact] { [] }
        func keywordDigest(keywords: [String]) async -> [BriefingFact] { [] }
        func helloGitHub(limit: Int) async -> [BriefingFact] { [] }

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
        var lastTopic: BriefingTopic?
        var lastFacts: [BriefingFact] = []

        func summarize(topic: BriefingTopic, facts: [BriefingFact]) async -> String? {
            callCount += 1
            lastTopic = topic
            lastFacts = facts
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

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("briefing-custom-" + UUID().uuidString + ".json")
    }

    private func makeInbox(_ url: URL) -> BriefingInboxStore {
        BriefingInboxStore(fileURL: url, calendar: calendar)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components) ?? Date()
    }

    private func customFacts() -> [BriefingFact] {
        [
            BriefingFact(
                title: "AI 行业本周发布多款新模型",
                detail: "多家公司公布了新模型与价格调整。",
                url: "https://example.com/ai-1",
                tags: ["联网搜索"]
            ),
            BriefingFact(
                title: "半导体设备板块午后异动",
                detail: "设备与材料方向成交额放大。",
                url: "https://example.com/chip-1",
                tags: ["新浪财经"]
            )
        ]
    }

    // MARK: - 创建

    func testAddCustomTopicPersistsFields() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        let topic = inbox.addCustomTopic(
            title: "AI 行业早报",
            prompt: "每天早上 8 点推送 AI 行业重要新闻摘要",
            hour: 8,
            minute: 0,
            customBase: .news
        )
        let added = topic
        XCTAssertNotNil(added)
        XCTAssertEqual(added?.kind, .custom)
        XCTAssertTrue(added?.kind.isCustom == true)
        XCTAssertEqual(added?.title, "AI 行业早报")
        XCTAssertEqual(added?.prompt, "每天早上 8 点推送 AI 行业重要新闻摘要")
        XCTAssertEqual(added?.hour, 8)
        XCTAssertEqual(added?.minute, 0)
        XCTAssertEqual(added?.customBase, .news)
        XCTAssertEqual(added?.scheduleText, "每天 08:00")
        XCTAssertEqual(added?.listDescription, "每天早上 8 点推送 AI 行业重要新闻摘要")
        XCTAssertEqual(added?.kindBadge, "自定义 · 资讯")
        XCTAssertEqual(inbox.topics.count, 4, "原有三个预设保留，再加一条自定义")
        XCTAssertTrue(inbox.topics.contains { $0.id == added?.id })
    }

    func testAddCustomTopicRequiresNonEmptyPrompt() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)

        XCTAssertNil(inbox.addCustomTopic(title: "空主题", prompt: "   \n  "))
        XCTAssertEqual(inbox.topics.count, 3, "空内容不能落盘")
    }

    func testCustomTitleFallsBackToPromptFirstLineAndPromptIsCleaned() {
        let longPrompt = "半导体板块异动追踪" + String(repeating: "，关注设备与材料方向", count: 120)
        let topic = BriefingTopic(kind: .custom, prompt: "  \n" + longPrompt + "\n第二行要求")
        XCTAssertEqual(topic.title, String(("半导体板块异动追踪" + String(repeating: "，关注设备与材料方向", count: 120)).prefix(20)) + "…")
        XCTAssertEqual(topic.title.count, 21)
        XCTAssertLessThanOrEqual(topic.prompt.count, BriefingTopic.maxPromptLength)
        XCTAssertFalse(topic.prompt.hasPrefix("\n"))
        XCTAssertEqual(topic.prompt.count, BriefingTopic.maxPromptLength, "超长内容按上限截断")

        let short = BriefingTopic(kind: .custom, prompt: "  第一行\n第二行要求 \n ")
        XCTAssertEqual(short.prompt, "第一行\n第二行要求", "首尾空白会被去掉，中间换行保留")
        XCTAssertEqual(short.title, "第一行")

        let fallback = BriefingTopic(kind: .custom)
        XCTAssertEqual(fallback.title, "自定义订阅", "既没标题也没内容时用默认名兜底")
    }

    func testNonCustomTopicDropsPrompt() {
        let topic = BriefingTopic(kind: .githubTrending, prompt: "不应该被保存")
        XCTAssertEqual(topic.prompt, "")
        XCTAssertNil(topic.kindBadge)
        XCTAssertEqual(topic.listDescription, BriefingTopicKind.githubTrending.explainer)
    }

    func testPresetsStaySeparateFromCustom() {
        XCTAssertEqual(BriefingTopicKind.presets, [.githubTrending, .stockWatch, .keywordDigest])
        XCTAssertFalse(BriefingTopicKind.presets.contains(.custom))
        XCTAssertEqual(BriefingTopic.defaults().count, 3)
        XCTAssertFalse(BriefingTopic.defaults().contains { $0.kind.isCustom })
    }

    // MARK: - 持久化 round-trip

    func testCustomTopicRoundTripThroughDisk() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }

        let first = makeInbox(url)
        let created = first.addCustomTopic(
            title: "半导体异动",
            prompt: "每个交易日下午推送半导体板块异动",
            hour: 14,
            minute: 30,
            weekdays: BriefingTopic.workdays,
            customBase: .general,
            isEnabled: true
        )
        XCTAssertNotNil(created)

        let second = makeInbox(url)
        XCTAssertEqual(second.topics.count, 4)
        let restored = second.topics.first { $0.kind == .custom }
        XCTAssertEqual(restored?.id, created?.id)
        XCTAssertEqual(restored?.title, "半导体异动")
        XCTAssertEqual(restored?.prompt, "每个交易日下午推送半导体板块异动")
        XCTAssertEqual(restored?.hour, 14)
        XCTAssertEqual(restored?.minute, 30)
        XCTAssertEqual(restored?.weekdays, [2, 3, 4, 5, 6])
        XCTAssertEqual(restored?.customBase, .general)
        XCTAssertEqual(restored?.isEnabled, true)
        XCTAssertEqual(restored?.scheduleText, "工作日 14:30")
        XCTAssertEqual(restored?.createdAt, created?.createdAt)
    }

    func testUpsertEditsCustomTopicAndNormalizesWeekdays() {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        var topic = try! XCTUnwrap(inbox.addCustomTopic(title: "旧标题", prompt: "旧要求", hour: 9))
        topic.title = "  新标题  "
        topic.prompt = "新要求"
        topic.weekdays = [1, 3, 3, 9, 0]
        topic.customBase = .github
        inbox.upsert(topic)
        XCTAssertEqual(inbox.topics.count, 4, "按 id 更新不新增")

        let stored = try! XCTUnwrap(inbox.topic(id: topic.id))
        XCTAssertEqual(stored.title, "新标题")
        XCTAssertEqual(stored.prompt, "新要求")
        XCTAssertEqual(stored.weekdays, [1, 3])
        XCTAssertEqual(stored.customBase, .github)

        var cleared = stored
        cleared.title = "   "
        inbox.upsert(cleared)
        XCTAssertEqual(inbox.topic(id: topic.id)?.title, "新要求", "标题清空时从内容取标题")
    }

    func testOldFileWithoutCustomFieldsStillDecodes() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let json = """
        {"topics":[{"kind":"stockWatch"}],"items":[]}
        """
        try XCTUnwrap(json.data(using: .utf8)).write(to: url)
        let inbox = makeInbox(url)
        XCTAssertEqual(inbox.topics.count, 1)
        XCTAssertEqual(inbox.topics[0].prompt, "")
        XCTAssertNil(inbox.topics[0].weekdays)
        XCTAssertEqual(inbox.topics[0].customBase, .general)
        XCTAssertEqual(inbox.topics[0].scheduleText, "每天 15:00")
    }

    // MARK: - 调度时间计算

    func testWorkdaysScheduleTextAndWeekdayMatch() {
        let topic = BriefingTopic(
            kind: .custom,
            hour: 14,
            minute: 30,
            prompt: "工作日推送",
            weekdays: BriefingTopic.workdays
        )
        XCTAssertEqual(topic.scheduleText, "工作日 14:30")
        // 2026-03-10 是周二，2026-03-14 是周六
        XCTAssertTrue(BriefingRules.matchesWeekday(topic, on: date(2026, 3, 10, 14, 30), calendar: calendar))
        XCTAssertFalse(BriefingRules.matchesWeekday(topic, on: date(2026, 3, 14, 14, 30), calendar: calendar))

        let dueTuesday = BriefingRules.isDue(topic, now: date(2026, 3, 10, 14, 31), hasItemForToday: false, calendar: calendar)
        XCTAssertTrue(dueTuesday)
        let dueSaturday = BriefingRules.isDue(topic, now: date(2026, 3, 14, 14, 31), hasItemForToday: false, calendar: calendar)
        XCTAssertFalse(dueSaturday, "非订阅星期不跑")
        let tooEarly = BriefingRules.isDue(topic, now: date(2026, 3, 10, 14, 29), hasItemForToday: false, calendar: calendar)
        XCTAssertFalse(tooEarly, "没到点不跑")
        let alreadyDone = BriefingRules.isDue(topic, now: date(2026, 3, 10, 15), hasItemForToday: true, calendar: calendar)
        XCTAssertFalse(alreadyDone, "同一天已有简报不重复跑")
    }

    func testSingleWeekdayScheduleText() {
        let monday = BriefingTopic(kind: .custom, hour: 9, prompt: "每周一总结", weekdays: [2])
        XCTAssertEqual(monday.scheduleText, "每周一 09:00")
        let multi = BriefingTopic(kind: .custom, hour: 9, prompt: "隔天", weekdays: [6, 2, 4])
        XCTAssertEqual(multi.weekdays, [2, 4, 6])
        XCTAssertEqual(multi.scheduleText, "周一、周三、周五 09:00")
        let allWeek = BriefingTopic(kind: .custom, hour: 9, prompt: "每天", weekdays: [1, 2, 3, 4, 5, 6, 7])
        XCTAssertNil(allWeek.weekdays, "整周都选等同每天")
        XCTAssertEqual(allWeek.scheduleText, "每天 09:00")
    }

    func testNextRunDateSkipsToSubscribedWeekday() {
        // 周六 10:00 之后，工作日 14:30 的下一次应该是周一（2026-03-16）
        let topic = BriefingTopic(
            kind: .custom,
            hour: 14,
            minute: 30,
            prompt: "交易日异动",
            weekdays: BriefingTopic.workdays
        )
        let next = BriefingRules.nextRunDate(
            topics: [topic],
            now: date(2026, 3, 14, 10),
            generatedToday: [],
            calendar: calendar
        )
        let unwrapped = try! XCTUnwrap(next)
        XCTAssertEqual(calendar.component(.weekday, from: unwrapped), 2, "跳到周一")
        XCTAssertEqual(calendar.component(.day, from: unwrapped), 16)
        XCTAssertEqual(calendar.component(.hour, from: unwrapped), 14)
        XCTAssertEqual(calendar.component(.minute, from: unwrapped), 30)

        // 周一早上还没到点：排到今天 14:30
        let sameDay = BriefingRules.nextRunDate(
            topics: [topic],
            now: date(2026, 3, 16, 9),
            generatedToday: [],
            calendar: calendar
        )
        XCTAssertEqual(calendar.component(.day, from: sameDay ?? Date()), 16)

        // 周一已经生成过：排到周二
        let tomorrow = BriefingRules.nextRunDate(
            topics: [topic],
            now: date(2026, 3, 16, 9),
            generatedToday: [topic.id],
            calendar: calendar
        )
        XCTAssertEqual(calendar.component(.day, from: tomorrow ?? Date()), 17)
    }

    // MARK: - 生成管线

    func testCustomTopicRunsThroughSharedPipelineWithUserPrompt() async {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = try! XCTUnwrap(inbox.addCustomTopic(
            title: "AI 行业早报",
            prompt: "每天早上 8 点推送 AI 行业重要新闻摘要",
            hour: 8,
            minute: 0,
            customBase: .news
        ))
        for other in inbox.topics where other.id != topic.id {
            inbox.setEnabled(false, forTopicID: other.id)
        }

        let provider = StubProvider()
        provider.customFacts = customFacts()
        let summarizer = StubSummarizer()
        summarizer.body = "## AI 行业早报\n\n模型整理后的正文。"
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: summarizer,
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 8, 5))
        XCTAssertEqual(produced.count, 1)
        XCTAssertEqual(provider.customCallCount, 1)
        XCTAssertEqual(provider.lastCustomTopic?.id, topic.id)

        let item = try! XCTUnwrap(produced.first)
        XCTAssertEqual(item.topicTitle, "AI 行业早报")
        XCTAssertTrue(item.markdownBody.contains("模型整理后的正文"))
        XCTAssertEqual(item.sources.count, 2, "自定义订阅的来源同样落成可点击列表")
        XCTAssertEqual(summarizer.callCount, 1)
        XCTAssertEqual(summarizer.lastTopic?.prompt, "每天早上 8 点推送 AI 行业重要新闻摘要")
        XCTAssertEqual(summarizer.lastFacts.count, 2)
        XCTAssertEqual(inbox.items.count, 1)
    }

    func testCustomTopicFailureWritesHonestFallbackInsteadOfInventing() async {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = try! XCTUnwrap(inbox.addCustomTopic(
            title: "AI 行业早报",
            prompt: "每天早上 8 点推送 AI 行业重要新闻摘要",
            hour: 8,
            minute: 0
        ))
        for other in inbox.topics where other.id != topic.id {
            inbox.setEnabled(false, forTopicID: other.id)
        }

        let provider = StubProvider()
        provider.customFacts = []
        let summarizer = StubSummarizer()
        summarizer.body = "模型不应该被调用"
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: summarizer,
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 8, 5))
        XCTAssertEqual(produced.count, 1, "抓不到数据也要如实落一份简报")
        XCTAssertEqual(summarizer.callCount, 0, "没有素材时不调用模型编内容")
        let body = produced.first?.markdownBody ?? ""
        XCTAssertTrue(body.contains("AI 行业早报"))
        XCTAssertTrue(body.contains("每天早上 8 点推送 AI 行业重要新闻摘要"), "本地兜底保留用户要求")
        XCTAssertTrue(body.contains("没拿到") || body.contains("不做推测"))
        XCTAssertFalse(body.contains("模型不应该被调用"))
    }

    func testDisabledCustomTopicNeverRuns() async {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let inbox = makeInbox(url)
        let topic = try! XCTUnwrap(inbox.addCustomTopic(prompt: "每天推送 AI 新闻", hour: 8, isEnabled: false))
        let provider = StubProvider()
        provider.customFacts = customFacts()
        let runner = BriefingRunner(
            inbox: inbox,
            provider: provider,
            summarizer: StubSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(2026, 3, 10, 9))
        XCTAssertTrue(produced.isEmpty)
        XCTAssertEqual(provider.customCallCount, 0)
        XCTAssertFalse(inbox.items.contains { $0.topicId == topic.id })
    }

    // MARK: - prompt 组装

    func testModelPromptContainsUserRequirementAndRealDataConstraints() {
        let topic = BriefingTopic(
            kind: .custom,
            title: "AI 行业早报",
            prompt: "每天早上 8 点推送 AI 行业重要新闻摘要",
            customBase: .news
        )
        let prompt = BriefingComposer.modelPrompt(
            topic: topic,
            facts: customFacts(),
            generatedAt: date(2026, 3, 10, 8)
        )
        XCTAssertTrue(prompt.contains("用户的订阅主题与要求：每天早上 8 点推送 AI 行业重要新闻摘要"))
        XCTAssertTrue(prompt.contains("「AI 行业早报」"))
        XCTAssertTrue(prompt.contains("只能用素材里出现的事实"))
        XCTAssertTrue(prompt.contains("不要推测、不要补编"))
        XCTAssertTrue(prompt.contains("没拿到"))
        XCTAssertTrue(prompt.contains("这次没拿到相关真实数据"))
        XCTAssertTrue(prompt.contains("AI 行业本周发布多款新模型"))
        XCTAssertTrue(prompt.contains("https://example.com/chip-1"))
    }

    func testPresetModelPromptHasNoUserRequirementLine() {
        let topic = BriefingTopic(kind: .githubTrending)
        let prompt = BriefingComposer.modelPrompt(topic: topic, facts: customFacts())
        XCTAssertFalse(prompt.contains("用户的订阅主题与要求"))
        XCTAssertFalse(prompt.contains("这次没拿到相关真实数据"))
        XCTAssertTrue(prompt.contains("只能用素材里出现的事实"))
    }

    func testLocalMarkdownForCustomTopicKeepsRequirementAndFacts() {
        let topic = BriefingTopic(
            kind: .custom,
            title: "半导体异动",
            prompt: "每个交易日下午推送半导体板块异动"
        )
        let body = BriefingComposer.localMarkdown(topic: topic, facts: customFacts(), generatedAt: date(2026, 3, 10, 14, 30))
        XCTAssertTrue(body.contains("## 半导体异动"))
        XCTAssertTrue(body.contains("**订阅要求**：每个交易日下午推送半导体板块异动"))
        XCTAssertTrue(body.contains("半导体设备板块午后异动"))
        XCTAssertTrue(body.contains("https://example.com/ai-1"))
    }

    func testCustomSearchQueriesExtractMeaningfulTerms() {
        let ai = BriefingTopic(kind: .custom, prompt: "每天早上 8 点推送 AI 行业重要新闻摘要")
        let aiQueries = BriefingComposer.customSearchQueries(for: ai)
        XCTAssertFalse(aiQueries.isEmpty)
        XCTAssertTrue(aiQueries.contains { $0.localizedCaseInsensitiveContains("AI") }, "英文关键词要保留：\(aiQueries)")

        let untitledAI = BriefingTopic(kind: .custom, prompt: "每天早上 8 点推送 AI 行业重要新闻摘要")
        XCTAssertTrue(untitledAI.title.hasPrefix("每天早上 8 点推送"))
        let untitledQueries = BriefingComposer.customSearchQueries(for: untitledAI)
        XCTAssertFalse(untitledQueries.isEmpty)
        XCTAssertTrue(untitledQueries.contains { $0.localizedCaseInsensitiveContains("AI") })
        XCTAssertFalse(untitledQueries.contains { $0.contains("推送") }, "自动生成的标题不应原样当成检索词")

        let chip = BriefingTopic(kind: .custom, title: "半导体异动日报", prompt: "每个交易日下午推送半导体板块异动")
        let chipKeywords = BriefingComposer.customKeywords(for: chip)
        XCTAssertTrue(chipKeywords.contains("半导体"), "去掉板块 / 异动等后缀后应得到主题词：\(chipKeywords)")
        let chipQueries = BriefingComposer.customSearchQueries(for: chip)
        XCTAssertFalse(chipQueries.isEmpty)

        let preset = BriefingTopic(kind: .githubTrending)
        XCTAssertTrue(BriefingComposer.customSearchQueries(for: preset).isEmpty)
    }

    func testFinanceTopicDetection() {
        XCTAssertTrue(BriefingComposer.looksLikeFinanceTopic(BriefingTopic(kind: .custom, prompt: "每个交易日下午推送半导体板块异动")))
        XCTAssertTrue(BriefingComposer.looksLikeFinanceTopic(BriefingTopic(kind: .custom, prompt: "关注 A 股大盘走势")))
        XCTAssertFalse(BriefingComposer.looksLikeFinanceTopic(BriefingTopic(kind: .custom, prompt: "每天早上推送独立游戏新闻摘要")))
        XCTAssertFalse(BriefingComposer.looksLikeFinanceTopic(BriefingTopic(kind: .stockWatch)))
    }
}
