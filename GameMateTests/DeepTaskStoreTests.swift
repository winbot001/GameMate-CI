import XCTest
@testable import GameMate

/// Phase 3.5 · 断点续跑依赖的本地仓库（落盘 / 索引 / 30 条上限 / 旧数据兼容）
@MainActor
final class DeepTaskStoreTests: XCTestCase {

    private let fileManager = FileManager.default

    private func makeStore(_ label: String = UUID().uuidString) -> DeepTaskStore {
        deepTaskTempStore(label)
    }

    private func record(
        id: String = UUID().uuidString,
        goal: String = "对比三款框架",
        updatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> DeepTaskRecord {
        DeepTaskRecord(
            id: id,
            goal: goal,
            status: .completed,
            plan: DeepTaskPlan(summary: "s", steps: [deepTaskStep("s1")]),
            createdAt: updatedAt,
            updatedAt: updatedAt
        )
    }

    // MARK: - 读写

    func testSaveAndLoadRoundTrip() {
        let store = makeStore()
        let original = record(id: "task-roundtrip")
        XCTAssertTrue(store.save(original))

        let loaded = store.loadRecord(taskID: "task-roundtrip")
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.id, original.id)
        XCTAssertEqual(loaded?.goal, original.goal)
        XCTAssertEqual(loaded?.plan.steps.count, 1)
    }

    func testSaveUpdatesIndex() {
        let store = makeStore()
        store.save(record(id: "a", goal: "任务 A"))
        store.save(record(id: "b", goal: "任务 B"))

        let index = store.loadIndex()
        XCTAssertEqual(index.count, 2)
        XCTAssertEqual(Set(index.map(\.id)), ["a", "b"])
        XCTAssertEqual(index.first(where: { $0.id == "a" })?.goal, "任务 A")
    }

    func testIndexSortedByUpdatedAtDescending() {
        let store = makeStore()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        store.save(record(id: "old", updatedAt: base))
        store.save(record(id: "new", updatedAt: base.addingTimeInterval(600)))
        store.save(record(id: "mid", updatedAt: base.addingTimeInterval(300)))

        XCTAssertEqual(store.loadIndex().map(\.id), ["new", "mid", "old"])
    }

    func testThirtyRecordLimitPrunesOldestFiles() {
        let store = makeStore()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<32 {
            store.save(record(id: "task-\(index)", updatedAt: base.addingTimeInterval(Double(index))))
        }

        let index = store.loadIndex()
        XCTAssertEqual(index.count, DeepTaskStore.maxRecords)
        XCTAssertEqual(index.first?.id, "task-31")
        XCTAssertFalse(index.contains { $0.id == "task-0" })
        XCTAssertFalse(fileManager.fileExists(atPath: store.recordURL(taskID: "task-0").path))
        XCTAssertTrue(fileManager.fileExists(atPath: store.recordURL(taskID: "task-31").path))
    }

    func testLoadIndexRebuildsWhenIndexFileMissing() throws {
        let store = makeStore()
        let task = record(id: "rebuild-me")
        let data = try JSONEncoder().encode(task)
        try data.write(to: store.recordURL(taskID: task.id))

        XCTAssertFalse(fileManager.fileExists(atPath: store.indexURL.path))
        let index = store.loadIndex()
        XCTAssertEqual(index.map(\.id), ["rebuild-me"])
        XCTAssertTrue(fileManager.fileExists(atPath: store.indexURL.path), "重建后要把索引写回去")
    }

    func testLoadIndexAcceptsLegacyBareArray() throws {
        let store = makeStore()
        let entry = DeepTaskIndexEntry(record: record(id: "legacy-index"))
        let data = try JSONEncoder().encode([entry])
        try data.write(to: store.indexURL)

        XCTAssertEqual(store.loadIndex().map(\.id), ["legacy-index"])
    }

    func testLoadAllRecordsReturnsFullObjects() {
        let store = makeStore()
        store.save(record(id: "one", goal: "一"))
        let all = store.loadAllRecords()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.goal, "一")
    }

    // MARK: - HTML

    func testWriteHTMLReturnsRelativePathAndReadsBack() {
        let store = makeStore()
        let relative = store.writeHTML("<html></html>", taskID: "task-html")
        XCTAssertEqual(relative, "agent_tasks/task-html.html")
        XCTAssertEqual(store.readHTML(taskID: "task-html"), "<html></html>")
        XCTAssertEqual(store.readHTML(taskID: "task-html", relativePath: relative), "<html></html>")
        XCTAssertEqual(
            store.url(forRelativeHTMLPath: relative ?? "").path,
            store.htmlURL(taskID: "task-html").path
        )
    }

    func testReadMissingHTMLReturnsNil() {
        let store = makeStore()
        XCTAssertNil(store.readHTML(taskID: "nope"))
    }

    // MARK: - 删除

    func testDeleteRemovesRecordHTMLAndIndexEntry() {
        let store = makeStore()
        store.save(record(id: "gone"))
        store.writeHTML("<html></html>", taskID: "gone")

        XCTAssertTrue(store.delete(taskID: "gone"))
        XCTAssertNil(store.loadRecord(taskID: "gone"))
        XCTAssertTrue(store.loadIndex().isEmpty)
        XCTAssertFalse(fileManager.fileExists(atPath: store.htmlURL(taskID: "gone").path))
    }

    func testDeleteAllClearsEverything() {
        let store = makeStore()
        store.save(record(id: "a"))
        store.save(record(id: "b"))
        store.writeHTML("<html></html>", taskID: "a")

        store.deleteAll()
        XCTAssertTrue(store.loadIndex().isEmpty)
        XCTAssertNil(store.loadRecord(taskID: "a"))
        XCTAssertFalse(fileManager.fileExists(atPath: store.recordURL(taskID: "a").path))
    }

    // MARK: - 旧数据兼容 / 文件名安全

    func testLoadLegacyRecordFileWithMissingFields() throws {
        let store = makeStore()
        let legacy = #"{"id": "legacy-1", "goal": "老任务"}"#
        try Data(legacy.utf8).write(to: store.recordURL(taskID: "legacy-1"))

        let loaded = store.loadRecord(taskID: "legacy-1")
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.goal, "老任务")
        XCTAssertEqual(loaded?.status, .paused)
        XCTAssertTrue(loaded?.plan.steps.isEmpty ?? true)
    }

    func testTaskIdentifierWithSlashIsSanitized() {
        let store = makeStore()
        let task = record(id: "a/b")
        XCTAssertTrue(store.save(task))
        XCTAssertTrue(fileManager.fileExists(atPath: store.recordURL(taskID: "a/b").path))
        XCTAssertEqual(store.loadRecord(taskID: "a/b")?.id, "a/b")
    }

    func testCorruptRecordIsIgnoredInsteadOfCrashing() throws {
        let store = makeStore()
        try Data("not json".utf8).write(to: store.recordURL(taskID: "broken"))
        XCTAssertNil(store.loadRecord(taskID: "broken"))
    }

    func testTrimmedKeepsNewestAndCaps() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let entries = (0..<5).map { index in
            DeepTaskIndexEntry(
                id: "e\(index)",
                goal: "g",
                status: .completed,
                stepCount: 1,
                doneCount: 1,
                hasReport: true,
                createdAt: base,
                updatedAt: base.addingTimeInterval(Double(index))
            )
        }
        let trimmed = DeepTaskStore.trimmed(entries, limit: 3)
        XCTAssertEqual(trimmed.map(\.id), ["e4", "e3", "e2"])
    }
}