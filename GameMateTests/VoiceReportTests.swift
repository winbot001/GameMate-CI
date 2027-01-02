import XCTest
@testable import GameMate

@MainActor
final class VoiceReportTests: XCTestCase {
    private func sample(_ seconds: TimeInterval = 65) -> VoiceCallRecord {
        let base = Date(timeIntervalSinceReferenceDate: 100)
        return VoiceCallRecord(id: UUID(), title: "设计", startedAt: base,
                               endedAt: base.addingTimeInterval(seconds),
                               turns: [.init(question: "如何画海面？", reply: "先留白。"),
                                       .init(question: "提醒我画画", reply: "这条已暂存，结束通话后请确认。")],
                               source: WorkSource(topic: WorkTopic(title: "海面")), drafts: [UUID()])
    }

    func testDurationAndSummaryFavorSubstantiveTurns() {
        XCTAssertEqual(VoiceCallRecord.clock(sample().duration), "01:05")
        XCTAssertEqual(VoiceCallRecord.clock(sample(3724).duration), "1:02:04")
        XCTAssertEqual(VoiceCallRecord.clock(sample(-2).duration), "00:00")
        XCTAssertEqual(sample().summary, "先留白。")
    }

    func testHistoryRoundTripUpdatesSingleRecordAndDeletes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = VoiceCallArchive(file: file)
        var original = sample()
        store.save(original)
        original.title = "海面"
        store.save(original)
        let resumed = VoiceCallArchive(file: file)
        XCTAssertEqual(resumed.records.count, 1)
        let restored = try XCTUnwrap(resumed.records.first)
        XCTAssertEqual(restored.topic, original.topic)
        XCTAssertEqual(restored.drafts, original.drafts)
        XCTAssertEqual(restored.title, "海面")
        resumed.delete(restored.id)
        XCTAssertTrue(VoiceCallArchive(file: file).records.isEmpty)
    }

    func testDamagedHistoryIsNeverOverwritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let marker = Data("damaged".utf8)
        try marker.write(to: file)
        let store = VoiceCallArchive(file: file)
        store.save(sample())
        XCTAssertNotNil(store.issue)
        XCTAssertEqual(try Data(contentsOf: file), marker)
    }

    func testRestoringCallDoesNotReplaceItsWorkOrStartTime() {
        let router = AppRouter(startingAt: .home)
        defer { router.finishCall() }
        let topic = WorkTopic(title: "海面")
        let work = VoiceCallWork(context: AskContext(tab: "今天", workTopic: topic))
        router.voiceSession = work
        work.isMinimized = true
        router.requestCall(context: AskContext(tab: "探索"))
        XCTAssertFalse(work.isMinimized)
        XCTAssertTrue(router.voiceSession === work)
        XCTAssertEqual(router.voiceSession?.context.workTopic?.id, topic.id)
    }

    func testWaveEnvelopeIsFiniteAndTapersToEdges() {
        for band in 0..<4 {
            for u in [0.0, 0.45, 0.5, 0.6, 1.0] {
                let point = VoiceTide.sample(u, band: band, time: 0.75)
                XCTAssertTrue(point.center.isFinite && point.twist.isFinite && point.ripple.isFinite)
                if u == 0 || u == 1 { XCTAssertLessThan(abs(point.center), 10) }
            }
        }
    }
}
