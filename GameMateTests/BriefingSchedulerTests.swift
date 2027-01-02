import XCTest
import Foundation
@testable import GameMate

/// 简报后台调度：全部主题关闭时取消、无内容 / 生成失败不向系统报失败。
@MainActor
final class BriefingSchedulerTests: XCTestCase {

    @MainActor
    private final class RecordingScheduler: BriefingBackgroundScheduling {
        var submitted: [Date] = []
        var cancelCount = 0

        func submit(earliestBeginDate: Date) throws {
            submitted.append(earliestBeginDate)
        }

        func cancel() {
            cancelCount += 1
        }
    }

    @MainActor
    private final class EmptyProvider: BriefingDataProviding {
        func githubTrending(limit: Int) async -> [BriefingFact] { [] }
        func watchlist(codes: [String]) async -> [BriefingFact] { [] }
        func keywordDigest(keywords: [String]) async -> [BriefingFact] { [] }
        func helloGitHub(limit: Int) async -> [BriefingFact] { [] }
        func customDigest(topic: BriefingTopic) async -> [BriefingFact] { [] }
    }

    @MainActor
    private final class NilSummarizer: BriefingSummarizing {
        func summarize(topic: BriefingTopic, facts: [BriefingFact]) async -> String? { nil }
    }

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("briefing-scheduler-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        fileURL = nil
        super.tearDown()
    }

    private func date(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: 2026,
            month: 3,
            day: 10,
            hour: hour,
            minute: minute
        )) ?? Date()
    }

    private func makeInbox() -> BriefingInboxStore {
        BriefingInboxStore(fileURL: fileURL, calendar: calendar)
    }

    private func disableAllTopics(_ inbox: BriefingInboxStore) {
        for topic in inbox.topics {
            inbox.setEnabled(false, forTopicID: topic.id)
        }
    }

    // MARK: - 排程

    func testAllTopicsDisabledCancelsInsteadOfSchedulingFourHoursLater() {
        let inbox = makeInbox()
        disableAllTopics(inbox)
        XCTAssertTrue(inbox.topics.allSatisfy { !$0.isEnabled })

        let scheduler = RecordingScheduler()
        BriefingScheduler.scheduleNext(
            now: date(10),
            inbox: inbox,
            scheduler: scheduler,
            registered: true
        )

        XCTAssertEqual(scheduler.cancelCount, 1, "全部关闭时必须撤掉已排的请求")
        XCTAssertTrue(scheduler.submitted.isEmpty, "不能再排一个假装 4 小时后的任务")
        XCTAssertNil(BriefingScheduler.lastScheduledDate)
    }

    func testEnabledTopicSchedulesNextFutureSlot() {
        let inbox = makeInbox()
        disableAllTopics(inbox)
        var topic = inbox.topics[0]
        topic.isEnabled = true
        topic.hour = 23
        topic.minute = 59
        inbox.upsert(topic)

        let scheduler = RecordingScheduler()
        let now = date(10)
        BriefingScheduler.scheduleNext(
            now: now,
            inbox: inbox,
            scheduler: scheduler,
            registered: true
        )

        XCTAssertEqual(scheduler.cancelCount, 0)
        XCTAssertEqual(scheduler.submitted.count, 1)
        XCTAssertGreaterThan(scheduler.submitted[0], now)
        XCTAssertEqual(BriefingScheduler.lastScheduledDate, scheduler.submitted[0])
    }

    // MARK: - 完成判定

    func testCompletionIsSuccessWhenNoContentOrGenerationFails() {
        XCTAssertTrue(BriefingScheduler.completionSuccess(isCancelled: false))
        XCTAssertFalse(BriefingScheduler.completionSuccess(isCancelled: true))
    }

    /// 生成失败（抓不到素材）由 Runner 记录错误，但后台任务本身仍报 success。
    func testEmptyFactsRecordsErrorButTaskStillSucceeds() async {
        let inbox = makeInbox()
        var topic = inbox.topics.first { $0.kind == .githubTrending } ?? BriefingTopic(kind: .githubTrending)
        topic.hour = 9
        topic.minute = 0
        topic.isEnabled = true
        inbox.upsert(topic)

        let runner = BriefingRunner(
            inbox: inbox,
            provider: EmptyProvider(),
            summarizer: NilSummarizer(),
            calendar: calendar
        )

        let produced = await runner.runCatchUp(now: date(10))
        XCTAssertTrue(produced.isEmpty)
        XCTAssertNotNil(runner.lastError, "生成失败要在 Runner 里留记录")
        XCTAssertTrue(
            BriefingScheduler.completionSuccess(isCancelled: false),
            "没有新内容不算后台任务失败"
        )
    }
}
