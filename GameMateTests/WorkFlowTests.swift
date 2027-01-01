import XCTest
@testable import GameMate

final class WorkFlowTests: XCTestCase {
    func testModelActionsUseOneOriginAndNeverTargetAnotherTopicByTitle() throws {
        let ref = WorkMessageRef(conversationID: UUID(), messageID: UUID())
        let link = WorkLink.forTurn(reference: ref, source: nil, groups: [], fallback: "交图")
        let first = try XCTUnwrap(link.topic)
        let other = WorkTopic(title: first.title)
        let todo = TodoItem(title: "确认版式", workLink: link)
        let second = TodoItem(title: todo.title, workLink: WorkLink(topic: other))
        let entry = DiaryEntry(text: "交付第一版", workLink: link)
        let groups = WorkGroup.collect(tasks: [todo, second], entries: [entry])
        let selected = WorkSource(topic: first)
        let matching = WorkLink.scoped([todo, second], to: selected, link: \.workLink)
        XCTAssertEqual(matching.map(\.id), [todo.id])
        XCTAssertTrue(WorkLink.scoped([second], to: selected, link: \.workLink).isEmpty)
        XCTAssertEqual(WorkLink.scoped([todo, second], to: nil, link: \.workLink).count, 2)
        XCTAssertTrue(WorkLink.scoped([entry], to: WorkSource(topic: other), link: \.workLink).isEmpty)
        XCTAssertEqual(groups.first(where: { $0.id == first.id })?.messages, [ref])
        XCTAssertEqual(WorkLink.forTurn(reference: ref, source: selected, groups: groups, fallback: "另一标题").topic, first)
    }

    private let source = URL(string: "https://example.org/sea")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOldRecordsStayIndependentAndNewLinksSurviveRoundTrip() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let oldTask = try decoder.decode(TodoItem.self, from: encoder.encode(TodoItem(title: "旧任务")))
        let oldEntry = try decoder.decode(DiaryEntry.self, from: encoder.encode(DiaryEntry(text: "旧日记")))
        XCTAssertNil(oldTask.workLink)
        XCTAssertNil(oldEntry.workLink)
        let topic = WorkTopic(title: "海面")
        let message = WorkMessageRef(conversationID: UUID(), messageID: UUID())
        let request = WorkBatch(topic: topic, source: WorkSource(title: "光照", url: source), message: message,
                                titles: ["浪花", "倒影"], journal: "海面留白")
        let (tasks, entry) = try request.prepare(tasks: [oldTask], entries: [oldEntry])
        let saved = try decoder.decode([TodoItem].self, from: encoder.encode(tasks + [oldTask]))
        let entries = try decoder.decode([DiaryEntry].self, from: encoder.encode([try XCTUnwrap(entry), oldEntry]))
        let groups = WorkGroup.collect(tasks: saved, entries: entries)
        XCTAssertEqual(groups.count, 1)
        let first = try XCTUnwrap(groups.first)
        XCTAssertEqual(first.remaining.count, 2)
        XCTAssertEqual(first.entries.count, 1)
        XCTAssertEqual(first.messages, [message])
        XCTAssertEqual(first.sources.map(\.url), [source])
        XCTAssertEqual(WorkGroup.suggested(in: groups, source: nil, message: message), topic)
    }

    func testProjectionUpdatesAfterCompleteAndDeleteWithoutASecondDatabase() throws {
        let topic = WorkTopic(title: "同名")
        var task = TodoItem(title: "A", workLink: WorkLink(topic: topic))
        let other = TodoItem(title: "B", workLink: WorkLink(topic: WorkTopic(title: "同名")))
        let entry = DiaryEntry(text: "日记", workLink: WorkLink(topic: topic))
        XCTAssertEqual(WorkGroup.collect(tasks: [task, other], entries: [entry]).count, 2)
        task.isDone = true
        let done = WorkGroup.collect(tasks: [task], entries: [entry]).first
        XCTAssertEqual(done?.remaining.count, 0)
        XCTAssertEqual(WorkGroup.collect(tasks: [], entries: [entry]).first?.id, topic.id)
        XCTAssertTrue(WorkGroup.collect(tasks: [], entries: []).isEmpty)
    }

    func testUnlinkKeepsOriginalMessageButLeavesTheGroup() {
        let source = WorkMessageRef(conversationID: UUID(), messageID: UUID())
        var entry = DiaryEntry(text: "清晨", workLink: WorkLink(topic: WorkTopic(title: "海面"), message: source))
        entry.workLink?.topic = nil
        XCTAssertEqual(entry.workLink?.message, source)
        XCTAssertTrue(WorkGroup.collect(tasks: [], entries: [entry]).isEmpty)
    }

    func testSourceSuggestionNeverGuessesWhenTwoTopicsUseOneArticle() {
        let a = WorkTopic(title: "A"), b = WorkTopic(title: "B")
        let origin = WorkSource(url: source)
        let list = [a,b].map { TodoItem(title: $0.title, workLink: WorkLink(topic: $0, source: origin)) }
        let groups = WorkGroup.collect(tasks: list, entries: [])
        XCTAssertNil(WorkGroup.suggested(in: groups, source: origin, message: nil))
        XCTAssertEqual(WorkGroup.suggested(in: groups, source: WorkSource(topic: b, url: source), message: nil), b)
    }

    func testNoDoubleSubmitAndPartialDeduplication() throws {
        let topic = WorkTopic(title: "场景")
        let batch = WorkBatch(topic: topic, titles: [" 整理 ", "整理"], due: now, journal: "留白")
        let (tasks, entry) = try batch.prepare(tasks: [], entries: [], now: now)
        let first = try XCTUnwrap(entry)
        XCTAssertEqual(tasks.count, 1)
        XCTAssertThrowsError(try batch.prepare(tasks: tasks, entries: [first], now: now))
        let second = WorkBatch(topic: topic, titles: ["整理", "导出"], due: now.addingTimeInterval(12), journal: "留白")
        let changes = try second.prepare(tasks: tasks, entries: [first], now: now)
        XCTAssertEqual(changes.0.map(\.title), ["导出"])
        XCTAssertNil(changes.1)
        XCTAssertThrowsError(try WorkBatch(topic: topic, titles: [" "], journal: "").prepare(tasks: [], entries: []))
    }

    func testUndoChecksEveryOriginalRecordAndExcludesLaterEdits() throws {
        let batch = WorkBatch(topic: WorkTopic(title: "周报"), titles: ["整理"], journal: "备忘")
        let (tasks, entry) = try batch.prepare(tasks: [], entries: [])
        var note = try XCTUnwrap(entry)
        let undo = WorkBatchIDs(batchID: batch.id, tasks: tasks.map(\.id), entry: note.id)
        XCTAssertTrue(undo.canUndo(tasks: tasks, entries: [note]))
        XCTAssertFalse(undo.canUndo(tasks: [], entries: [note]))
        note.workLink?.batchID = nil
        XCTAssertFalse(undo.canUndo(tasks: tasks, entries: [note]))
    }

    func testMessageContextAndUndoIDsRemainStable() throws {
        let topic = WorkTopic(title: "海面")
        let batch = WorkBatchIDs(batchID: UUID(), tasks: [UUID(), UUID()], entry: UUID())
        let undo = ReceiptUndo.removeWork(batch)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(ReceiptUndo.self, from: encoder.encode(undo)), undo)
        let record = ChatMessage(role: .assistant, parts: [.text("已写入")],
                                 workSource: WorkSource(topic: topic, url: source, receiptID: UUID()))
        let reloaded = try decoder.decode(ChatMessage.self, from: encoder.encode(record))
        XCTAssertTrue(reloaded.isWorkReceipt)
        XCTAssertEqual(reloaded.workSource, record.workSource)
        XCTAssertEqual(reloaded.replacedByRegeneration("新文本", modelLabel: nil).workSource, record.workSource)
        XCTAssertNil(try decoder.decode(WorkSource.self, from: Data(#"{"url":"file:///tmp/x"}"#.utf8)).url)
    }

    @MainActor
    func testFailedSecondWriteRestoresTheOriginalDiary() throws {
        let old = [DiaryEntry(text: "原来")]
        var disk = old
        XCTAssertThrowsError(try WorkCoordinator.persist(
            tasks: [TodoItem(title: "任务")], entries: old + [DiaryEntry(text: "新增")], original: old,
            writeTasks: { _ in throw WorkError.unreadable }, writeEntries: { disk = $0 }
        ))
        XCTAssertEqual(disk, old)
    }

    @MainActor
    func testFailedDiaryWriteDoesNotScheduleATask() throws {
        var scheduled = false
        XCTAssertThrowsError(try WorkCoordinator.persist(
            tasks: [TodoItem(title: "任务")], entries: [DiaryEntry(text: "记录")], original: [],
            writeTasks: { _ in scheduled = true }, writeEntries: { _ in throw WorkError.unreadable }
        ))
        XCTAssertFalse(scheduled)
    }
}
