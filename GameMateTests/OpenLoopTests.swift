import XCTest
@testable import GameMate

/// 活人感 3.0 · 未闭环话题
@MainActor
final class OpenLoopTests: XCTestCase {
    private var store: OpenLoopStore!
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-loops-\(UUID().uuidString).json")
        store = OpenLoopStore(fileURL: fileURL)
    }

    override func tearDown() {
        store.reset()
        try? FileManager.default.removeItem(at: fileURL)
        store = nil
        fileURL = nil
        super.tearDown()
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(day: Int = 11, hour: Int = 9) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }

    private func candidate(_ content: String, dueAt: Date?, now: Date) -> OpenLoopCandidate {
        OpenLoopCandidate(
            content: content,
            evidence: content,
            strength: .strong,
            dueAt: dueAt,
            topicKey: OpenLoopExtractor.topicKey(for: content)
        )
    }

    func testExtractsOpenLoopWithEvidenceAndDedupes() {
        let now = date()
        let added = store.ingestDeterministic(
            "我明天想去跑步。",
            source: .conversation,
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(store.openCount(), 1)
        XCTAssertEqual(store.openLoops().first?.evidence, "我明天想去跑步。")
        XCTAssertNotNil(store.openLoops().first?.dueAt)

        store.ingestDeterministic("我明天想去跑步", source: .conversation, now: now, calendar: calendar)
        XCTAssertEqual(store.openCount(), 1, "相似内容不重复建条")
    }

    func testDifferentTopicsCreateSeparateLoops() {
        let now = date()
        store.ingestDeterministic(
            "我明天想去跑步。我打算下个月学吉他。",
            source: .diary,
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(store.openCount(), 2)
        XCTAssertTrue(store.openLoops().allSatisfy { $0.source == .diary })
    }

    func testWeakCandidateNeedsModelConfirmation() async {
        await store.ingest(
            "我希望学吉他。",
            source: .conversation,
            config: nil,
            apiKey: nil,
            now: date(),
            calendar: calendar
        )
        XCTAssertEqual(store.openCount(), 0)
    }

    func testAtMostOneRevisitPerDay() {
        let now = date()
        let due = now.addingTimeInterval(-3600)
        guard let loop = store.add(
            candidate("我明天要去跑步", dueAt: due, now: now),
            source: .conversation,
            now: now
        ) else {
            return XCTFail("应建条")
        }

        let evidence = LoopEvidence(now: now)
        XCTAssertEqual(store.nextRevisit(now: now, evidence: evidence, calendar: calendar)?.id, loop.id)
        store.markRevisited(id: loop.id, at: now)
        XCTAssertNil(store.nextRevisit(now: now, evidence: evidence, calendar: calendar))
        XCTAssertTrue(store.hasRevisitedToday(now: now, calendar: calendar))

        let tomorrow = now.addingTimeInterval(24 * 3600)
        XCTAssertNotNil(store.nextRevisit(now: tomorrow, evidence: LoopEvidence(now: tomorrow), calendar: calendar))
    }

    func testIgnoredTwiceArchivesLoop() {
        let now = date()
        guard let loop = store.add(
            candidate("我明天要去跑步", dueAt: now.addingTimeInterval(-3600), now: now),
            source: .conversation,
            now: now
        ) else {
            return XCTFail("应建条")
        }

        store.markRevisited(id: loop.id, at: now)
        store.markLastOfferedIgnored(at: now)
        XCTAssertEqual(store.openCount(), 1)
        XCTAssertEqual(store.openLoops().first?.ignoredCount, 1)

        store.markLastOfferedIgnored(at: now)
        XCTAssertEqual(store.openCount(), 0)
        XCTAssertTrue(store.allLoops().first?.status == .dismissed)
    }

    func testRevisitNeedsEvidenceOrDueDate() {
        let now = date()
        guard let loop = store.add(
            candidate("我明天想跑 5 公里", dueAt: now.addingTimeInterval(3 * 24 * 3600), now: now),
            source: .conversation,
            now: now
        ) else {
            return XCTFail("应建条")
        }

        XCTAssertNil(store.nextRevisit(now: now, evidence: LoopEvidence(now: now), calendar: calendar))

        let withSteps = LoopEvidence(steps: 8300, now: now)
        XCTAssertEqual(store.nextRevisit(now: now, evidence: withSteps, calendar: calendar)?.id, loop.id)
    }

    func testOpenerIsSpecificAndUsesEvidence() {
        let loop = OpenLoop(
            content: "我明天想跑 5 公里",
            evidence: "我明天想跑 5 公里。",
            source: .conversation
        )
        let text = OpenLoopCopy.opener(
            for: loop,
            evidence: LoopEvidence(steps: 8300, now: date()),
            now: date()
        )
        XCTAssertTrue(text.contains("跑 5 公里"))
        XCTAssertTrue(text.contains("8,300"))
        XCTAssertFalse(text.isEmpty)
    }

    func testOldDataDecodesWithoutNewFields() throws {
        let json = """
        [{"content":"旧话题","evidence":"旧原话","createdAt":0,"source":"diary"}]
        """
        let loops = try JSONDecoder().decode([OpenLoop].self, from: Data(json.utf8))
        XCTAssertEqual(loops.count, 1)
        XCTAssertEqual(loops[0].status, .open)
        XCTAssertEqual(loops[0].revisitCount, 0)
        XCTAssertEqual(loops[0].ignoredCount, 0)
        XCTAssertEqual(loops[0].content, "旧话题")
    }
}