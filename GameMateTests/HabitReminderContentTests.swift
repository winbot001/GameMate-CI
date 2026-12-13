import XCTest
@testable import GameMate

final class HabitReminderContentTests: XCTestCase {
    // MARK: - 早安

    func testMorningUsesFirstTodayTodo() {
        let snapshot = HabitReminderSnapshot(
            dueTodayCount: 2,
            firstTodayTodoTitle: "收尾 SwiftUI 笔记"
        )
        let content = HabitReminderContentBuilder.morning(snapshot)

        XCTAssertEqual(content.source, .data)
        XCTAssertTrue(content.body.contains("收尾 SwiftUI 笔记"))
    }

    func testMorningFallsBackWithoutFabricatingTodo() {
        let content = HabitReminderContentBuilder.morning(HabitReminderSnapshot())

        XCTAssertEqual(content.source, .fallback)
        XCTAssertEqual(content.body, "今天还没有安排，点开记一件想做的。")
        XCTAssertFalse(content.body.contains("「"))
    }

    func testMorningPrefersOverdue() {
        let snapshot = HabitReminderSnapshot(
            overdueCount: 1,
            dueTodayCount: 2,
            firstTodayTodoTitle: "写周报"
        )
        let content = HabitReminderContentBuilder.morning(snapshot)

        XCTAssertTrue(content.body.contains("逾期"))
        XCTAssertFalse(content.body.contains("写周报"))
    }

    // MARK: - 午间

    func testMiddayIsAQuestion() {
        let content = HabitReminderContentBuilder.midday()

        XCTAssertEqual(content.source, .question)
        XCTAssertEqual(content.title, "午间状态")
        XCTAssertTrue(content.body.contains("感觉怎么样"))
        XCTAssertNil(content.draft)
    }

    // MARK: - 夜间

    func testNightDraftUsesFootprint() {
        let snapshot = HabitReminderSnapshot(
            steps: 4210,
            completedToday: 2,
            musicTitle: "Night Drive"
        )
        let content = HabitReminderContentBuilder.content(for: .night, snapshot: snapshot)

        XCTAssertEqual(content?.source, HabitReminderContent.Source.data)
        XCTAssertEqual(
            content?.draft,
            "今天走了 4210 步，把 2 件事做掉了。晚上听了会儿 Night Drive，脑子慢下来了。"
        )
        XCTAssertEqual(content?.body, content?.draft)
    }

    func testNightSkipsWhenDiaryAlreadyWritten() {
        let snapshot = HabitReminderSnapshot(
            steps: 4210,
            completedToday: 2,
            hasDiaryToday: true
        )

        XCTAssertNil(HabitReminderContentBuilder.content(for: .night, snapshot: snapshot))
    }

    func testNightSkipsWithoutAnyLocalSignal() {
        XCTAssertNil(HabitReminderContentBuilder.content(for: .night, snapshot: HabitReminderSnapshot()))
    }

    func testNightUsesConversationWhenThereIsNoFootprint() {
        let snapshot = HabitReminderSnapshot(conversationLine: "想把今天的节奏放慢一点")
        let content = HabitReminderContentBuilder.content(for: .night, snapshot: snapshot)

        XCTAssertEqual(content?.source, HabitReminderContent.Source.data)
        XCTAssertTrue(content?.draft?.contains("今天和鲸聊到「想把今天的节奏放慢一点」") == true)
    }

    func testNightUsesModuleWhenMusicMissing() {
        let snapshot = HabitReminderSnapshot(
            steps: 120,
            completedToday: 0,
            topModuleName: "探索",
            topModuleMinutes: 0
        )
        let content = HabitReminderContentBuilder.content(for: .night, snapshot: snapshot)

        XCTAssertTrue(content?.draft?.contains("今天主要在探索里") == true)
    }

    func testLowStepsWording() {
        let snapshot = HabitReminderSnapshot(steps: 42, completedToday: 0)
        let draft = HabitReminderContentBuilder.nightDraft(snapshot)

        XCTAssertTrue(draft.hasPrefix("今天只走了 42 步，基本都在坐着，没硬逼自己做事。"))
    }

    func testHasNightSignals() {
        XCTAssertFalse(HabitReminderContentBuilder.hasNightSignals(HabitReminderSnapshot()))
        XCTAssertTrue(HabitReminderContentBuilder.hasNightSignals(HabitReminderSnapshot(steps: 1)))
        XCTAssertTrue(HabitReminderContentBuilder.hasNightSignals(HabitReminderSnapshot(completedToday: 1)))
        XCTAssertTrue(HabitReminderContentBuilder.hasNightSignals(HabitReminderSnapshot(conversationLine: "聊了两句")))
    }
}