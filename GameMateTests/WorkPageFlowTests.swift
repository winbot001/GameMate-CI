import XCTest
@testable import GameMate

@MainActor
final class WorkPageFlowTests: XCTestCase {
    private func instant(_ t: TimeInterval) -> Date { Date(timeIntervalSince1970: t) }

    func testReviewGroupsOnlyByIdentityAndRetainsIndependentTasks() throws {
        let first = WorkTopic(title: "海面")
        let second = WorkTopic(title: "海面")
        let older = TodoItem(title: "草图", isDone: true, completedAt: instant(1), workLink: WorkLink(topic: first))
        let latest = TodoItem(title: "上色", isDone: true, completedAt: instant(4), workLink: WorkLink(topic: first))
        let unrelated = TodoItem(title: "草图", isDone: true, completedAt: instant(3))
        let other = TodoItem(title: "草图", isDone: true, completedAt: instant(2), workLink: WorkLink(topic: second))
        let next = TodoItem(title: "表面反光", dueDate: instant(10), workLink: WorkLink(topic: first))
        let note = DiaryEntry(text: "今天的笔记", workLink: WorkLink(topic: first))

        let review = WorkCompletion.recent(tasks: [older, unrelated, other, next, latest], entries: [note])
        XCTAssertEqual(review.map(\.id), [latest.id, unrelated.id, other.id])
        guard review.count == 3 else { return }
        let group = try XCTUnwrap(review.first?.group)
        XCTAssertEqual(group.topic, first)
        XCTAssertEqual(group.completedTasks.map(\.id), [latest.id, older.id])
        XCTAssertEqual(group.remaining.first?.id, next.id)
        XCTAssertEqual(group.entries.first?.id, note.id)
        XCTAssertNil(review[1].group)
        XCTAssertEqual(review[2].group?.topic, second)
    }

    func testReopeningRestoresNextStepAndRemovesCompletedRow() throws {
        let topic = WorkTopic(title: "整理植物")
        var item = TodoItem(title: "整理树叶", isDone: true, completedAt: instant(2), workLink: WorkLink(topic: topic))
        let done = try XCTUnwrap(WorkCompletion.recent(tasks: [item], entries: []).first?.group)
        XCTAssertTrue(done.remaining.isEmpty)
        item.isDone = false
        item.completedAt = nil
        XCTAssertTrue(WorkCompletion.recent(tasks: [item], entries: []).isEmpty)
        let current = try XCTUnwrap(WorkGroup.current(tasks: [item], entries: []))
        XCTAssertEqual(current.topic.id, topic.id)
        XCTAssertEqual(current.askContext(from: "今天").todoTitle, item.title)
        XCTAssertEqual(current.askContext(from: "足迹").workSource?.topic, topic)
        XCTAssertNil(WorkGroup.current(tasks: [], entries: []))
    }

    func testContinueChoosesMostRecentSurvivingConversationForThisTopic() throws {
        let topic = WorkTopic(title: "剪辑")
        func thread(_ t: TimeInterval) -> ConversationMeta {
            ConversationMeta(id: UUID(), title: "对话", preview: "", createdAt: instant(1), updatedAt: instant(t))
        }
        let old = thread(2), recent = thread(4), unrelated = thread(9)
        let first = WorkMessageRef(conversationID: old.id, messageID: UUID())
        let last = WorkMessageRef(conversationID: recent.id, messageID: UUID())
        let item = TodoItem(title: "配音", workLink: WorkLink(topic: topic, message: first))
        let note = DiaryEntry(text: "字幕", workLink: WorkLink(topic: topic, message: last))
        let group = try XCTUnwrap(WorkGroup.current(tasks: [item], entries: [note]))
        XCTAssertEqual(group.recentConversation(in: [unrelated, old, recent]), recent.id)
        XCTAssertEqual(group.recentConversation(in: [old]), old.id)
        XCTAssertNil(group.recentConversation(in: [unrelated]))
    }

    func testSharedFootprintHeaderAndHomeEntryPoints() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("GameMate/Views")
        let home = try String(contentsOf: views.appendingPathComponent("MistHomeView.swift"), encoding: .utf8)
        let notes = try String(contentsOf: views.appendingPathComponent("NotesView.swift"), encoding: .utf8)
        let work = try String(contentsOf: views.appendingPathComponent("WorkDashboardView.swift"), encoding: .utf8)
        XCTAssertFalse(home.contains("label: \"设置\""))
        XCTAssertTrue(home.contains("MistCallHeaderButton"))
        XCTAssertTrue(home.contains("WorkGroup.current("))
        XCTAssertTrue(notes.contains("label: \"设置\""))
        XCTAssertTrue(notes.contains("case .status: return \"回顾\""))
        XCTAssertTrue(notes.contains("case .diary: return \"日记\""))
        XCTAssertTrue(notes.contains("case .library: return \"资料库\""))
        XCTAssertTrue(notes.contains("QuickCaptureSheet(kind: .note)"))
        XCTAssertTrue(notes.contains("FootprintSummary()"))
        XCTAssertEqual(work.components(separatedBy: "WorkInboxSection()").count - 1, 2)
        XCTAssertTrue(work.contains("WorkMemorySection(group: group)"))
    }
}
