import XCTest
@testable import GameMate

final class VoiceCallWorkTests: XCTestCase {
    private let task = "帮我把整理参考图加入待办"

    func testOnlyEndedUserTurnsAreEligible() {
        var asr = VoiceCallASR()
        let rejected: [[String: Any]] = [
            ["text": task, "is_interim": true],
            ["text": task, "is_partial": true],
            ["text": task, "is_final": false],
            ["text": task, "definite": false],
            ["text": task, "role": "assistant"],
            ["text": "  \n"]
        ]
        for result in rejected {
            asr.update(result)
            XCTAssertNil(asr.end())
        }
        asr.update(["text": "提醒我买", "is_interim": true])
        asr.update(["text": task, "is_interim": false, "role": "user"])
        XCTAssertEqual(asr.end(), task)
        XCTAssertNil(asr.end(), "重复的 459 不应该二次投递")
        asr.update(["text": task])
        asr.update([:])
        XCTAssertNil(asr.end(), "空终包不应回填旧字幕")
    }

    func testIncompleteCommandDoesNotReachToolsOrInbox() {
        var turns = VoiceWorkTurns()
        XCTAssertEqual(turns.receive(task, final: false), .incomplete)
        XCTAssertEqual(turns.receive("今天会下雨吗", final: false), .forward)
        XCTAssertEqual(turns.receive("今天会下雨吗", final: true), .forward)
        XCTAssertEqual(turns.receive("不要把整理参考图加入待办", final: true), .forward)
        XCTAssertEqual(turns.receive("   ", final: true), .forward)
        XCTAssertTrue(turns.finish().isEmpty)
    }

    func testSingleUtteranceAndDuplicatesOnlyYieldOneDraft() {
        var turns = VoiceWorkTurns()
        XCTAssertEqual(turns.receive(task, final: true), .staged)
        XCTAssertEqual(turns.receive("  \(task)。 ", final: true), .duplicate)
        XCTAssertEqual(turns.receive("目前进度怎么样？", final: true), .progress)
        XCTAssertEqual(turns.finish(), [WorkIntent(task: "整理参考图", due: nil, journal: "")])
        XCTAssertTrue(turns.finish().isEmpty)
    }

    func testCancelOnlyConfirmedTurnsAndAllowExplicitRestaging() {
        var turns = VoiceWorkTurns()
        let diary = "写日记：今天看了海"
        XCTAssertEqual(turns.receive(task, final: true), .staged)
        XCTAssertEqual(turns.receive(diary, final: true), .staged)
        XCTAssertEqual(turns.receive("取消刚才那条", final: false), .incomplete)
        XCTAssertEqual(turns.receive("取消刚才那条", final: true), .cancelled)
        XCTAssertEqual(turns.receive(diary, final: true), .staged)
        XCTAssertEqual(turns.receive("取消全部草稿。", final: true), .cancelled)
        XCTAssertTrue(turns.finish().isEmpty)
    }

    func testCombinedInstructionIsNotSplitIntoTwoToolCalls() throws {
        var turns = VoiceWorkTurns()
        let command = "明天下午3点整理海面参考图，并记一篇日记：海面要留白"
        XCTAssertEqual(turns.receive(command, final: true), .staged)
        XCTAssertEqual(turns.receive("最近完成了什么？", final: true), .progress)
        let result = turns.finish()
        XCTAssertEqual(result.count, 1)
        let intent = try XCTUnwrap(result.first)
        XCTAssertEqual(intent.task, "整理海面参考图")
        XCTAssertEqual(intent.journal, "海面要留白")
        XCTAssertNotNil(intent.due)
    }

    func testRelativeDatesUseTheTimeOfSpeechAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 28800)!
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59)))
        var turns = VoiceWorkTurns()
        let command = "提醒我明天下午三点整理参考图"
        XCTAssertEqual(turns.receive(command, final: true, now: night, calendar: calendar), .staged)
        XCTAssertEqual(turns.receive(command, final: true, now: night.addingTimeInterval(120), calendar: calendar), .staged)
        let due = turns.finish().compactMap { $0.due }
        XCTAssertEqual(due.map { calendar.component(.day, from: $0) }, [1, 2])
        XCTAssertEqual(due.map { calendar.component(.hour, from: $0) }, [15, 15])
    }
}
