import XCTest
@testable import GameMate

final class HabitIntentLogicTests: XCTestCase {
    private func snapshot(
        oneThing: String = "写周报",
        done: Bool = false,
        pending: Int = 2,
        steps: Int = 4_820,
        openLoop: String = "",
        eveningClosed: Bool = false,
        todoID: String? = nil
    ) -> WidgetSnapshot {
        WidgetSnapshot(
            timePeriod: .day,
            presenceLine: "我在，先做眼前这一件。",
            oneThingTitle: oneThing,
            oneThingDone: done,
            pendingTodoCount: pending,
            todaySteps: steps,
            offPhoneMinutes: 20,
            openLoopTitle: openLoop,
            daysTogether: 5,
            eveningClosed: eveningClosed,
            oneThingTodoID: todoID
        )
    }

    // MARK: - 问鲸

    func testAskReplyUsesLocalContext() {
        let reply = AskWhaleLogic.reply(prompt: "今天先做什么", snapshot: snapshot(), period: .day)
        XCTAssertTrue(reply.contains("写周报"))
        XCTAssertTrue(reply.contains("记下了"))
    }

    func testAskReplyHandlesTiredUserWithoutPushing() {
        let reply = AskWhaleLogic.reply(prompt: "好累，不想动", snapshot: snapshot(), period: .day)
        XCTAssertTrue(reply.contains("先别硬扛"))
        XCTAssertTrue(reply.contains("4,820"))
    }

    func testAskReplyAtLateNightDefers() {
        let reply = AskWhaleLogic.reply(prompt: "帮我安排明天", snapshot: snapshot(), period: .lateNight)
        XCTAssertTrue(reply.contains("明天"))
        XCTAssertTrue(reply.contains("睡"))
    }

    func testAskReplyWithoutPrompt() {
        let text = AskWhaleLogic.reply(prompt: nil, snapshot: snapshot(), period: .dawn)
        XCTAssertFalse(text.isEmpty)
        XCTAssertTrue(text.contains("写周报"))
    }

    // MARK: - 速记

    func testQuickCaptureNormalizesText() {
        XCTAssertEqual(QuickCaptureLogic.normalized("  今天风很大  "), "今天风很大")
        XCTAssertNil(QuickCaptureLogic.normalized("   \n  "))
        XCTAssertNil(QuickCaptureLogic.normalized(""))
        let long = String(repeating: "字", count: 800)
        XCTAssertEqual(QuickCaptureLogic.normalized(long)?.count, 500)
    }

    func testQuickCaptureConfirmationShowsSnippet() {
        let text = QuickCaptureLogic.confirmation(for: "今天把周报写完了")
        XCTAssertTrue(text.contains("记下了"))
        XCTAssertTrue(text.contains("今天把周报写完了"))
    }

}
