import XCTest
@testable import GameMate

final class WorkInboxTests: XCTestCase {
    private func scratch() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    @MainActor
    func testVoiceDeferralIsDurableAndDoesNotExecute() throws {
        let file = scratch()
        defer { try? FileManager.default.removeItem(at: file) }
        let inbox = WorkInbox(file: file)
        let source = WorkSource(topic: WorkTopic(title: "绘画"))
        let command = try XCTUnwrap(WorkIntentParser.command("添加待办：画海面，并写日记：留白"))
        for _ in 0..<2 {
            inbox.offerVoice(command, source: source, message: nil)
        }
        let again = WorkInbox(file: file)
        let pending = try XCTUnwrap(again.pending.first)
        XCTAssertEqual(again.pending.count, 1)
        XCTAssertTrue(pending.fromVoice)
        XCTAssertEqual(pending.tasks, ["画海面"])
        XCTAssertEqual(pending.journal, "留白")
        XCTAssertEqual(pending.source, source)
        XCTAssertTrue(again.discard(pending.id))
        XCTAssertTrue(WorkInbox(file: file).pending.isEmpty)
    }

    @MainActor
    func testDraftIdentitySurvivesEditsAndMemoryClear() throws {
        let file = scratch()
        defer { try? FileManager.default.removeItem(at: file) }
        let inbox = WorkInbox(file: file)
        let thread = WorkMessageRef(conversationID: UUID(), messageID: UUID())
        var draft = WorkDraft(message: thread, tasks: ["初稿"], fromComposer: true)
        XCTAssertTrue(inbox.stage(draft))
        draft.tasks = ["完成分镜"]
        draft.wantsDiary = false
        draft.selectedTopic = WorkTopic(title: "春季展览")
        draft.deferred = true
        XCTAssertTrue(inbox.stage(draft))
        XCTAssertTrue(inbox.remember(try XCTUnwrap(draft.selectedTopic), note: "仅保留两版"))
        inbox.clearMemories()
        let restored = WorkInbox(file: file)
        XCTAssertTrue(restored.memories.isEmpty)
        XCTAssertEqual(restored.pending.count, 1)
        XCTAssertEqual(restored.pending.first?.message, thread)
        XCTAssertEqual(restored.pending.first?.tasks, draft.tasks)
        XCTAssertEqual(restored.pending.first?.id, draft.id)
    }

    @MainActor
    func testScopedMemoryAndLiveCompletionWithSameNamedTopics() throws {
        let file = scratch()
        defer { try? FileManager.default.removeItem(at: file) }
        let inbox = WorkInbox(file: file)
        let a = WorkTopic(title: "海面"), b = WorkTopic(title: "海面")
        XCTAssertTrue(inbox.remember(a, note: "不使用暖色"))
        XCTAssertTrue(inbox.remember(a, note: "只保留蓝色"))
        XCTAssertEqual(inbox.memories.count, 1)
        var first = TodoItem(title: "构图", dueDate: Date(), workLink: WorkLink(topic: a))
        let next = TodoItem(title: "渲染", workLink: WorkLink(topic: a))
        let unrelated = TodoItem(title: "旅游", workLink: WorkLink(topic: b))
        let entry = DiaryEntry(text: "不向模型提供这段日记", workLink: WorkLink(topic: a))
        func read(_ topic: WorkTopic?, _ memory: [WorkMemory]) -> String {
            WorkProgress.answer(source: topic.map { WorkSource(topic: $0) }, tasks: [next, unrelated, first],
                                entries: [entry], memories: memory)
        }
        XCTAssertTrue(read(a, inbox.memories).contains("下一步是「构图」"))
        first.isDone = true
        first.completedAt = Date()
        let result = read(a, WorkInbox(file: file).memories)
        XCTAssertTrue(result.contains("1/2"))
        XCTAssertTrue(result.contains("最近完成「构图」"))
        XCTAssertTrue(result.contains("下一步是「渲染」"))
        XCTAssertTrue(result.contains("只保留蓝色"))
        XCTAssertFalse(result.contains(entry.text))
        XCTAssertFalse(result.contains("旅游"))
        XCTAssertFalse(read(b, inbox.memories).contains("只保留蓝色"))
        XCTAssertFalse(read(nil, inbox.memories).contains("只保留蓝色"))
        XCTAssertTrue(inbox.forget(a.id))
        XCTAssertFalse(read(a, WorkInbox(file: file).memories).contains("只保留蓝色"))
        first.isDone = false
        XCTAssertTrue(read(a, inbox.memories).contains("0/2"))
    }

    func testCompletionWindowsRequireARealCompletionDateAndRespectTopic() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 28800)!
        calendar.firstWeekday = 2
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 11)))
        let topic = WorkTopic(title: "插画")
        func done(_ title: String, _ offset: TimeInterval?, related: Bool = true) -> TodoItem {
            var item = TodoItem(title: title, workLink: related ? WorkLink(topic: topic) : nil)
            item.isDone = true
            item.completedAt = offset.map { now.addingTimeInterval($0) }
            return item
        }
        let tasks = [done("线稿", -3600), done("勾线", -60), done("构图", -86400), done("寄件", -30, related: false),
                     done("未标日期", nil), done("未来", 10), done("上月", -864000)]
        func answer(_ question: String, scoped: Bool = true) -> String {
            WorkProgress.answer(source: scoped ? WorkSource(topic: topic) : nil, tasks: tasks, entries: [],
                                memories: [], question: question, now: now, calendar: calendar)
        }
        let today = answer("今天完成了什么？")
        XCTAssertTrue(today.contains("今天完成了 2 项"))
        XCTAssertTrue(today.contains("「勾线」、「线稿」"))
        XCTAssertFalse(today.contains("寄件"))
        XCTAssertTrue(answer("这周完成了哪些任务").contains("本周完成了 3 项"))
        XCTAssertTrue(answer("刚刚做完了什么").contains("完成了 1 项"))
        XCTAssertTrue(answer("最近完成了什么？", scoped: false).contains("完成了 4 项"))
    }

    @MainActor
    func testCorruptDataIsNotOverwritten() throws {
        let file = scratch()
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = Data("invalid".utf8)
        try bytes.write(to: file)
        let inbox = WorkInbox(file: file)
        XCTAssertTrue(inbox.hasIssue)
        XCTAssertFalse(inbox.stage(WorkDraft()))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
}
