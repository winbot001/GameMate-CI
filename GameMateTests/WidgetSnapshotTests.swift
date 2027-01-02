import XCTest
@testable import GameMate

final class WidgetSnapshotTests: XCTestCase {
    // MARK: - 编解码

    func testSnapshotRoundTrip() throws {
        let snapshot = WidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            timePeriod: .evening,
            presenceLine: "今天差不多了，剩下的明天再说。",
            oneThingTitle: "写周报",
            oneThingDone: false,
            pendingTodoCount: 2,
            todaySteps: 4_820,
            offPhoneMinutes: 36,
            openLoopTitle: "周末把书看完",
            daysTogether: 12,
            eveningClosed: false,
            oneThingTodoID: "11111111-2222-3333-4444-555555555555",
            oneThingID: "todo-11111111-2222-3333-4444-555555555555"
        )

        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
    }

    func testDecodeMissingFieldsFallsBackToDefaults() throws {
        let json = #"{"oneThingTitle":"写周报"}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: json)

        XCTAssertEqual(snapshot.oneThingTitle, "写周报")
        XCTAssertEqual(snapshot.timePeriod, .day)
        XCTAssertEqual(snapshot.presenceLine, "")
        XCTAssertFalse(snapshot.oneThingDone)
        XCTAssertEqual(snapshot.pendingTodoCount, 0)
        XCTAssertEqual(snapshot.todaySteps, 0)
        XCTAssertEqual(snapshot.offPhoneMinutes, 0)
        XCTAssertEqual(snapshot.openLoopTitle, "")
        XCTAssertEqual(snapshot.daysTogether, 1)
        XCTAssertFalse(snapshot.eveningClosed)
        XCTAssertNil(snapshot.oneThingTodoID)
        XCTAssertNil(snapshot.oneThingID)
    }

    func testDecodeSingleBadFieldDoesNotLoseWholeSnapshot() throws {
        let json = #"{"oneThingTitle":"写周报","todaySteps":"很多","pendingTodoCount":3}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: json)

        XCTAssertEqual(snapshot.todaySteps, 0)
        XCTAssertEqual(snapshot.pendingTodoCount, 3)
        XCTAssertEqual(snapshot.oneThingTitle, "写周报")
    }

    func testDecodeIgnoresUnknownFutureFields() throws {
        let json = #"{"oneThingTitle":"写周报","futureField":"x","nested":{"a":1}}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: json)
        XCTAssertEqual(snapshot.oneThingTitle, "写周报")
    }

    func testNormalizedClampsDirtyValues() {
        let dirty = WidgetSnapshot(
            oneThingTitle: String(repeating: "长", count: 200),
            pendingTodoCount: -5,
            todaySteps: -1,
            offPhoneMinutes: -30,
            daysTogether: 0
        ).normalized()

        XCTAssertEqual(dirty.pendingTodoCount, 0)
        XCTAssertEqual(dirty.todaySteps, 0)
        XCTAssertEqual(dirty.offPhoneMinutes, 0)
        XCTAssertEqual(dirty.daysTogether, 1)
        XCTAssertLessThanOrEqual(dirty.oneThingTitle.count, 80)
    }

    // MARK: - 无 App Group 降级

    func testLocalFallbackWhenAppGroupUnavailable() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = WidgetSnapshotStore(localDirectory: directory, containerURLProvider: { _ in nil })
        XCTAssertEqual(store.storage, .local)
        XCTAssertNil(store.load())

        let snapshot = WidgetSnapshot(oneThingTitle: "先把今天过完", pendingTodoCount: 2)
        XCTAssertTrue(store.save(snapshot))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(WidgetSnapshotStore.fileName).path))

        let loaded = store.load()
        XCTAssertEqual(loaded?.oneThingTitle, "先把今天过完")
        XCTAssertEqual(loaded?.pendingTodoCount, 2)
    }

    func testAppGroupPreferredWhenContainerExists() throws {
        let group = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-group-\(UUID().uuidString)", isDirectory: true)
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-local-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: group)
            try? FileManager.default.removeItem(at: local)
        }

        let store = WidgetSnapshotStore(localDirectory: local, containerURLProvider: { _ in group })
        XCTAssertEqual(store.storage, .appGroup)
        XCTAssertTrue(store.save(WidgetSnapshot(oneThingTitle: "共享快照")))

        XCTAssertTrue(FileManager.default.fileExists(atPath: group.appendingPathComponent(WidgetSnapshotStore.fileName).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent(WidgetSnapshotStore.fileName).path))
        XCTAssertEqual(store.loadFromAppGroup()?.oneThingTitle, "共享快照")
    }

    func testWidgetStoreWithoutContainerStaysGuided() {
        let store = WidgetSnapshotStore(localDirectory: nil, containerURLProvider: { _ in nil })
        XCTAssertEqual(store.storage, .unavailable)
        XCTAssertNil(store.load())
        XCTAssertFalse(store.save(WidgetSnapshot(oneThingTitle: "不该写成功")))
    }

    func testActionQueueEnqueueAndConsumeOnce() {
        let group = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-actions-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: group) }

        let queue = WidgetActionQueue(containerURLProvider: { _ in group })
        XCTAssertNil(queue.consume())
        queue.enqueueCompleteOneThing()
        XCTAssertNotNil(queue.load()?.completeOneThingAt)
        XCTAssertNotNil(queue.consume()?.completeOneThingAt)
        XCTAssertNil(queue.consume())
    }
}