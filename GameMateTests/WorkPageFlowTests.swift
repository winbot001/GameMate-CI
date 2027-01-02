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

    func testManuallyCreatedTopicKeepsAnIndependentThreadAndDraft() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConversationStore(root: root)
        let first = WorkTopic(title: "写生"), second = WorkTopic(title: "写生")
        let previous = store.newConversation(workTopic: first)
        store.draft(for: previous).text = "第一幅的草稿"
        let group = WorkGroup(topic: second)
        XCTAssertNil(group.recentConversation(in: store.metas))
        let thread = store.newConversation(workTopic: second)
        XCTAssertTrue(store.draft(for: thread).text.isEmpty)
        XCTAssertEqual(group.recentConversation(in: store.metas), thread)
        let message = ChatMessage(role: .user, parts: [.text("进度如何")], workSource: WorkSource(topic: second))
        store.save([message], into: thread)
        let saved = try JSONDecoder().decode([ConversationMeta].self, from: JSONEncoder().encode(store.metas))
        XCTAssertEqual(group.recentConversation(in: saved), thread)
        XCTAssertEqual(store.draft(for: previous).text, "第一幅的草稿")
        XCTAssertEqual(WorkGroup(topic: first).recentConversation(in: saved), previous)
        store.delete(thread)
        XCTAssertNil(group.recentConversation(in: store.metas))
    }

    func testCallDoesNotChangeTheCurrentChatContext() {
        let router = AppRouter(startingAt: .home)
        let initial = router.askContext
        defer { router.updateAskContext(initial); router.finishCall() }
        let chat = AskContext(tab: "行动", workTopic: WorkTopic(title: "写生"))
        let call = AskContext(tab: "今天", workTopic: WorkTopic(title: "读书"))
        router.updateAskContext(chat)
        router.requestCall(context: call)
        XCTAssertEqual(router.callContext, call)
        XCTAssertEqual(router.askContext, chat)
        router.finishCall()
        XCTAssertEqual(router.callContext, .empty)
        XCTAssertEqual(router.askContext, chat)
        router.requestCall()
        XCTAssertEqual(router.callContext, chat)
    }

    func testWindowsAcrossYearAndOverdueRecords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 28800))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 50)))
        for window in ActionWindow.allCases {
            let newItem = TodoItem(title: "交稿", dueDate: window.defaultDue(now: now, calendar: calendar))
            XCTAssertEqual(ActionWindow.window(for: newItem, now: now, calendar: calendar), window)
        }
        let late = TodoItem(title: "交稿", dueDate: now.addingTimeInterval(-86400))
        XCTAssertEqual(ActionWindow.window(for: late, now: now, calendar: calendar), .today)
    }

    func testFlagsAndJournalSearchSurviveStorage() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var item = TodoItem(title: "走访")
        XCTAssertNil(item.flagged)
        item.isFlagged = true
        XCTAssertTrue(try decoder.decode(TodoItem.self, from: encoder.encode(item)).isFlagged)
        var entry = DiaryEntry(text: "草图\n水面", workLink: WorkLink(topic: WorkTopic(title: "写生")))
        XCTAssertFalse(entry.matchesJournal(query: "水面", starredOnly: true))
        entry.isStarred = true
        let copy = try decoder.decode(DiaryEntry.self, from: encoder.encode(entry))
        XCTAssertTrue(copy.matchesJournal(query: " 写生 ", starredOnly: true))
        XCTAssertTrue(copy.matchesJournal(query: "水面", starredOnly: false))
        XCTAssertFalse(copy.matchesJournal(query: "天空", starredOnly: false))
    }

    func testHourlyStepsDoNotConvertMotionIntoInventedSteps() {
        let hours = FootprintSteps.hours([
            HourlyActivity(hour: 11, kind: .running),
            HourlyActivity(hour: 9, kind: .walking, steps: 125),
            HourlyActivity(hour: 9, kind: .walking, steps: 70),
            HourlyActivity(hour: 24, kind: .walking, steps: 98)
        ])
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours[9], 125)
        XCTAssertEqual(hours[11], 0)
        XCTAssertEqual(hours.reduce(0, +), 125)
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
        XCTAssertTrue(notes.contains(".accessibilityLabel(\"设置\")"))
        XCTAssertTrue(notes.contains("case .status: return \"回顾\""))
        XCTAssertTrue(notes.contains("case .diary: return \"日记\""))
        XCTAssertTrue(notes.contains("case .library: return \"资料库\""))
        XCTAssertTrue(notes.contains("QuickCaptureSheet(kind: .note)"))
        XCTAssertTrue(notes.contains("FootprintSummary()"))
        XCTAssertTrue(notes.contains("VoiceHistorySheet()"))
        XCTAssertTrue(notes.contains("starredOnly"))
        XCTAssertTrue(work.contains(".swipeActions(edge: .trailing"))
        XCTAssertTrue(work.contains(".contextMenu"))
        XCTAssertTrue(work.contains("ActionWindow.allCases"))
        XCTAssertTrue(work.contains("围绕这件事问鲸"))
        XCTAssertEqual(work.components(separatedBy: "WorkInboxSection()").count - 1, 2)
        XCTAssertTrue(work.contains("WorkMemorySection(group: group)"))
    }
}
