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

    // MARK: - 今天摘要

    func testSummaryCoversOneThingPendingStepsAndOpenLoop() {
        let text = TodaySummaryComposer.summary(
            snapshot: snapshot(openLoop: "周末把书看完"),
            period: .day
        )
        XCTAssertTrue(text.contains("写周报"))
        XCTAssertTrue(text.contains("2 件"))
        XCTAssertTrue(text.contains("4,820"))
        XCTAssertTrue(text.contains("周末把书看完"))
    }

    func testSummaryAtLateNightIsShortAndSleepy() {
        let text = TodaySummaryComposer.summary(
            snapshot: snapshot(openLoop: "周末把书看完"),
            period: .lateNight
        )
        XCTAssertTrue(text.contains("睡"))
        XCTAssertFalse(text.contains("加油"))
        XCTAssertFalse(text.contains("周末把书看完"), "深夜不再展开未闭环")
    }

    func testSummaryWithoutDataIsGentle() {
        XCTAssertEqual(TodaySummaryComposer.summary(snapshot: nil, period: .day), "还没同步到今天，点开鲸看一眼。")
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

    // MARK: - 完成今天那件事

    func testCompletePlanPrefersTodoID() {
        let plan = CompleteOneThingLogic.plan(for: snapshot(todoID: "11111111-2222-3333-4444-555555555555"))
        XCTAssertEqual(plan, .completeTodo(id: "11111111-2222-3333-4444-555555555555"))
    }

    func testCompletePlanWithoutTodoMarksSnapshot() {
        XCTAssertEqual(CompleteOneThingLogic.plan(for: snapshot()), .markSnapshotDone)
        XCTAssertEqual(CompleteOneThingLogic.plan(for: snapshot(done: true)), .alreadyDone)
        XCTAssertEqual(CompleteOneThingLogic.plan(for: snapshot(oneThing: "")), .nothingToDo)
        XCTAssertEqual(CompleteOneThingLogic.plan(for: nil), .nothingToDo)
    }

    func testCompleteConfirmation() {
        XCTAssertEqual(
            CompleteOneThingLogic.confirmation(for: .completeTodo(id: "x"), snapshot: snapshot(oneThing: "写周报")),
            "「写周报」收好了。"
        )
        XCTAssertEqual(CompleteOneThingLogic.confirmation(for: .alreadyDone, snapshot: nil), "今天那件事已经收好了。")
        XCTAssertEqual(CompleteOneThingLogic.confirmation(for: .nothingToDo, snapshot: nil), "今天还没有要收的事。")
    }
}